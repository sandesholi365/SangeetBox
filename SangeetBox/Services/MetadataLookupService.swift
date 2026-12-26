import Foundation

struct MetadataLookupResult: Decodable, Identifiable, Sendable {
    let trackId: Int
    let trackName: String
    let artistName: String
    let collectionName: String?
    let primaryGenreName: String?
    let releaseDate: String?
    let artworkUrl100: String?

    var id: Int { trackId }
    var year: Int? { releaseDate.flatMap { Int($0.prefix(4)) } }

    var artworkURL: URL? {
        guard let artworkUrl100,
              let url = URL(string: artworkUrl100),
              url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased(),
              host == "mzstatic.com" || host.hasSuffix(".mzstatic.com") else {
            return nil
        }
        return url
    }
}

enum MetadataLookupError: LocalizedError {
    case invalidSearchURL
    case invalidResponse
    case requestFailed(Int)
    case invalidArtworkURL
    case invalidArtworkData

    var errorDescription: String? {
        switch self {
        case .invalidSearchURL:
            "Couldn't create an Apple Music catalog search request."
        case .invalidResponse:
            "Apple's music catalog returned an unexpected response."
        case .requestFailed(let status):
            "Apple's music catalog request failed (HTTP \(status))."
        case .invalidArtworkURL:
            "The selected result didn't include a valid Apple artwork URL."
        case .invalidArtworkData:
            "Apple returned artwork that couldn't be opened."
        }
    }
}

enum MetadataLookupService {
    private struct SearchResponse: Decodable {
        let results: [MetadataLookupResult]
    }

    static func search(_ query: String) async throws -> [MetadataLookupResult] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return [] }

        guard var components = URLComponents(string: "https://itunes.apple.com/search") else {
            throw MetadataLookupError.invalidSearchURL
        }
        components.queryItems = [
            URLQueryItem(name: "term", value: term),
            URLQueryItem(name: "entity", value: "song"),
            URLQueryItem(name: "limit", value: "20")
        ]
        guard let url = components.url else {
            throw MetadataLookupError.invalidSearchURL
        }

        let (data, response) = try await URLSession.shared.data(from: url)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw MetadataLookupError.invalidResponse
        }
        guard (200...299).contains(httpResponse.statusCode) else {
            throw MetadataLookupError.requestFailed(httpResponse.statusCode)
        }

        return try JSONDecoder().decode(SearchResponse.self, from: data).results
    }

    static func downloadArtwork(from result: MetadataLookupResult) async throws -> Data? {
        guard let url = result.artworkURL else {
            if result.artworkUrl100 == nil {
                return nil
            }
            throw MetadataLookupError.invalidArtworkURL
        }

        let (data, response) = try await URLSession.shared.data(from: url)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw MetadataLookupError.invalidResponse
        }
        guard (200...299).contains(httpResponse.statusCode) else {
            throw MetadataLookupError.requestFailed(httpResponse.statusCode)
        }
        guard let normalized = await ArtworkService.normalizeArtworkData(data) else {
            throw MetadataLookupError.invalidArtworkData
        }
        return normalized
    }
}
