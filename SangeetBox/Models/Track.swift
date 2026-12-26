import Foundation
import SwiftData

@Model
final class Track {
    @Attribute(.unique) var id: UUID
    var title: String
    var artist: String
    var albumArtist: String?
    var album: String
    var trackNumber: Int?
    var fileName: String
    var duration: Double
    var playCount: Int
    var rating: Int // 0 to 5
    var isFavorite: Bool = false
    var dateAdded: Date
    var lastPlayed: Date?
    var remoteURLString: String? // Ready for Phase 2 online streaming
    @Attribute(.externalStorage) var artworkData: Data?
    var genre: String?
    var year: Int?
    var lyrics: String?
    var sourceRaw: String?
    var contentSHA256: String?

    init(
        id: UUID = UUID(),
        title: String,
        artist: String = "Unknown Artist",
        albumArtist: String? = nil,
        album: String = "Unknown Album",
        trackNumber: Int? = nil,
        fileName: String,
        duration: Double = 0,
        playCount: Int = 0,
        rating: Int = 0,
        isFavorite: Bool = false,
        dateAdded: Date = .now,
        remoteURLString: String? = nil,
        artworkData: Data? = nil,
        genre: String? = nil,
        year: Int? = nil,
        lyrics: String? = nil,
        sourceRaw: String? = nil,
        contentSHA256: String? = nil
    ) {
        self.id = id
        self.title = title
        self.artist = artist
        self.albumArtist = albumArtist
        self.album = album
        self.trackNumber = trackNumber
        self.fileName = fileName
        self.duration = duration
        self.playCount = playCount
        self.rating = rating
        self.isFavorite = isFavorite
        self.dateAdded = dateAdded
        self.remoteURLString = remoteURLString
        self.artworkData = artworkData
        self.genre = genre
        self.year = year
        self.lyrics = lyrics
        self.sourceRaw = sourceRaw
        self.contentSHA256 = contentSHA256
    }

    var source: TrackSource {
        if let sourceRaw, let parsed = TrackSource(rawValue: sourceRaw) {
            return parsed
        }
        if fileName.hasPrefix("remote:youtube:") {
            return .youtube
        }
        if fileName.hasPrefix("remote:spotify:") {
            return .spotify
        }
        if let remote = remoteURLString?.lowercased() {
            if remote.contains("youtube.com") || remote.contains("youtu.be") {
                return .youtube
            }
            if remote.contains("spotify.com") || remote.hasPrefix("spotify:") {
                return .spotify
            }
        }
        return .local
    }

    var localURL: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let pathComponents = fileName.split(separator: "/", omittingEmptySubsequences: true)

        guard !pathComponents.isEmpty, !pathComponents.contains(".."), !pathComponents.contains(".") else {
            let fallback = URL(fileURLWithPath: fileName).lastPathComponent
            guard !fallback.isEmpty, fallback != ".", fallback != ".." else {
                return docs.appendingPathComponent("invalid-local-audio-path")
            }
            return docs.appendingPathComponent(fallback)
        }

        return pathComponents.reduce(docs) { directory, component in
            directory.appendingPathComponent(String(component))
        }
    }

    var isDownloaded: Bool {
        guard !fileName.isEmpty, !fileName.hasPrefix("remote:") else { return false }
        return FileManager.default.fileExists(atPath: localURL.path)
    }

    var isRemoteOnly: Bool {
        !isDownloaded && remoteURLString != nil
    }

    var remoteURL: URL? {
        guard let remoteURLString else { return nil }
        return URL(string: remoteURLString)
    }

    var shareText: String {
        var lines = ["\(title) — \(artist)"]
        if let shareableSourceURL {
            lines.append(shareableSourceURL.absoluteString)
        }
        return lines.joined(separator: "\n")
    }

    var shareableSourceURL: URL? {
        guard let url = remoteURL,
              url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased() else {
            return nil
        }

        switch source {
        case .spotify where host == "open.spotify.com":
            return url
        case .youtube where [
            "youtube.com",
            "www.youtube.com",
            "music.youtube.com",
            "youtu.be",
            "www.youtu.be"
        ].contains(host):
            return url
        default:
            return nil
        }
    }

    var youtubeVideoID: String? {
        guard source == .youtube else { return nil }
        if fileName.hasPrefix("remote:youtube:") {
            return String(fileName.dropFirst("remote:youtube:".count))
        }
        if let remoteURLString, let parsed = try? MusicSourceService.parseYouTubeVideoID(from: remoteURLString) {
            return parsed.videoID
        }
        return nil
    }

    var spotifyEntity: SpotifyEntity? {
        guard source == .spotify, let remoteURLString else { return nil }
        return try? MusicSourceService.parseSpotifyEntity(from: remoteURLString)
    }
}
