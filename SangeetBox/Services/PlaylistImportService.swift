import Foundation
import SwiftData

struct ImportedPlaylistItem: Identifiable, Sendable {
    let id = UUID()
    let source: TrackSource
    let identifier: String
    let syntheticFileName: String
    let canonicalURLString: String
    var title: String
    var artist: String
    var album: String
    var duration: Double
    var thumbnailURLString: String?
    var isSelected: Bool = true
}

struct ImportedPlaylistDraft: Identifiable, Sendable {
    let id = UUID()
    let source: TrackSource
    var name: String
    let canonicalURLString: String
    let coverArtworkData: Data?
    var items: [ImportedPlaylistItem]
    let usedPartialPublicFeed: Bool
}

enum PlaylistImportError: LocalizedError {
    case invalidYouTubePlaylistURL
    case invalidSpotifyPlaylistURL
    case fetchFailed(String)
    case emptyPlaylist
    case noTracksSelected

    var errorDescription: String? {
        switch self {
        case .invalidYouTubePlaylistURL:
            "Enter a valid YouTube or YouTube Music playlist link (containing ?list=...)."
        case .invalidSpotifyPlaylistURL:
            "Enter a valid Spotify playlist or album link (open.spotify.com/playlist/... or /album/...)."
        case .fetchFailed(let msg):
            msg
        case .emptyPlaylist:
            "No importable tracks were found in that collection. Check its access and make sure it contains available tracks."
        case .noTracksSelected:
            "Select at least one song to import."
        }
    }
}

enum PlaylistImportService {
    private static let maxYouTubeAPIPages = 4 // Up to 200 tracks

    // MARK: - URL Parsing

    static func parseYouTubePlaylistID(from raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let normalized = trimmed.contains("://") ? trimmed : "https://\(trimmed)"
        guard let components = URLComponents(string: normalized),
              let host = components.host?.lowercased(),
              host.contains("youtube.com") || host == "youtu.be" else {
            return nil
        }
        guard let listID = components.queryItems?.first(where: { $0.name == "list" })?.value,
              listID.count >= 8 else {
            return nil
        }
        let valid = listID.unicodeScalars.allSatisfy {
            CharacterSet.alphanumerics.contains($0) || $0 == "-" || $0 == "_"
        }
        return valid ? listID : nil
    }

    static func isSpotifyCollectionURL(_ raw: String) -> Bool {
        guard let entity = try? MusicSourceService.parseSpotifyEntity(from: raw) else { return false }
        return entity.type == .playlist || entity.type == .album
    }

    // MARK: - YouTube / YouTube Music Playlist Fetching

    static func fetchYouTubePlaylist(from raw: String) async throws -> ImportedPlaylistDraft {
        guard let playlistID = parseYouTubePlaylistID(from: raw) else {
            throw PlaylistImportError.invalidYouTubePlaylistURL
        }
        let canonicalURL = "https://music.youtube.com/playlist?list=\(playlistID)"

        if let apiKey = MusicSourceService.youtubeAPIKey, !apiKey.isEmpty {
            if let apiDraft = try? await fetchYouTubePlaylistViaAPI(
                playlistID: playlistID,
                canonicalURL: canonicalURL,
                apiKey: apiKey
            ) {
                return apiDraft
            }
        }

        // Official public YouTube Atom RSS feed fallback (no API key required; up to 15 items)
        return try await fetchYouTubePlaylistViaRSS(playlistID: playlistID, canonicalURL: canonicalURL)
    }

    private static func fetchYouTubePlaylistViaAPI(
        playlistID: String,
        canonicalURL: String,
        apiKey: String
    ) async throws -> ImportedPlaylistDraft {
        // 1. Fetch playlist title & cover art
        var metaComponents = URLComponents(string: "https://www.googleapis.com/youtube/v3/playlists")!
        metaComponents.queryItems = [
            URLQueryItem(name: "part", value: "snippet"),
            URLQueryItem(name: "id", value: playlistID),
            URLQueryItem(name: "key", value: apiKey)
        ]
        let (metaData, metaResp) = try await URLSession.shared.data(from: metaComponents.url!)
        guard let metaHTTP = metaResp as? HTTPURLResponse, (200...299).contains(metaHTTP.statusCode) else {
            throw PlaylistImportError.fetchFailed("Couldn't fetch YouTube playlist details.")
        }
        let meta = try JSONDecoder().decode(YTPlaylistMetaResponse.self, from: metaData)
        guard let playlistSnippet = meta.items.first?.snippet else {
            throw PlaylistImportError.emptyPlaylist
        }

        let coverURL = playlistSnippet.thumbnails?.maxres?.url
            ?? playlistSnippet.thumbnails?.high?.url
            ?? playlistSnippet.thumbnails?.medium?.url
            ?? playlistSnippet.thumbnails?.`default`?.url
        let coverData = await downloadArtwork(from: coverURL)

        // 2. Paginate through playlistItems
        var items: [ImportedPlaylistItem] = []
        var pageToken: String?

        for _ in 0..<maxYouTubeAPIPages {
            var listComponents = URLComponents(string: "https://www.googleapis.com/youtube/v3/playlistItems")!
            var queryItems = [
                URLQueryItem(name: "part", value: "snippet"),
                URLQueryItem(name: "maxResults", value: "50"),
                URLQueryItem(name: "playlistId", value: playlistID),
                URLQueryItem(name: "key", value: apiKey)
            ]
            if let pageToken {
                queryItems.append(URLQueryItem(name: "pageToken", value: pageToken))
            }
            listComponents.queryItems = queryItems

            let (listData, listResp) = try await URLSession.shared.data(from: listComponents.url!)
            guard let listHTTP = listResp as? HTTPURLResponse, (200...299).contains(listHTTP.statusCode) else {
                break
            }
            let decoded = try JSONDecoder().decode(YTPlaylistItemsResponse.self, from: listData)

            for item in decoded.items {
                guard let videoID = item.snippet.resourceId?.videoId, !videoID.isEmpty else { continue }
                let rawTitle = item.snippet.title.trimmingCharacters(in: .whitespacesAndNewlines)
                if rawTitle == "Deleted video" || rawTitle == "Private video" || rawTitle.isEmpty {
                    continue
                }
                let rawArtist = item.snippet.videoOwnerChannelTitle ?? item.snippet.channelTitle ?? "YouTube Music"
                let split = splitArtistAndTitle(rawTitle: rawTitle, fallbackArtist: rawArtist)
                let thumb = item.snippet.thumbnails?.medium?.url
                    ?? item.snippet.thumbnails?.high?.url
                    ?? item.snippet.thumbnails?.`default`?.url

                items.append(
                    ImportedPlaylistItem(
                        source: .youtube,
                        identifier: videoID,
                        syntheticFileName: "remote:youtube:\(videoID)",
                        canonicalURLString: "https://music.youtube.com/watch?v=\(videoID)",
                        title: split.title,
                        artist: split.artist,
                        album: playlistSnippet.title,
                        duration: 0,
                        thumbnailURLString: thumb
                    )
                )
            }

            guard let next = decoded.nextPageToken, !next.isEmpty else { break }
            pageToken = next
        }

        guard !items.isEmpty else {
            throw PlaylistImportError.emptyPlaylist
        }

        return ImportedPlaylistDraft(
            source: .youtube,
            name: playlistSnippet.title,
            canonicalURLString: canonicalURL,
            coverArtworkData: coverData,
            items: items,
            usedPartialPublicFeed: false
        )
    }

    private static func fetchYouTubePlaylistViaRSS(
        playlistID: String,
        canonicalURL: String
    ) async throws -> ImportedPlaylistDraft {
        guard let url = URL(string: "https://www.youtube.com/feeds/videos.xml?playlist_id=\(playlistID)") else {
            throw PlaylistImportError.invalidYouTubePlaylistURL
        }
        let (data, response) = try await URLSession.shared.data(from: url)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw PlaylistImportError.fetchFailed("Couldn't read that YouTube playlist. Make sure it's Public or Unlisted.")
        }

        let parsed = YouTubeRSSParser.parse(data: data)
        guard !parsed.entries.isEmpty else {
            throw PlaylistImportError.emptyPlaylist
        }

        let playlistName = parsed.feedTitle.isEmpty ? "YouTube Playlist" : parsed.feedTitle
        let items = parsed.entries.map { entry in
            let split = splitArtistAndTitle(rawTitle: entry.title, fallbackArtist: entry.author)
            return ImportedPlaylistItem(
                source: .youtube,
                identifier: entry.videoID,
                syntheticFileName: "remote:youtube:\(entry.videoID)",
                canonicalURLString: "https://music.youtube.com/watch?v=\(entry.videoID)",
                title: split.title,
                artist: split.artist,
                album: playlistName,
                duration: 0,
                thumbnailURLString: "https://i.ytimg.com/vi/\(entry.videoID)/hqdefault.jpg"
            )
        }

        let coverData = await downloadArtwork(from: items.first?.thumbnailURLString)

        return ImportedPlaylistDraft(
            source: .youtube,
            name: playlistName,
            canonicalURLString: canonicalURL,
            coverArtworkData: coverData,
            items: items,
            usedPartialPublicFeed: true
        )
    }

    // MARK: - Spotify Playlist / Album Fetching

    @MainActor
    static func fetchSpotifyCollection(from raw: String) async throws -> ImportedPlaylistDraft {
        let entity = try MusicSourceService.parseSpotifyEntity(from: raw)
        guard entity.type == .playlist || entity.type == .album else {
            throw PlaylistImportError.invalidSpotifyPlaylistURL
        }

        let api = SpotifyWebAPIService.shared
        let collection = try await fetchSpotifyCollectionDetails(entity, using: api)
        let artworkData = await downloadArtwork(from: collection.coverURLString)
        let items: [ImportedPlaylistItem]

        if entity.type == .playlist {
            items = try await fetchSpotifyPlaylistItems(
                entityID: entity.id,
                collectionName: collection.name,
                collectionCoverURL: collection.coverURLString,
                using: api
            )
        } else {
            items = try await fetchSpotifyAlbumItems(
                entityID: entity.id,
                collectionName: collection.name,
                collectionCoverURL: collection.coverURLString,
                using: api
            )
        }

        guard !items.isEmpty else {
            throw PlaylistImportError.emptyPlaylist
        }

        return ImportedPlaylistDraft(
            source: .spotify,
            name: collection.name,
            canonicalURLString: entity.canonicalURLString,
            coverArtworkData: artworkData,
            items: items,
            usedPartialPublicFeed: false
        )
    }

    private static func fetchSpotifyCollectionDetails(
        _ entity: SpotifyEntity,
        using api: SpotifyWebAPIService
    ) async throws -> (name: String, coverURLString: String?) {
        let path = entity.type == .playlist ? "playlists" : "albums"
        guard var components = URLComponents(string: "https://api.spotify.com/v1/\(path)/\(entity.id)") else {
            throw SpotifyAuthorizationError.invalidResponse
        }
        components.queryItems = [URLQueryItem(name: "fields", value: "name,images")]
        guard let url = components.url else {
            throw SpotifyAuthorizationError.invalidResponse
        }

        let data = try await api.authorizedData(from: url)
        let details = try JSONDecoder().decode(SpotifyCollectionResponse.self, from: data)
        let name = details.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return (
            name.isEmpty ? (entity.type == .playlist ? "Spotify Playlist" : "Spotify Album") : name,
            details.images?.first?.url
        )
    }

    private static func fetchSpotifyPlaylistItems(
        entityID: String,
        collectionName: String,
        collectionCoverURL: String?,
        using api: SpotifyWebAPIService
    ) async throws -> [ImportedPlaylistItem] {
        var offset = 0
        var importedItems: [ImportedPlaylistItem] = []

        while true {
            guard var components = URLComponents(string: "https://api.spotify.com/v1/playlists/\(entityID)/items") else {
                throw SpotifyAuthorizationError.invalidResponse
            }
            components.queryItems = [
                URLQueryItem(name: "limit", value: "100"),
                URLQueryItem(name: "offset", value: String(offset))
            ]
            guard let url = components.url else {
                throw SpotifyAuthorizationError.invalidResponse
            }

            let data = try await api.authorizedData(from: url)
            let page = try JSONDecoder().decode(SpotifyPlaylistItemsResponse.self, from: data)
            let pageItems = page.items.compactMap { item in
                makeSpotifyImportedItem(
                    item.item ?? item.track,
                    isLocal: item.isLocal,
                    collectionName: collectionName,
                    collectionCoverURL: collectionCoverURL
                )
            }
            importedItems.append(contentsOf: pageItems)

            guard page.next != nil, !page.items.isEmpty else { break }
            offset += page.items.count
        }
        return importedItems
    }

    private static func fetchSpotifyAlbumItems(
        entityID: String,
        collectionName: String,
        collectionCoverURL: String?,
        using api: SpotifyWebAPIService
    ) async throws -> [ImportedPlaylistItem] {
        var offset = 0
        var importedItems: [ImportedPlaylistItem] = []

        while true {
            guard var components = URLComponents(string: "https://api.spotify.com/v1/albums/\(entityID)/tracks") else {
                throw SpotifyAuthorizationError.invalidResponse
            }
            components.queryItems = [
                URLQueryItem(name: "limit", value: "50"),
                URLQueryItem(name: "offset", value: String(offset))
            ]
            guard let url = components.url else {
                throw SpotifyAuthorizationError.invalidResponse
            }

            let data = try await api.authorizedData(from: url)
            let page = try JSONDecoder().decode(SpotifyAlbumTracksResponse.self, from: data)
            importedItems.append(contentsOf: page.items.compactMap { track in
                makeSpotifyImportedItem(
                    track,
                    isLocal: false,
                    collectionName: collectionName,
                    collectionCoverURL: collectionCoverURL
                )
            })

            guard page.next != nil, !page.items.isEmpty else { break }
            offset += page.items.count
        }
        return importedItems
    }

    private static func makeSpotifyImportedItem(
        _ track: SpotifyAPITrack?,
        isLocal: Bool?,
        collectionName: String,
        collectionCoverURL: String?
    ) -> ImportedPlaylistItem? {
        guard let track,
              isLocal != true,
              track.isLocal != true,
              track.type == nil || track.type == "track",
              let identifier = track.id,
              let title = track.name,
              !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }

        let artist = track.artists?.compactMap(\.name).joined(separator: ", ") ?? ""
        let thumbnailURL = track.album?.images?.first?.url ?? collectionCoverURL
        return ImportedPlaylistItem(
            source: .spotify,
            identifier: identifier,
            syntheticFileName: "remote:spotify:track:\(identifier)",
            canonicalURLString: "https://open.spotify.com/track/\(identifier)",
            title: title,
            artist: artist.isEmpty ? "Spotify" : artist,
            album: track.album?.name ?? collectionName,
            duration: Double(track.durationMS ?? 0) / 1000,
            thumbnailURLString: thumbnailURL
        )
    }

    // MARK: - SwiftData Persistence

    @MainActor
    static func importPlaylist(
        draft: ImportedPlaylistDraft,
        context: ModelContext,
        existingTracks: [Track]
    ) async throws -> (playlist: UserPlaylist, addedSongs: Int, reusedSongs: Int) {
        let selectedItems = draft.items.filter(\.isSelected)
        guard !selectedItems.isEmpty else {
            throw PlaylistImportError.noTracksSelected
        }

        var tracksByFileName = Dictionary(uniqueKeysWithValues: existingTracks.map { ($0.fileName, $0) })
        var orderedIDs: [UUID] = []
        var addedCount = 0
        var reusedCount = 0

        // Fetch individual thumbnails for up to 25 new tracks; use playlist cover beyond that for instant speed.
        var fetchedThumbs = 0
        let maxIndividualThumbs = 25

        for item in selectedItems {
            if let existing = tracksByFileName[item.syntheticFileName] {
                orderedIDs.append(existing.id)
                reusedCount += 1
                continue
            }

            var artworkData = draft.coverArtworkData
            if (item.source == .youtube || item.source == .spotify),
               fetchedThumbs < maxIndividualThumbs,
               let thumbURL = item.thumbnailURLString {
                if let specific = await downloadArtwork(from: thumbURL) {
                    artworkData = specific
                    fetchedThumbs += 1
                }
            }

            let track = Track(
                title: item.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Untitled Track" : item.title,
                artist: item.artist.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? item.source.displayName : item.artist,
                album: item.album.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? draft.name : item.album,
                fileName: item.syntheticFileName,
                duration: item.duration,
                remoteURLString: item.canonicalURLString,
                artworkData: artworkData,
                sourceRaw: item.source.rawValue
            )
            context.insert(track)
            tracksByFileName[track.fileName] = track
            orderedIDs.append(track.id)
            addedCount += 1
        }

        let trimmedName = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let playlist = UserPlaylist(
            name: trimmedName.isEmpty ? "\(draft.source.displayName) Playlist" : trimmedName,
            trackIDs: orderedIDs
        )
        context.insert(playlist)
        try context.save()

        return (playlist, addedCount, reusedCount)
    }

    // MARK: - Helpers

    private static func downloadArtwork(from urlString: String?) async -> Data? {
        guard let urlString, let url = URL(string: urlString) else { return nil }
        guard let (data, response) = try? await URLSession.shared.data(from: url),
              let http = response as? HTTPURLResponse,
              (200...299).contains(http.statusCode) else {
            return nil
        }
        return await ArtworkService.normalizeArtworkData(data)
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

    private static func splitArtistAndTitle(rawTitle: String, fallbackArtist: String) -> (artist: String, title: String) {
        let patterns = [
            #"\s*\((official\s*(music\s*)?(video|audio|lyric\s*video|visualizer)|lyrics?|hd|4k|full\s*song|full\s*video|audio)\)"#,
            #"\s*\[(official\s*(music\s*)?(video|audio|lyric\s*video|visualizer)|lyrics?|hd|4k|full\s*song|full\s*video|audio)\]"#,
            #"\s*\|\s*official.*$"#
        ]
        var cleaned = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        for pattern in patterns {
            cleaned = cleaned.replacingOccurrences(of: pattern, with: "", options: [.regularExpression, .caseInsensitive])
        }
        cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)

        let fallback = cleanChannelName(fallbackArtist)
        for separator in [" - ", " – ", " — "] {
            let parts = cleaned.components(separatedBy: separator)
            if parts.count == 2 {
                let left = parts[0].trimmingCharacters(in: .whitespacesAndNewlines)
                let right = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
                if !left.isEmpty && !right.isEmpty {
                    return (left, right)
                }
            }
        }
        return (fallback, cleaned.isEmpty ? rawTitle : cleaned)
    }
}

// MARK: - YouTube RSS Parser

private final class YouTubeRSSParser: NSObject, XMLParserDelegate {
    struct Entry {
        var videoID: String
        var title: String
        var author: String
    }

    private(set) var feedTitle = ""
    private(set) var entries: [Entry] = []

    private var insideEntry = false
    private var currentElement = ""
    private var buffer = ""
    private var currentVideoID = ""
    private var currentTitle = ""
    private var currentAuthor = ""

    static func parse(data: Data) -> YouTubeRSSParser {
        let parserDelegate = YouTubeRSSParser()
        let parser = XMLParser(data: data)
        parser.delegate = parserDelegate
        parser.parse()
        return parserDelegate
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        currentElement = elementName
        buffer = ""
        if elementName == "entry" {
            insideEntry = true
            currentVideoID = ""
            currentTitle = ""
            currentAuthor = ""
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        buffer += string
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let text = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
        if insideEntry {
            if elementName == "yt:videoId" || elementName == "videoId" {
                currentVideoID = text
            } else if elementName == "title" {
                currentTitle = text
            } else if elementName == "name" {
                currentAuthor = text
            } else if elementName == "entry" {
                if !currentVideoID.isEmpty && !currentTitle.isEmpty {
                    entries.append(Entry(videoID: currentVideoID, title: currentTitle, author: currentAuthor))
                }
                insideEntry = false
            }
        } else if elementName == "title" && feedTitle.isEmpty {
            feedTitle = text
        }
        buffer = ""
    }
}

// MARK: - YouTube Data API Models

private struct YTPlaylistMetaResponse: Decodable {
    struct Item: Decodable {
        let snippet: Snippet
    }
    struct Snippet: Decodable {
        let title: String
        let thumbnails: YTThumbs?
    }
    let items: [Item]
}

private struct YTPlaylistItemsResponse: Decodable {
    struct Item: Decodable {
        let snippet: Snippet
    }
    struct Snippet: Decodable {
        struct ResourceID: Decodable {
            let videoId: String?
        }
        let title: String
        let channelTitle: String?
        let videoOwnerChannelTitle: String?
        let resourceId: ResourceID?
        let thumbnails: YTThumbs?
    }
    let nextPageToken: String?
    let items: [Item]
}

private struct YTThumbs: Decodable {
    struct Thumb: Decodable {
        let url: String
    }
    let `default`: Thumb?
    let medium: Thumb?
    let high: Thumb?
    let maxres: Thumb?
}

private struct SpotifyCollectionResponse: Decodable {
    let name: String?
    let images: [SpotifyAPIImage]?
}

private struct SpotifyPlaylistItemsResponse: Decodable {
    let items: [SpotifyPlaylistItem]
    let next: String?
}

private struct SpotifyPlaylistItem: Decodable {
    let item: SpotifyAPITrack?
    let track: SpotifyAPITrack?
    let isLocal: Bool?

    enum CodingKeys: String, CodingKey {
        case item
        case track
        case isLocal = "is_local"
    }
}

private struct SpotifyAlbumTracksResponse: Decodable {
    let items: [SpotifyAPITrack]
    let next: String?
}

private struct SpotifyAPITrack: Decodable {
    let id: String?
    let name: String?
    let type: String?
    let durationMS: Int?
    let isLocal: Bool?
    let artists: [SpotifyAPIArtist]?
    let album: SpotifyAPIAlbum?

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case type
        case durationMS = "duration_ms"
        case isLocal = "is_local"
        case artists
        case album
    }
}

private struct SpotifyAPIArtist: Decodable {
    let name: String?
}

private struct SpotifyAPIAlbum: Decodable {
    let name: String?
    let images: [SpotifyAPIImage]?
}

private struct SpotifyAPIImage: Decodable {
    let url: String?
}
