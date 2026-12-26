import Foundation
import SwiftData

enum SpotifyEntityType: String, Sendable {
    case track
    case album
    case playlist

    var displayName: String {
        switch self {
        case .track: "Track"
        case .album: "Album"
        case .playlist: "Playlist"
        }
    }
}

struct SpotifyEntity: Equatable, Sendable {
    let type: SpotifyEntityType
    let id: String

    var canonicalURLString: String {
        "https://open.spotify.com/\(type.rawValue)/\(id)"
    }

    var embedURL: URL? {
        URL(string: "https://open.spotify.com/embed/\(type.rawValue)/\(id)?utm_source=generator&theme=0")
    }

    var appURI: URL? {
        URL(string: "spotify:\(type.rawValue):\(id)")
    }
}

struct RemoteTrackDraft: Identifiable, Sendable {
    let id = UUID()
    let source: TrackSource
    let identifier: String
    let syntheticFileName: String
    let canonicalURLString: String
    var title: String
    var artist: String
    var album: String
    var genre: String?
    var duration: Double
    var artworkData: Data?
    var isMusicVerified: Bool
    var entityLabel: String?
}

struct YouTubeSearchResult: Identifiable, Sendable {
    let id: String // videoID
    let title: String
    let channelTitle: String
    let thumbnailURL: URL?
    let duration: Double
    let viewCount: Int64?

    var formattedDuration: String? {
        guard duration > 0 else { return nil }
        let totalSeconds = Int(duration)
        let hours = totalSeconds / 3600
        let minutes = (totalSeconds % 3600) / 60
        let seconds = totalSeconds % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, seconds)
            : String(format: "%d:%02d", totalSeconds / 60, seconds)
    }

    var formattedViewCount: String? {
        guard let viewCount else { return nil }
        return NumberFormatter.localizedString(from: NSNumber(value: viewCount), number: .decimal)
    }

    var musicURLString: String {
        "https://music.youtube.com/watch?v=\(id)"
    }
}

enum MusicSourceError: LocalizedError {
    case invalidYouTubeURL
    case youtubeShortsNotSupported
    case youtubePlaylistOnlyURL
    case notMusicCategory
    case invalidSpotifyURL
    case metadataFetchFailed
    case duplicateTrack(String)
    case missingYouTubeAPIKey
    case invalidYouTubeAPIKey
    case searchFailed(String)

    var errorDescription: String? {
        switch self {
        case .invalidYouTubeURL:
            "Enter a valid YouTube or YouTube Music song link (for example, music.youtube.com/watch?v=...)."
        case .youtubeShortsNotSupported:
            "YouTube Shorts are excluded because Sangeet Box only adds music tracks."
        case .youtubePlaylistOnlyURL:
            "Paste an individual YouTube Music song link (with ?v=...) to add it to your library."
        case .notMusicCategory:
            "This video isn't categorized as Music on YouTube. Sangeet Box only allows music tracks."
        case .invalidSpotifyURL:
            "Enter a valid Spotify track, album, or playlist link (open.spotify.com/... or spotify:...)."
        case .metadataFetchFailed:
            "Couldn't fetch details for that link. Check your internet connection and verify the link is public."
        case .duplicateTrack(let title):
            "\"\(title)\" is already in your library."
        case .missingYouTubeAPIKey:
            "YouTube search is currently unavailable."
        case .invalidYouTubeAPIKey:
            "YouTube search is currently unavailable. Please try again later."
        case .searchFailed(let message):
            message
        }
    }
}

enum MusicSourceService {
    static var youtubeAPIKey: String? {
        DeveloperConfiguration.youtubeAPIKey
    }

    static var hasYouTubeAPIKey: Bool {
        guard let key = youtubeAPIKey else { return false }
        return !key.isEmpty
    }

    // MARK: - URL Parsing

    static func parseYouTubeVideoID(from raw: String) throws -> (videoID: String, isYouTubeMusicHost: Bool) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw MusicSourceError.invalidYouTubeURL }

        let normalized = trimmed.contains("://") ? trimmed : "https://\(trimmed)"
        guard let components = URLComponents(string: normalized),
              let host = components.host?.lowercased() else {
            throw MusicSourceError.invalidYouTubeURL
        }

        let isYouTubeMusicHost = host == "music.youtube.com"
        let isValidHost = isYouTubeMusicHost ||
            host == "youtube.com" ||
            host == "www.youtube.com" ||
            host == "m.youtube.com" ||
            host == "youtu.be" ||
            host == "www.youtube-nocookie.com" ||
            host == "youtube-nocookie.com"

        guard isValidHost else { throw MusicSourceError.invalidYouTubeURL }

        let path = components.path
        if path.lowercased().hasPrefix("/shorts/") {
            throw MusicSourceError.youtubeShortsNotSupported
        }

        var candidate: String?
        if host == "youtu.be" {
            candidate = path.split(separator: "/").first.map(String.init)
        } else if path.hasPrefix("/embed/") {
            candidate = path.split(separator: "/").dropFirst().first.map(String.init)
        } else if let v = components.queryItems?.first(where: { $0.name == "v" })?.value {
            candidate = v
        } else if path.lowercased().hasPrefix("/playlist") {
            throw MusicSourceError.youtubePlaylistOnlyURL
        }

        guard let videoID = candidate, isValidYouTubeID(videoID) else {
            throw MusicSourceError.invalidYouTubeURL
        }
        return (videoID, isYouTubeMusicHost)
    }

    static func parseSpotifyEntity(from raw: String) throws -> SpotifyEntity {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw MusicSourceError.invalidSpotifyURL }

        // Support spotify:track:<id> URIs
        if trimmed.lowercased().hasPrefix("spotify:") {
            let parts = trimmed.split(separator: ":").map(String.init)
            guard parts.count >= 3,
                  let type = SpotifyEntityType(rawValue: parts[1].lowercased()),
                  isValidSpotifyID(parts[2]) else {
                throw MusicSourceError.invalidSpotifyURL
            }
            return SpotifyEntity(type: type, id: parts[2])
        }

        let normalized = trimmed.contains("://") ? trimmed : "https://\(trimmed)"
        guard let components = URLComponents(string: normalized),
              let host = components.host?.lowercased(),
              host == "open.spotify.com" || host == "play.spotify.com" else {
            throw MusicSourceError.invalidSpotifyURL
        }

        var segments = components.path.split(separator: "/").map(String.init)
        // Strip locale prefix like /intl-en/
        if let first = segments.first, first.lowercased().hasPrefix("intl-") {
            segments.removeFirst()
        }

        guard segments.count >= 2,
              let type = SpotifyEntityType(rawValue: segments[0].lowercased()),
              isValidSpotifyID(segments[1]) else {
            throw MusicSourceError.invalidSpotifyURL
        }

        return SpotifyEntity(type: type, id: segments[1])
    }

    // MARK: - YouTube Metadata & Search

    static func fetchYouTubeDraft(from rawURL: String) async throws -> RemoteTrackDraft {
        let parsed = try parseYouTubeVideoID(from: rawURL)
        return try await fetchYouTubeDraft(videoID: parsed.videoID, isYouTubeMusicHost: parsed.isYouTubeMusicHost)
    }

    static func fetchYouTubeDraft(videoID: String, isYouTubeMusicHost: Bool = true) async throws -> RemoteTrackDraft {
        guard isValidYouTubeID(videoID) else { throw MusicSourceError.invalidYouTubeURL }
        let canonicalURL = "https://music.youtube.com/watch?v=\(videoID)"

        // If user provided a YouTube Data API v3 key, verify Music category (10) and get exact duration.
        if let apiKey = youtubeAPIKey, !apiKey.isEmpty {
            if let verified = try await fetchYouTubeVideoViaAPI(videoID: videoID, apiKey: apiKey) {
                return verified
            }
        }

        // Fallback to official public YouTube oEmbed API (no API key required).
        guard var components = URLComponents(string: "https://www.youtube.com/oembed") else {
            throw MusicSourceError.metadataFetchFailed
        }
        components.queryItems = [
            URLQueryItem(name: "url", value: "https://www.youtube.com/watch?v=\(videoID)"),
            URLQueryItem(name: "format", value: "json")
        ]
        guard let url = components.url else { throw MusicSourceError.metadataFetchFailed }

        let (data, response) = try await URLSession.shared.data(from: url)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw MusicSourceError.metadataFetchFailed
        }

        let decoded = try JSONDecoder().decode(OEmbedResponse.self, from: data)
        let parsed = splitArtistAndTitle(rawTitle: decoded.title, fallbackArtist: decoded.authorName)
        let thumbnailData = await downloadArtwork(from: decoded.thumbnailURL)

        return RemoteTrackDraft(
            source: .youtube,
            identifier: videoID,
            syntheticFileName: "remote:youtube:\(videoID)",
            canonicalURLString: canonicalURL,
            title: parsed.title,
            artist: parsed.artist,
            album: "YouTube Music",
            genre: nil,
            duration: 0,
            artworkData: thumbnailData,
            isMusicVerified: isYouTubeMusicHost,
            entityLabel: isYouTubeMusicHost ? "YT Music" : "Confirm Music"
        )
    }

    static func searchYouTubeMusic(query: String) async throws -> [YouTubeSearchResult] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        guard let apiKey = youtubeAPIKey, !apiKey.isEmpty else {
            throw MusicSourceError.missingYouTubeAPIKey
        }

        guard var components = URLComponents(string: "https://www.googleapis.com/youtube/v3/search") else {
            throw MusicSourceError.searchFailed("Couldn't build YouTube search URL.")
        }
        components.queryItems = [
            URLQueryItem(name: "part", value: "snippet"),
            URLQueryItem(name: "videoCategoryId", value: "10"), // Music only
            URLQueryItem(name: "videoEmbeddable", value: "true"),
            URLQueryItem(name: "type", value: "video"),
            URLQueryItem(name: "maxResults", value: "15"),
            URLQueryItem(name: "q", value: trimmed),
            URLQueryItem(name: "key", value: apiKey)
        ]
        guard let url = components.url else {
            throw MusicSourceError.searchFailed("Couldn't build YouTube search URL.")
        }

        let (data, response) = try await URLSession.shared.data(from: url)
        guard let http = response as? HTTPURLResponse else {
            throw MusicSourceError.searchFailed("No response from YouTube.")
        }
        if http.statusCode == 400 || http.statusCode == 403 {
            throw MusicSourceError.invalidYouTubeAPIKey
        }
        guard (200...299).contains(http.statusCode) else {
            throw MusicSourceError.searchFailed("YouTube search couldn't load. Check your connection and try again.")
        }

        let decoded = try JSONDecoder().decode(YouTubeSearchResponse.self, from: data)
        let results = decoded.items.compactMap { item -> YouTubeSearchResult? in
            guard let videoID = item.id.videoId else { return nil }
            let thumb = item.snippet.thumbnails.high?.url
                ?? item.snippet.thumbnails.medium?.url
                ?? item.snippet.thumbnails.`default`?.url
            return YouTubeSearchResult(
                id: videoID,
                title: decodeHTMLEntities(item.snippet.title),
                channelTitle: decodeHTMLEntities(item.snippet.channelTitle),
                thumbnailURL: thumb.flatMap(URL.init(string:)),
                duration: 0,
                viewCount: nil
            )
        }
        guard !results.isEmpty else { return [] }

        let videoDetails = try await fetchYouTubeDetails(videoIDs: results.map(\.id), apiKey: apiKey)
        var detailedResults = results.map { result in
            let details = videoDetails[result.id]
            return YouTubeSearchResult(
                id: result.id,
                title: result.title,
                channelTitle: result.channelTitle,
                thumbnailURL: result.thumbnailURL,
                duration: details?.duration ?? 0,
                viewCount: details?.viewCount
            )
        }
        guard let mostViewedIndex = detailedResults.indices.max(by: {
            (detailedResults[$0].viewCount ?? -1) < (detailedResults[$1].viewCount ?? -1)
        }), detailedResults[mostViewedIndex].viewCount != nil else {
            return detailedResults
        }

        let mostViewed = detailedResults.remove(at: mostViewedIndex)
        return [mostViewed] + detailedResults
    }

    static func fetchTrendingYouTubeMusic(
        regionCode: String = Locale.current.region?.identifier ?? "US"
    ) async throws -> [YouTubeSearchResult] {
        guard let apiKey = youtubeAPIKey, !apiKey.isEmpty else {
            throw MusicSourceError.missingYouTubeAPIKey
        }
        let normalizedRegionCode = regionCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let validRegionCode = normalizedRegionCode.count == 2 ? normalizedRegionCode : "US"

        guard var components = URLComponents(string: "https://www.googleapis.com/youtube/v3/videos") else {
            throw MusicSourceError.searchFailed("Couldn't build the YouTube trending URL.")
        }
        components.queryItems = [
            URLQueryItem(name: "part", value: "snippet,contentDetails,status"),
            URLQueryItem(name: "chart", value: "mostPopular"),
            URLQueryItem(name: "videoCategoryId", value: "10"),
            URLQueryItem(name: "regionCode", value: validRegionCode),
            URLQueryItem(name: "maxResults", value: "20"),
            URLQueryItem(name: "key", value: apiKey)
        ]
        guard let url = components.url else {
            throw MusicSourceError.searchFailed("Couldn't build the YouTube trending URL.")
        }

        let (data, response) = try await URLSession.shared.data(from: url)
        guard let http = response as? HTTPURLResponse else {
            throw MusicSourceError.searchFailed("No response from YouTube.")
        }
        guard (200...299).contains(http.statusCode) else {
            throw MusicSourceError.searchFailed(
                "Couldn't load YouTube Music trends. Check your search setup and internet connection, then try again."
            )
        }

        let decoded = try JSONDecoder().decode(YouTubeVideosResponse.self, from: data)
        return decoded.items.compactMap { item in
            guard item.snippet.categoryId == "10", item.status?.embeddable != false else { return nil }
            let thumbnailURL = item.snippet.thumbnails.maxres?.url
                ?? item.snippet.thumbnails.high?.url
                ?? item.snippet.thumbnails.medium?.url
                ?? item.snippet.thumbnails.`default`?.url
            return YouTubeSearchResult(
                id: item.id,
                title: decodeHTMLEntities(item.snippet.title),
                channelTitle: decodeHTMLEntities(item.snippet.channelTitle),
                thumbnailURL: thumbnailURL.flatMap(URL.init(string:)),
                duration: parseISO8601Duration(item.contentDetails.duration),
                viewCount: nil
            )
        }
    }

    static func makeYouTubeTrack(from result: YouTubeSearchResult) -> Track {
        Track(
            title: result.title,
            artist: cleanChannelName(result.channelTitle),
            album: "YouTube Music",
            fileName: "remote:youtube:\(result.id)",
            duration: result.duration,
            remoteURLString: result.musicURLString,
            genre: "Music",
            sourceRaw: TrackSource.youtube.rawValue
        )
    }

    static func makeYouTubeDraft(from result: YouTubeSearchResult) async -> RemoteTrackDraft {
        let artworkData = await downloadArtwork(from: result.thumbnailURL?.absoluteString)
        return RemoteTrackDraft(
            source: .youtube,
            identifier: result.id,
            syntheticFileName: "remote:youtube:\(result.id)",
            canonicalURLString: result.musicURLString,
            title: result.title,
            artist: cleanChannelName(result.channelTitle),
            album: "YouTube Music",
            genre: "Music",
            duration: result.duration,
            artworkData: artworkData,
            isMusicVerified: true,
            entityLabel: "Verified Music"
        )
    }

    private static func fetchYouTubeDetails(
        videoIDs: [String],
        apiKey: String
    ) async throws -> [String: (duration: Double, viewCount: Int64?)] {
        guard var components = URLComponents(string: "https://www.googleapis.com/youtube/v3/videos") else {
            throw MusicSourceError.searchFailed("Couldn't build the YouTube video details URL.")
        }
        components.queryItems = [
            URLQueryItem(name: "part", value: "snippet,contentDetails,status,statistics"),
            URLQueryItem(name: "id", value: videoIDs.joined(separator: ",")),
            URLQueryItem(name: "key", value: apiKey)
        ]
        guard let url = components.url else {
            throw MusicSourceError.searchFailed("Couldn't build the YouTube video details URL.")
        }

        let (data, response) = try await URLSession.shared.data(from: url)
        guard let http = response as? HTTPURLResponse else {
            throw MusicSourceError.searchFailed("No response from YouTube.")
        }
        if http.statusCode == 400 || http.statusCode == 403 {
            throw MusicSourceError.invalidYouTubeAPIKey
        }
        guard (200...299).contains(http.statusCode) else {
            throw MusicSourceError.searchFailed("YouTube search couldn't load. Check your connection and try again.")
        }

        let decoded = try JSONDecoder().decode(YouTubeVideosResponse.self, from: data)
        return Dictionary(uniqueKeysWithValues: decoded.items.map { item in
            (
                item.id,
                (
                    duration: parseISO8601Duration(item.contentDetails.duration),
                    viewCount: item.statistics?.viewCount.flatMap { Int64($0) }
                )
            )
        })
    }

    // MARK: - Spotify Metadata

    static func fetchSpotifyDraft(from rawURL: String) async throws -> RemoteTrackDraft {
        let entity = try parseSpotifyEntity(from: rawURL)
        guard var components = URLComponents(string: "https://open.spotify.com/oembed") else {
            throw MusicSourceError.metadataFetchFailed
        }
        components.queryItems = [
            URLQueryItem(name: "url", value: entity.canonicalURLString)
        ]
        guard let url = components.url else { throw MusicSourceError.metadataFetchFailed }

        let (data, response) = try await URLSession.shared.data(from: url)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw MusicSourceError.metadataFetchFailed
        }

        let decoded = try JSONDecoder().decode(OEmbedResponse.self, from: data)
        let cleanedTitle = decoded.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let parsed = splitArtistAndTitle(
            rawTitle: cleanedTitle,
            fallbackArtist: entity.type == .playlist ? "Spotify Playlist" : "Spotify"
        )
        let thumbnailData = await downloadArtwork(from: decoded.thumbnailURL)

        return RemoteTrackDraft(
            source: .spotify,
            identifier: entity.id,
            syntheticFileName: "remote:spotify:\(entity.type.rawValue):\(entity.id)",
            canonicalURLString: entity.canonicalURLString,
            title: parsed.title,
            artist: parsed.artist,
            album: entity.type == .track ? "Spotify" : entity.type.displayName,
            genre: nil,
            duration: 0,
            artworkData: thumbnailData,
            isMusicVerified: true,
            entityLabel: entity.type.displayName
        )
    }

    // MARK: - SwiftData Persistence

    @MainActor
    static func insertTrack(from draft: RemoteTrackDraft, context: ModelContext) throws -> Track {
        let targetFileName = draft.syntheticFileName
        let descriptor = FetchDescriptor<Track>(predicate: #Predicate { $0.fileName == targetFileName })
        if let existing = try? context.fetch(descriptor), let first = existing.first {
            throw MusicSourceError.duplicateTrack(first.title)
        }

        let trimmedTitle = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedArtist = draft.artist.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedAlbum = draft.album.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedGenre = draft.genre?.trimmingCharacters(in: .whitespacesAndNewlines)

        let track = Track(
            title: trimmedTitle.isEmpty ? "Untitled Track" : trimmedTitle,
            artist: trimmedArtist.isEmpty ? draft.source.displayName : trimmedArtist,
            album: trimmedAlbum.isEmpty ? draft.source.displayName : trimmedAlbum,
            fileName: targetFileName,
            duration: draft.duration,
            remoteURLString: draft.canonicalURLString,
            artworkData: draft.artworkData,
            genre: (trimmedGenre?.isEmpty == false) ? trimmedGenre : nil,
            sourceRaw: draft.source.rawValue
        )
        context.insert(track)
        try context.save()
        return track
    }

    // MARK: - Helpers

    private static func fetchYouTubeVideoViaAPI(videoID: String, apiKey: String) async throws -> RemoteTrackDraft? {
        guard var components = URLComponents(string: "https://www.googleapis.com/youtube/v3/videos") else {
            return nil
        }
        components.queryItems = [
            URLQueryItem(name: "part", value: "snippet,contentDetails"),
            URLQueryItem(name: "id", value: videoID),
            URLQueryItem(name: "key", value: apiKey)
        ]
        guard let url = components.url else { return nil }

        let (data, response) = try await URLSession.shared.data(from: url)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            return nil
        }

        let decoded = try JSONDecoder().decode(YouTubeVideosResponse.self, from: data)
        guard let item = decoded.items.first else {
            throw MusicSourceError.metadataFetchFailed
        }

        // Enforce YouTube Music category (categoryId == "10")
        guard item.snippet.categoryId == "10" else {
            throw MusicSourceError.notMusicCategory
        }

        let parsed = splitArtistAndTitle(rawTitle: item.snippet.title, fallbackArtist: item.snippet.channelTitle)
        let thumbURLString = item.snippet.thumbnails.maxres?.url
            ?? item.snippet.thumbnails.high?.url
            ?? item.snippet.thumbnails.medium?.url
            ?? item.snippet.thumbnails.`default`?.url
        let artworkData = await downloadArtwork(from: thumbURLString)
        let durationSeconds = parseISO8601Duration(item.contentDetails.duration)

        return RemoteTrackDraft(
            source: .youtube,
            identifier: videoID,
            syntheticFileName: "remote:youtube:\(videoID)",
            canonicalURLString: "https://music.youtube.com/watch?v=\(videoID)",
            title: parsed.title,
            artist: parsed.artist,
            album: "YouTube Music",
            genre: "Music",
            duration: durationSeconds,
            artworkData: artworkData,
            isMusicVerified: true,
            entityLabel: "Verified Music"
        )
    }

    private static func downloadArtwork(from urlString: String?) async -> Data? {
        guard let urlString, let url = URL(string: urlString) else { return nil }
        guard let (data, response) = try? await URLSession.shared.data(from: url),
              let http = response as? HTTPURLResponse,
              (200...299).contains(http.statusCode) else {
            return nil
        }
        return await ArtworkService.normalizeArtworkData(data)
    }

    private static func isValidYouTubeID(_ value: String) -> Bool {
        guard value.count == 11 else { return false }
        return value.unicodeScalars.allSatisfy { scalar in
            CharacterSet.alphanumerics.contains(scalar) || scalar == "-" || scalar == "_"
        }
    }

    private static func isValidSpotifyID(_ value: String) -> Bool {
        guard value.count >= 10 && value.count <= 40 else { return false }
        return value.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) }
    }

    private static func cleanChannelName(_ name: String) -> String {
        var cleaned = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasSuffix(" - Topic") {
            cleaned = String(cleaned.dropLast(" - Topic".count))
        }
        if cleaned.hasSuffix("VEVO") && cleaned.count > 4 {
            cleaned = String(cleaned.dropLast(4)).trimmingCharacters(in: .whitespaces)
        }
        return cleaned.isEmpty ? "Unknown Artist" : cleaned
    }

    private static func stripTitleNoise(_ title: String) -> String {
        let patterns = [
            #"\s*\((official\s*(music\s*)?(video|audio|lyric\s*video|visualizer)|lyrics?|hd|4k|full\s*song|full\s*video|audio)\)"#,
            #"\s*\[(official\s*(music\s*)?(video|audio|lyric\s*video|visualizer)|lyrics?|hd|4k|full\s*song|full\s*video|audio)\]"#,
            #"\s*\|\s*official.*$"#
        ]
        var result = title.trimmingCharacters(in: .whitespacesAndNewlines)
        for pattern in patterns {
            result = result.replacingOccurrences(
                of: pattern,
                with: "",
                options: [.regularExpression, .caseInsensitive]
            )
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func splitArtistAndTitle(rawTitle: String, fallbackArtist: String?) -> (artist: String, title: String) {
        let cleanedTitle = stripTitleNoise(rawTitle)
        let cleanedFallback = cleanChannelName(fallbackArtist ?? "")

        for separator in [" - ", " – ", " — "] {
            let parts = cleanedTitle.components(separatedBy: separator)
            if parts.count == 2 {
                let left = parts[0].trimmingCharacters(in: .whitespacesAndNewlines)
                let right = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
                if !left.isEmpty && !right.isEmpty {
                    return (artist: left, title: right)
                }
            }
        }

        return (artist: cleanedFallback, title: cleanedTitle.isEmpty ? rawTitle : cleanedTitle)
    }

    private static func parseISO8601Duration(_ iso: String) -> Double {
        let pattern = #"PT(?:(\d+)H)?(?:(\d+)M)?(?:(\d+)S)?"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: iso, range: NSRange(iso.startIndex..., in: iso)) else {
            return 0
        }
        func value(at index: Int) -> Double {
            guard let range = Range(match.range(at: index), in: iso) else { return 0 }
            return Double(iso[range]) ?? 0
        }
        return value(at: 1) * 3600 + value(at: 2) * 60 + value(at: 3)
    }

    private static func decodeHTMLEntities(_ string: String) -> String {
        string
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
    }
}

// MARK: - Codable API Responses

private struct OEmbedResponse: Decodable {
    let title: String
    let authorName: String?
    let thumbnailURL: String?

    enum CodingKeys: String, CodingKey {
        case title
        case authorName = "author_name"
        case thumbnailURL = "thumbnail_url"
    }
}

private struct YouTubeSearchResponse: Decodable {
    let items: [YouTubeSearchItem]
}

private struct YouTubeSearchItem: Decodable {
    struct ID: Decodable {
        let videoId: String?
    }
    struct Snippet: Decodable {
        let title: String
        let channelTitle: String
        let thumbnails: YouTubeThumbnails
    }
    let id: ID
    let snippet: Snippet
}

private struct YouTubeVideosResponse: Decodable {
    let items: [YouTubeVideoItem]
}

private struct YouTubeVideoItem: Decodable {
    struct Snippet: Decodable {
        let title: String
        let channelTitle: String
        let categoryId: String?
        let thumbnails: YouTubeThumbnails
    }
    struct ContentDetails: Decodable {
        let duration: String
    }
    struct Status: Decodable {
        let embeddable: Bool?
    }
    struct Statistics: Decodable {
        let viewCount: String?
    }
    let id: String
    let snippet: Snippet
    let contentDetails: ContentDetails
    let status: Status?
    let statistics: Statistics?
}

private struct YouTubeThumbnails: Decodable {
    struct Thumbnail: Decodable {
        let url: String
    }
    let `default`: Thumbnail?
    let medium: Thumbnail?
    let high: Thumbnail?
    let maxres: Thumbnail?
}
