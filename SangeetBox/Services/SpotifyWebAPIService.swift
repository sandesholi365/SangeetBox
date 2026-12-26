import Foundation
import AuthenticationServices
import CryptoKit
import Security
import UIKit

enum SpotifyAuthorizationError: LocalizedError {
    case missingClientID
    case invalidAuthorizationURL
    case authorizationCanceled
    case authorizationFailed(String)
    case stateMismatch
    case missingAuthorizationCode
    case tokenExchangeFailed
    case sessionExpired
    case notAuthorized
    case invalidResponse
    case apiRequestFailed(Int)

    var errorDescription: String? {
        switch self {
        case .missingClientID:
            "Spotify playlist import is currently unavailable."
        case .invalidAuthorizationURL:
            "Couldn't create the Spotify authorization URL."
        case .authorizationCanceled:
            "Spotify authorization was canceled."
        case .authorizationFailed(let message):
            "Spotify authorization failed: \(message)"
        case .stateMismatch:
            "Spotify authorization could not be verified. Please try again."
        case .missingAuthorizationCode:
            "Spotify did not return an authorization code."
        case .tokenExchangeFailed:
            "Spotify sign-in is currently unavailable. Please try again later."
        case .sessionExpired:
            "Your Spotify connection expired. Connect your account again."
        case .notAuthorized:
            "Connect your Spotify account to import playlist tracks."
        case .invalidResponse:
            "Spotify returned an unexpected response."
        case .apiRequestFailed(let status):
            if status == 404 {
                "Spotify couldn't find that playlist or album. Editorial playlists may not be available through the Web API."
            } else if status == 403 {
                "Spotify denied access to that playlist. Check that it is available to your account."
            } else {
                "Spotify playlist request failed (HTTP \(status))."
            }
        }
    }
}

@MainActor
final class SpotifyWebAPIService: NSObject, ObservableObject {
    static let shared = SpotifyWebAPIService()
    static let redirectURI = "sangeetbox-spotify://callback"

    @Published private(set) var clientID: String?
    @Published private(set) var isAuthenticating = false
    @Published private(set) var isAuthorized = false
    @Published var errorMessage: String?

    private let accessTokenKey = "spotify.webapi.accessToken"
    private let refreshTokenKey = "spotify.webapi.refreshToken"
    private let tokenExpiryKey = "sangeetbox.spotify.tokenExpiry"
    private let callbackScheme = "sangeetbox-spotify"
    private var authSession: ASWebAuthenticationSession?

    override init() {
        super.init()
        clientID = DeveloperConfiguration.spotifyClientID
        isAuthorized = clientID != nil && KeychainStore.get(accessTokenKey) != nil
    }

    func signOut() {
        clearTokens()
        errorMessage = nil
    }

    func authorize() async throws {
        errorMessage = nil
        guard let clientID, !clientID.isEmpty else {
            throw SpotifyAuthorizationError.missingClientID
        }

        var randomBytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, randomBytes.count, &randomBytes) == errSecSuccess else {
            throw SpotifyAuthorizationError.authorizationFailed("Couldn't generate secure sign-in state.")
        }

        let verifier = Self.base64URLEncode(Data(randomBytes))
        let challenge = Self.base64URLEncode(Data(SHA256.hash(data: Data(verifier.utf8))))
        let state = UUID().uuidString

        guard var components = URLComponents(string: "https://accounts.spotify.com/authorize") else {
            throw SpotifyAuthorizationError.invalidAuthorizationURL
        }
        components.queryItems = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "redirect_uri", value: Self.redirectURI),
            URLQueryItem(name: "scope", value: "playlist-read-private playlist-read-collaborative"),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "state", value: state)
        ]
        guard let authorizationURL = components.url else {
            throw SpotifyAuthorizationError.invalidAuthorizationURL
        }

        isAuthenticating = true
        defer { isAuthenticating = false }

        let callbackURL = try await startWebAuthSession(url: authorizationURL)
        guard let callback = URLComponents(url: callbackURL, resolvingAgainstBaseURL: false) else {
            throw SpotifyAuthorizationError.invalidResponse
        }
        if let message = callback.queryItems?.first(where: { $0.name == "error" })?.value {
            throw SpotifyAuthorizationError.authorizationFailed(message)
        }
        guard callback.queryItems?.first(where: { $0.name == "state" })?.value == state else {
            throw SpotifyAuthorizationError.stateMismatch
        }
        guard let code = callback.queryItems?.first(where: { $0.name == "code" })?.value else {
            throw SpotifyAuthorizationError.missingAuthorizationCode
        }

        try await exchangeAuthorizationCode(code, clientID: clientID, verifier: verifier)
        isAuthorized = true
    }

    func authorizedData(from url: URL) async throws -> Data {
        let token = try await validAccessToken()
        var request = URLRequest(url: url)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw SpotifyAuthorizationError.invalidResponse
        }
        guard (200...299).contains(http.statusCode) else {
            if http.statusCode == 401 {
                clearTokens()
                throw SpotifyAuthorizationError.sessionExpired
            }
            throw SpotifyAuthorizationError.apiRequestFailed(http.statusCode)
        }
        return data
    }

    private func validAccessToken() async throws -> String {
        guard let token = KeychainStore.get(accessTokenKey) else {
            isAuthorized = false
            throw SpotifyAuthorizationError.notAuthorized
        }

        let expiry = UserDefaults.standard.object(forKey: tokenExpiryKey) as? Date ?? .distantPast
        if expiry > Date().addingTimeInterval(60) {
            return token
        }

        guard let refreshToken = KeychainStore.get(refreshTokenKey),
              let clientID else {
            clearTokens()
            throw SpotifyAuthorizationError.sessionExpired
        }
        try await refreshAccessToken(refreshToken, clientID: clientID)
        guard let refreshedToken = KeychainStore.get(accessTokenKey) else {
            clearTokens()
            throw SpotifyAuthorizationError.sessionExpired
        }
        return refreshedToken
    }

    private func exchangeAuthorizationCode(
        _ code: String,
        clientID: String,
        verifier: String
    ) async throws {
        let body = Self.formURLEncoded([
            "grant_type": "authorization_code",
            "code": code,
            "redirect_uri": Self.redirectURI,
            "client_id": clientID,
            "code_verifier": verifier
        ])
        let response = try await requestTokens(body: body)
        saveTokens(response)
    }

    private func refreshAccessToken(_ refreshToken: String, clientID: String) async throws {
        guard let url = URL(string: "https://accounts.spotify.com/api/token") else {
            throw SpotifyAuthorizationError.invalidResponse
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Self.formURLEncoded([
            "grant_type": "refresh_token",
            "refresh_token": refreshToken,
            "client_id": clientID
        ])

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw SpotifyAuthorizationError.invalidResponse
        }
        if http.statusCode == 400 {
            clearTokens()
            throw SpotifyAuthorizationError.sessionExpired
        }
        guard (200...299).contains(http.statusCode) else {
            throw SpotifyAuthorizationError.apiRequestFailed(http.statusCode)
        }
        let tokenResponse = try JSONDecoder().decode(SpotifyTokenResponse.self, from: data)
        saveTokens(tokenResponse)
    }

    private func requestTokens(body: Data) async throws -> SpotifyTokenResponse {
        guard let url = URL(string: "https://accounts.spotify.com/api/token") else {
            throw SpotifyAuthorizationError.invalidResponse
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = body

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse,
              (200...299).contains(http.statusCode) else {
            throw SpotifyAuthorizationError.tokenExchangeFailed
        }
        return try JSONDecoder().decode(SpotifyTokenResponse.self, from: data)
    }

    private func saveTokens(_ response: SpotifyTokenResponse) {
        KeychainStore.set(response.accessToken, for: accessTokenKey)
        if let refreshToken = response.refreshToken {
            KeychainStore.set(refreshToken, for: refreshTokenKey)
        }
        UserDefaults.standard.set(
            Date().addingTimeInterval(TimeInterval(response.expiresIn)),
            forKey: tokenExpiryKey
        )
        isAuthorized = true
    }

    private func clearTokens() {
        KeychainStore.set(nil, for: accessTokenKey)
        KeychainStore.set(nil, for: refreshTokenKey)
        UserDefaults.standard.removeObject(forKey: tokenExpiryKey)
        isAuthorized = false
    }

    private func startWebAuthSession(url: URL) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            let session = ASWebAuthenticationSession(
                url: url,
                callbackURLScheme: callbackScheme
            ) { [weak self] callbackURL, error in
                self?.authSession = nil
                if let error = error as? ASWebAuthenticationSessionError,
                   error.code == .canceledLogin {
                    continuation.resume(throwing: SpotifyAuthorizationError.authorizationCanceled)
                    return
                }
                if let error {
                    continuation.resume(
                        throwing: SpotifyAuthorizationError.authorizationFailed(error.localizedDescription)
                    )
                    return
                }
                guard let callbackURL else {
                    continuation.resume(throwing: SpotifyAuthorizationError.invalidResponse)
                    return
                }
                continuation.resume(returning: callbackURL)
            }
            session.presentationContextProvider = self
            session.prefersEphemeralWebBrowserSession = false
            authSession = session
            guard session.start() else {
                authSession = nil
                continuation.resume(
                    throwing: SpotifyAuthorizationError.authorizationFailed("Couldn't open the sign-in page.")
                )
                return
            }
        }
    }

    private static func base64URLEncode(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private static func formURLEncoded(_ parameters: [String: String]) -> Data {
        var components = URLComponents()
        components.queryItems = parameters.map { URLQueryItem(name: $0.key, value: $0.value) }
        return Data((components.percentEncodedQuery ?? "").utf8)
    }
}

extension SpotifyWebAPIService: ASWebAuthenticationPresentationContextProviding {
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        let scene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first
        return scene?.keyWindow ?? ASPresentationAnchor()
    }
}

private struct SpotifyTokenResponse: Decodable {
    let accessToken: String
    let expiresIn: Int
    let refreshToken: String?

    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case expiresIn = "expires_in"
        case refreshToken = "refresh_token"
    }
}
