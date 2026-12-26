import Foundation
import SwiftData
import AuthenticationServices
import CryptoKit
import UIKit

// MARK: - Cloud Sync Snapshot Schema

struct LibraryCloudSnapshot: Codable, Sendable {
    var schemaVersion: Int = 1
    var exportedAt: Date
    var deviceName: String
    var tracks: [SyncedTrackRecord]
    var playlists: [SyncedPlaylistRecord]
    var savedEQPresets: [SavedEQPreset]
    var themeAccentRaw: String
    var themeBackgroundRaw: String
}

struct SyncedTrackRecord: Codable, Sendable {
    var id: UUID
    var title: String
    var artist: String
    var albumArtist: String?
    var album: String
    var trackNumber: Int?
    var fileName: String
    var duration: Double
    var playCount: Int
    var rating: Int
    var isFavorite: Bool?
    var dateAdded: Date
    var lastPlayed: Date?
    var remoteURLString: String?
    var genre: String?
    var year: Int?
    var lyrics: String?
    var sourceRaw: String?
}

struct SyncedPlaylistRecord: Codable, Sendable {
    var id: UUID
    var name: String
    var dateCreated: Date
    var dateModified: Date
    var trackIDs: [UUID]
}

struct GoogleUserProfile: Codable, Equatable, Sendable {
    let name: String
    let email: String
    let pictureURLString: String?
}

struct CloudSyncSummary: Equatable, Sendable {
    let playlistsRestored: Int
    let tracksMerged: Int
    let remoteTracksAdded: Int
}

enum CloudSyncError: LocalizedError {
    case missingClientID
    case invalidClientID
    case authCanceled
    case authFailed(String)
    case redirectSchemeNotRegistered(String)
    case notSignedIn
    case networkError(String)
    case backupNotFound
    case invalidBackupData

    var errorDescription: String? {
        switch self {
        case .missingClientID:
            "Add your Google iOS OAuth Client ID in Cloud Sync Setup before signing in with Google."
        case .invalidClientID:
            "Enter a valid Google iOS OAuth Client ID ending in .apps.googleusercontent.com."
        case .authCanceled:
            "Google sign-in was canceled."
        case .authFailed(let msg):
            "Google sign-in failed: \(msg)"
        case .redirectSchemeNotRegistered(let scheme):
            "Google sign-in needs the URL scheme \(scheme) registered in the app target before it can return to Sangeet Box."
        case .notSignedIn:
            "Sign in with Google first to sync with the cloud."
        case .networkError(let msg):
            msg
        case .backupNotFound:
            "No Sangeet Box backup was found in your Google Drive yet."
        case .invalidBackupData:
            "The backup file couldn't be read. Make sure it was exported from Sangeet Box."
        }
    }
}

// MARK: - CloudSyncService

@MainActor
final class CloudSyncService: NSObject, ObservableObject {
    @Published private(set) var userProfile: GoogleUserProfile?
    @Published private(set) var isAuthenticating = false
    @Published private(set) var isSyncing = false
    @Published private(set) var lastSyncedAt: Date?
    @Published var statusMessage: String?
    @Published var errorMessage: String?

    var isSignedIn: Bool {
        userProfile != nil && KeychainStore.get(accessTokenKey) != nil
    }

    var googleClientID: String? {
        if let storedClientID = KeychainStore.get(clientIDKey),
           Self.reversedClientIDScheme(from: storedClientID) != nil {
            return storedClientID
        }
        return bundledGoogleClientID
    }

    var bundledGoogleClientID: String? {
        guard let clientID = Bundle.main.object(forInfoDictionaryKey: "GOOGLE_OAUTH_CLIENT_ID") as? String,
              Self.reversedClientIDScheme(from: clientID) != nil else {
            return nil
        }
        return clientID
    }

    var hasCustomGoogleClientID: Bool {
        KeychainStore.get(clientIDKey) != nil
    }

    var expectedRedirectScheme: String? {
        guard let clientID = googleClientID,
              let reversed = Self.reversedClientIDScheme(from: clientID) else {
            return nil
        }
        return reversed
    }

    private let clientIDKey = "google.oauth.clientID"
    private let accessTokenKey = "google.oauth.accessToken"
    private let refreshTokenKey = "google.oauth.refreshToken"
    private let tokenExpiryDefaultsKey = "sangeetbox.google.tokenExpiry"
    private let profileDefaultsKey = "sangeetbox.google.profile"
    private let lastSyncedDefaultsKey = "sangeetbox.google.lastSyncedAt"
    private let driveBackupFileName = "sangeetbox-library-sync.json"

    private var authSession: ASWebAuthenticationSession?

    override init() {
        super.init()
        loadCachedSessionState()
    }

    func saveGoogleClientID(_ raw: String?) {
        let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !trimmed.isEmpty, Self.reversedClientIDScheme(from: trimmed) == nil {
            errorMessage = CloudSyncError.invalidClientID.localizedDescription
            return
        }
        KeychainStore.set(trimmed.isEmpty ? nil : trimmed, for: clientIDKey)
        errorMessage = nil
    }

    static func reversedClientIDScheme(from clientID: String) -> String? {
        let trimmed = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        let suffix = ".apps.googleusercontent.com"
        guard trimmed.hasSuffix(suffix) else { return nil }
        let prefix = String(trimmed.dropLast(suffix.count))
        guard !prefix.isEmpty else { return nil }
        return "com.googleusercontent.apps.\(prefix)"
    }

    // MARK: - Google OAuth 2.0 + PKCE Sign-In

    func signInWithGoogle() async {
        errorMessage = nil
        statusMessage = nil

        guard let clientID = googleClientID, !clientID.isEmpty else {
            errorMessage = CloudSyncError.missingClientID.localizedDescription
            return
        }
        guard let redirectScheme = Self.reversedClientIDScheme(from: clientID) else {
            errorMessage = CloudSyncError.invalidClientID.localizedDescription
            return
        }
        guard Self.registeredURLSchemes.contains(redirectScheme) else {
            errorMessage = CloudSyncError.redirectSchemeNotRegistered(redirectScheme).localizedDescription
            return
        }

        let redirectURI = "\(redirectScheme):/oauth2redirect"
        let codeVerifier = Self.generateCodeVerifier()
        let codeChallenge = Self.codeChallengeS256(for: codeVerifier)
        let state = UUID().uuidString

        guard var components = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth") else {
            errorMessage = CloudSyncError.authFailed("Invalid authorization URL.").localizedDescription
            return
        }
        components.queryItems = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: "openid email profile https://www.googleapis.com/auth/drive.appdata"),
            URLQueryItem(name: "code_challenge", value: codeChallenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "access_type", value: "offline"),
            URLQueryItem(name: "prompt", value: "consent")
        ]
        guard let authURL = components.url else {
            errorMessage = CloudSyncError.authFailed("Couldn't construct Google sign-in URL.").localizedDescription
            return
        }

        isAuthenticating = true
        defer { isAuthenticating = false }

        do {
            let callbackURL = try await startWebAuthSession(url: authURL, callbackScheme: redirectScheme)
            guard let callbackComponents = URLComponents(url: callbackURL, resolvingAgainstBaseURL: false) else {
                throw CloudSyncError.authFailed("Malformed redirect response.")
            }

            if let returnedError = callbackComponents.queryItems?.first(where: { $0.name == "error" })?.value {
                throw CloudSyncError.authFailed(returnedError)
            }
            guard callbackComponents.queryItems?.first(where: { $0.name == "state" })?.value == state else {
                throw CloudSyncError.authFailed("Security state mismatch.")
            }
            guard let code = callbackComponents.queryItems?.first(where: { $0.name == "code" })?.value else {
                throw CloudSyncError.authFailed("Missing authorization code.")
            }

            let tokens = try await exchangeCodeForTokens(
                code: code,
                clientID: clientID,
                redirectURI: redirectURI,
                codeVerifier: codeVerifier
            )
            saveTokens(tokens)
            let profile = try await fetchUserProfile(accessToken: tokens.accessToken)
            userProfile = profile
            persistProfile(profile)
            statusMessage = "Signed in as \(profile.email)."
        } catch let err as CloudSyncError {
            errorMessage = err.localizedDescription
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func signOut() {
        KeychainStore.set(nil, for: accessTokenKey)
        KeychainStore.set(nil, for: refreshTokenKey)
        UserDefaults.standard.removeObject(forKey: tokenExpiryDefaultsKey)
        UserDefaults.standard.removeObject(forKey: profileDefaultsKey)
        userProfile = nil
        statusMessage = "Signed out from Google."
        errorMessage = nil
    }

    // MARK: - Cloud Backup & Restore (Google Drive AppData)

    func backupToCloud(
        tracks: [Track],
        playlists: [UserPlaylist],
        audio: AudioEngineManager,
        theme: AppThemeManager
    ) async {
        errorMessage = nil
        statusMessage = nil
        isSyncing = true
        defer { isSyncing = false }

        do {
            let token = try await validAccessToken()
            let snapshot = buildSnapshot(tracks: tracks, playlists: playlists, audio: audio, theme: theme)
            let data = try encodeSnapshot(snapshot)

            if let existingFileID = try await findBackupFileID(accessToken: token) {
                try await updateDriveFile(fileID: existingFileID, data: data, accessToken: token)
            } else {
                try await createDriveFile(data: data, accessToken: token)
            }

            let now = Date()
            lastSyncedAt = now
            UserDefaults.standard.set(now, forKey: lastSyncedDefaultsKey)
            statusMessage = "Backed up \(playlists.count) playlist\(playlists.count == 1 ? "" : "s") and \(tracks.count) track\(tracks.count == 1 ? "" : "s")."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func restoreFromCloud(
        context: ModelContext,
        existingTracks: [Track],
        existingPlaylists: [UserPlaylist],
        audio: AudioEngineManager,
        theme: AppThemeManager
    ) async {
        errorMessage = nil
        statusMessage = nil
        isSyncing = true
        defer { isSyncing = false }

        do {
            let token = try await validAccessToken()
            guard let fileID = try await findBackupFileID(accessToken: token) else {
                throw CloudSyncError.backupNotFound
            }
            let data = try await downloadDriveFile(fileID: fileID, accessToken: token)
            let summary = try applySnapshotData(
                data,
                context: context,
                existingTracks: existingTracks,
                existingPlaylists: existingPlaylists,
                audio: audio,
                theme: theme
            )

            let now = Date()
            lastSyncedAt = now
            UserDefaults.standard.set(now, forKey: lastSyncedDefaultsKey)
            statusMessage = "Restored \(summary.playlistsRestored) playlists, merged \(summary.tracksMerged) tracks, added \(summary.remoteTracksAdded) linked songs."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - Local JSON Backup Export / Import

    func exportBackupData(
        tracks: [Track],
        playlists: [UserPlaylist],
        audio: AudioEngineManager,
        theme: AppThemeManager
    ) throws -> Data {
        let snapshot = buildSnapshot(tracks: tracks, playlists: playlists, audio: audio, theme: theme)
        return try encodeSnapshot(snapshot)
    }

    func applySnapshotData(
        _ data: Data,
        context: ModelContext,
        existingTracks: [Track],
        existingPlaylists: [UserPlaylist],
        audio: AudioEngineManager,
        theme: AppThemeManager
    ) throws -> CloudSyncSummary {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let snapshot = try? decoder.decode(LibraryCloudSnapshot.self, from: data) else {
            throw CloudSyncError.invalidBackupData
        }
        guard snapshot.themeAccentRaw == "default"
                || AppThemeManager.isValidAccentColorHex(snapshot.themeAccentRaw) else {
            throw CloudSyncError.invalidBackupData
        }

        var tracksByID = Dictionary(uniqueKeysWithValues: existingTracks.map { ($0.id, $0) })
        var tracksByFileName = Dictionary(uniqueKeysWithValues: existingTracks.map { ($0.fileName, $0) })
        var idRemap: [UUID: UUID] = [:]

        var mergedCount = 0
        var addedRemoteCount = 0

        for record in snapshot.tracks {
            if let existing = tracksByID[record.id] ?? tracksByFileName[record.fileName] {
                idRemap[record.id] = existing.id
                // Merge metadata conservatively: preserve newer/richer values
                existing.title = record.title
                existing.artist = record.artist
                existing.albumArtist = record.albumArtist ?? existing.albumArtist
                existing.album = record.album
                existing.trackNumber = record.trackNumber ?? existing.trackNumber
                existing.genre = record.genre ?? existing.genre
                existing.year = record.year ?? existing.year
                existing.lyrics = record.lyrics ?? existing.lyrics
                existing.rating = max(existing.rating, record.rating)
                existing.playCount = max(existing.playCount, record.playCount)
                existing.isFavorite = existing.isFavorite || (record.isFavorite ?? false)
                if let remotePlayed = record.lastPlayed {
                    if let localPlayed = existing.lastPlayed {
                        existing.lastPlayed = max(localPlayed, remotePlayed)
                    } else {
                        existing.lastPlayed = remotePlayed
                    }
                }
                if existing.remoteURLString == nil {
                    existing.remoteURLString = record.remoteURLString
                }
                mergedCount += 1
            } else if record.remoteURLString != nil {
                // Re-create linked YouTube Music / Spotify / direct-audio tracks on the new device
                let restored = Track(
                    id: record.id,
                    title: record.title,
                    artist: record.artist,
                    albumArtist: record.albumArtist,
                    album: record.album,
                    trackNumber: record.trackNumber,
                    fileName: record.fileName,
                    duration: record.duration,
                    playCount: record.playCount,
                    rating: record.rating,
                    isFavorite: record.isFavorite ?? false,
                    dateAdded: record.dateAdded,
                    remoteURLString: record.remoteURLString,
                    artworkData: nil,
                    genre: record.genre,
                    year: record.year,
                    lyrics: record.lyrics,
                    sourceRaw: record.sourceRaw
                )
                restored.lastPlayed = record.lastPlayed
                context.insert(restored)
                tracksByID[restored.id] = restored
                tracksByFileName[restored.fileName] = restored
                addedRemoteCount += 1
            }
        }

        var playlistsByID = Dictionary(uniqueKeysWithValues: existingPlaylists.map { ($0.id, $0) })
        var playlistsRestored = 0

        for record in snapshot.playlists {
            let mappedTrackIDs = record.trackIDs.map { idRemap[$0] ?? $0 }
            if let existing = playlistsByID[record.id] {
                if record.dateModified >= existing.dateModified {
                    existing.name = record.name
                    existing.trackIDs = mappedTrackIDs
                    existing.dateModified = record.dateModified
                }
            } else {
                let playlist = UserPlaylist(
                    id: record.id,
                    name: record.name,
                    dateCreated: record.dateCreated,
                    dateModified: record.dateModified,
                    trackIDs: mappedTrackIDs
                )
                context.insert(playlist)
                playlistsByID[playlist.id] = playlist
            }
            playlistsRestored += 1
        }

        try context.save()

        // Merge custom EQ presets and the selected appearance.
        for preset in snapshot.savedEQPresets where !audio.savedEQPresets.contains(where: { $0.id == preset.id }) {
            audio.savedEQPresets.append(preset)
        }
        if let appearance = AppAppearance(rawValue: snapshot.themeBackgroundRaw) {
            theme.appearance = appearance
        } else {
            theme.appearance = snapshot.themeBackgroundRaw == "daylight" ? .daylight : .night
        }
        if snapshot.themeAccentRaw == "default" {
            theme.resetAccentColor()
        } else {
            theme.setAccentColor(hex: snapshot.themeAccentRaw)
        }

        return CloudSyncSummary(
            playlistsRestored: playlistsRestored,
            tracksMerged: mergedCount,
            remoteTracksAdded: addedRemoteCount
        )
    }

    // MARK: - Snapshot Encoding

    private func buildSnapshot(
        tracks: [Track],
        playlists: [UserPlaylist],
        audio: AudioEngineManager,
        theme: AppThemeManager
    ) -> LibraryCloudSnapshot {
        let trackRecords = tracks.map { track in
            SyncedTrackRecord(
                id: track.id,
                title: track.title,
                artist: track.artist,
                albumArtist: track.albumArtist,
                album: track.album,
                trackNumber: track.trackNumber,
                fileName: track.fileName,
                duration: track.duration,
                playCount: track.playCount,
                rating: track.rating,
                isFavorite: track.isFavorite,
                dateAdded: track.dateAdded,
                lastPlayed: track.lastPlayed,
                remoteURLString: track.remoteURLString,
                genre: track.genre,
                year: track.year,
                lyrics: track.lyrics,
                sourceRaw: track.sourceRaw
            )
        }

        let playlistRecords = playlists.map { playlist in
            SyncedPlaylistRecord(
                id: playlist.id,
                name: playlist.name,
                dateCreated: playlist.dateCreated,
                dateModified: playlist.dateModified,
                trackIDs: playlist.trackIDs
            )
        }

        return LibraryCloudSnapshot(
            exportedAt: .now,
            deviceName: UIDevice.current.name,
            tracks: trackRecords,
            playlists: playlistRecords,
            savedEQPresets: audio.savedEQPresets,
            themeAccentRaw: theme.customAccentColorHex ?? "default",
            themeBackgroundRaw: theme.appearance.rawValue
        )
    }

    private func encodeSnapshot(_ snapshot: LibraryCloudSnapshot) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(snapshot)
    }

    // MARK: - Google Drive AppData API

    private func findBackupFileID(accessToken: String) async throws -> String? {
        guard var components = URLComponents(string: "https://www.googleapis.com/drive/v3/files") else {
            return nil
        }
        components.queryItems = [
            URLQueryItem(name: "spaces", value: "appDataFolder"),
            URLQueryItem(name: "fields", value: "files(id, name, modifiedTime)"),
            URLQueryItem(name: "q", value: "name='\(driveBackupFileName)' and trashed=false")
        ]
        guard let url = components.url else { return nil }

        var request = URLRequest(url: url)
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw CloudSyncError.networkError("Couldn't access Google Drive AppData storage.")
        }
        let decoded = try JSONDecoder().decode(DriveFileListResponse.self, from: data)
        return decoded.files.first?.id
    }

    private func createDriveFile(data: Data, accessToken: String) async throws {
        guard let url = URL(string: "https://www.googleapis.com/upload/drive/v3/files?uploadType=multipart") else {
            throw CloudSyncError.networkError("Invalid Drive upload URL.")
        }
        let boundary = "sangeetbox-\(UUID().uuidString)"
        let metadataJSON = """
        {"name":"\(driveBackupFileName)","parents":["appDataFolder"]}
        """

        var body = Data()
        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Type: application/json; charset=UTF-8\r\n\r\n".data(using: .utf8)!)
        body.append(metadataJSON.data(using: .utf8)!)
        body.append("\r\n--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Type: application/json\r\n\r\n".data(using: .utf8)!)
        body.append(data)
        body.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("multipart/related; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = body

        let (_, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw CloudSyncError.networkError("Failed to upload backup to Google Drive.")
        }
    }

    private func updateDriveFile(fileID: String, data: Data, accessToken: String) async throws {
        guard let url = URL(string: "https://www.googleapis.com/upload/drive/v3/files/\(fileID)?uploadType=media") else {
            throw CloudSyncError.networkError("Invalid Drive update URL.")
        }

        var request = URLRequest(url: url)
        request.httpMethod = "PATCH"
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = data

        let (_, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw CloudSyncError.networkError("Failed to update backup in Google Drive.")
        }
    }

    private func downloadDriveFile(fileID: String, accessToken: String) async throws -> Data {
        guard let url = URL(string: "https://www.googleapis.com/drive/v3/files/\(fileID)?alt=media") else {
            throw CloudSyncError.networkError("Invalid Drive download URL.")
        }

        var request = URLRequest(url: url)
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw CloudSyncError.networkError("Failed to download backup from Google Drive.")
        }
        return data
    }

    // MARK: - Token Management

    private func validAccessToken() async throws -> String {
        guard let token = KeychainStore.get(accessTokenKey) else {
            throw CloudSyncError.notSignedIn
        }
        let expiry = UserDefaults.standard.object(forKey: tokenExpiryDefaultsKey) as? Date ?? .distantPast
        if expiry > Date().addingTimeInterval(60) {
            return token
        }

        // Attempt silent refresh using stored refresh token
        guard let refreshToken = KeychainStore.get(refreshTokenKey),
              let clientID = googleClientID else {
            return token
        }
        let refreshed = try await refreshAccessToken(refreshToken: refreshToken, clientID: clientID)
        saveTokens(refreshed)
        return refreshed.accessToken
    }

    private func exchangeCodeForTokens(
        code: String,
        clientID: String,
        redirectURI: String,
        codeVerifier: String
    ) async throws -> GoogleTokenResponse {
        guard let url = URL(string: "https://oauth2.googleapis.com/token") else {
            throw CloudSyncError.authFailed("Invalid token URL.")
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Self.formURLEncoded([
            "code": code,
            "client_id": clientID,
            "redirect_uri": redirectURI,
            "grant_type": "authorization_code",
            "code_verifier": codeVerifier
        ])

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw CloudSyncError.authFailed("Token exchange failed.")
        }
        return try JSONDecoder().decode(GoogleTokenResponse.self, from: data)
    }

    private func refreshAccessToken(refreshToken: String, clientID: String) async throws -> GoogleTokenResponse {
        guard let url = URL(string: "https://oauth2.googleapis.com/token") else {
            throw CloudSyncError.authFailed("Invalid token refresh URL.")
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Self.formURLEncoded([
            "refresh_token": refreshToken,
            "client_id": clientID,
            "grant_type": "refresh_token"
        ])

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw CloudSyncError.authFailed("Session expired. Please sign in again.")
        }
        return try JSONDecoder().decode(GoogleTokenResponse.self, from: data)
    }

    private func fetchUserProfile(accessToken: String) async throws -> GoogleUserProfile {
        guard let url = URL(string: "https://openidconnect.googleapis.com/v1/userinfo") else {
            throw CloudSyncError.authFailed("Invalid profile URL.")
        }

        var request = URLRequest(url: url)
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw CloudSyncError.authFailed("Couldn't fetch Google profile.")
        }
        let decoded = try JSONDecoder().decode(GoogleUserInfoResponse.self, from: data)
        return GoogleUserProfile(
            name: decoded.name ?? decoded.email,
            email: decoded.email,
            pictureURLString: decoded.picture
        )
    }

    private func saveTokens(_ response: GoogleTokenResponse) {
        KeychainStore.set(response.accessToken, for: accessTokenKey)
        if let refresh = response.refreshToken {
            KeychainStore.set(refresh, for: refreshTokenKey)
        }
        let expiry = Date().addingTimeInterval(TimeInterval(response.expiresIn))
        UserDefaults.standard.set(expiry, forKey: tokenExpiryDefaultsKey)
    }

    private func persistProfile(_ profile: GoogleUserProfile) {
        if let data = try? JSONEncoder().encode(profile) {
            UserDefaults.standard.set(data, forKey: profileDefaultsKey)
        }
    }

    private func loadCachedSessionState() {
        lastSyncedAt = UserDefaults.standard.object(forKey: lastSyncedDefaultsKey) as? Date
        if KeychainStore.get(accessTokenKey) != nil,
           let data = UserDefaults.standard.data(forKey: profileDefaultsKey),
           let profile = try? JSONDecoder().decode(GoogleUserProfile.self, from: data) {
            userProfile = profile
        }
    }

    // MARK: - ASWebAuthenticationSession & PKCE Helpers

    private func startWebAuthSession(url: URL, callbackScheme: String) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            let session = ASWebAuthenticationSession(
                url: url,
                callbackURLScheme: callbackScheme
            ) { [weak self] callbackURL, error in
                self?.authSession = nil
                if let error = error as? ASWebAuthenticationSessionError, error.code == .canceledLogin {
                    continuation.resume(throwing: CloudSyncError.authCanceled)
                    return
                }
                if let error {
                    continuation.resume(throwing: CloudSyncError.authFailed(error.localizedDescription))
                    return
                }
                guard let callbackURL else {
                    continuation.resume(throwing: CloudSyncError.authFailed("No callback received."))
                    return
                }
                continuation.resume(returning: callbackURL)
            }
            session.presentationContextProvider = self
            session.prefersEphemeralWebBrowserSession = false
            self.authSession = session
            guard session.start() else {
                self.authSession = nil
                continuation.resume(
                    throwing: CloudSyncError.authFailed("iOS couldn't start the Google sign-in session.")
                )
                return
            }
        }
    }

    private static var registeredURLSchemes: Set<String> {
        let urlTypes = Bundle.main.object(forInfoDictionaryKey: "CFBundleURLTypes") as? [[String: Any]] ?? []
        return Set(urlTypes.flatMap { $0["CFBundleURLSchemes"] as? [String] ?? [] })
    }

    private static func generateCodeVerifier() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return base64URLEncode(Data(bytes))
    }

    private static func codeChallengeS256(for verifier: String) -> String {
        let digest = SHA256.hash(data: Data(verifier.utf8))
        return base64URLEncode(Data(digest))
    }

    private static func base64URLEncode(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private static func formURLEncoded(_ params: [String: String]) -> Data? {
        var components = URLComponents()
        components.queryItems = params.map { URLQueryItem(name: $0.key, value: $0.value) }
        return components.percentEncodedQuery?.data(using: .utf8)
    }
}

extension CloudSyncService: ASWebAuthenticationPresentationContextProviding {
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        let scene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first
        return scene?.keyWindow ?? ASPresentationAnchor()
    }
}

// MARK: - API Response Models

private struct GoogleTokenResponse: Decodable {
    let accessToken: String
    let expiresIn: Int
    let refreshToken: String?

    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case expiresIn = "expires_in"
        case refreshToken = "refresh_token"
    }
}

private struct GoogleUserInfoResponse: Decodable {
    let name: String?
    let email: String
    let picture: String?
}

private struct DriveFileListResponse: Decodable {
    struct FileItem: Decodable {
        let id: String
        let name: String
    }
    let files: [FileItem]
}
