import Foundation

enum LibrarySortOption: String, CaseIterable, Identifiable, Sendable {
    case title
    case dateAdded
    case artist
    case album
    case rating
    case playCount
    case duration
    case lastPlayed

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .title: "Name"
        case .dateAdded: "Date Added"
        case .artist: "Artist"
        case .album: "Album"
        case .rating: "Rating"
        case .playCount: "Play Count"
        case .duration: "Duration"
        case .lastPlayed: "Last Played"
        }
    }

    var systemImage: String {
        switch self {
        case .title: "textformat"
        case .dateAdded: "calendar.badge.plus"
        case .artist: "person"
        case .album: "square.stack"
        case .rating: "star"
        case .playCount: "flame"
        case .duration: "timer"
        case .lastPlayed: "clock"
        }
    }

    var defaultAscending: Bool {
        switch self {
        case .title, .artist, .album:
            true
        case .dateAdded, .rating, .playCount, .duration, .lastPlayed:
            false
        }
    }
}

enum LibrarySourceFilter: String, CaseIterable, Identifiable, Sendable {
    case all
    case local
    case youtube
    case spotify

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .all: "All Sources"
        case .local: "Device (Offline)"
        case .youtube: "YouTube Music"
        case .spotify: "Spotify"
        }
    }

    var shortLabel: String {
        switch self {
        case .all: "All"
        case .local: "Offline"
        case .youtube: "YT Music"
        case .spotify: "Spotify"
        }
    }

    var systemImage: String {
        switch self {
        case .all: "music.note.list"
        case .local: TrackSource.local.systemImage
        case .youtube: TrackSource.youtube.systemImage
        case .spotify: TrackSource.spotify.systemImage
        }
    }

    func matches(_ track: Track) -> Bool {
        switch self {
        case .all: true
        case .local: track.source == .local
        case .youtube: track.source == .youtube
        case .spotify: track.source == .spotify
        }
    }
}

enum LibraryViewMode: String, CaseIterable, Identifiable, Sendable {
    case list
    case grid
    case card

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .list: "List"
        case .grid: "Grid"
        case .card: "Cards"
        }
    }

    var systemImage: String {
        switch self {
        case .list: "list.bullet"
        case .grid: "square.grid.2x2"
        case .card: "rectangle.stack"
        }
    }
}

enum LibraryFilterEngine {
    static func apply(
        to tracks: [Track],
        searchText: String,
        sourceFilter: LibrarySourceFilter,
        sortOption: LibrarySortOption,
        ascending: Bool,
        topRatedOnly: Bool,
        unplayedOnly: Bool
    ) -> [Track] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)

        let filtered = tracks.filter { track in
            if !sourceFilter.matches(track) { return false }
            if topRatedOnly && track.rating < 4 { return false }
            if unplayedOnly && track.playCount > 0 { return false }
            if !query.isEmpty {
                let matchesTitle = track.title.localizedCaseInsensitiveContains(query)
                let matchesArtist = track.artist.localizedCaseInsensitiveContains(query)
                let matchesAlbumArtist = track.albumArtist?.localizedCaseInsensitiveContains(query) ?? false
                let matchesAlbum = track.album.localizedCaseInsensitiveContains(query)
                let matchesGenre = track.genre?.localizedCaseInsensitiveContains(query) ?? false
                if !(matchesTitle || matchesArtist || matchesAlbumArtist || matchesAlbum || matchesGenre) {
                    return false
                }
            }
            return true
        }

        return filtered.sorted { lhs, rhs in
            let comparison: ComparisonResult
            switch sortOption {
            case .title:
                comparison = lhs.title.localizedCaseInsensitiveCompare(rhs.title)
            case .artist:
                comparison = lhs.artist.localizedCaseInsensitiveCompare(rhs.artist)
            case .album:
                comparison = lhs.album.localizedCaseInsensitiveCompare(rhs.album)
            case .dateAdded:
                comparison = compare(lhs.dateAdded, rhs.dateAdded)
            case .rating:
                comparison = compare(lhs.rating, rhs.rating)
            case .playCount:
                comparison = compare(lhs.playCount, rhs.playCount)
            case .duration:
                comparison = compare(lhs.duration, rhs.duration)
            case .lastPlayed:
                comparison = compare(lhs.lastPlayed ?? .distantPast, rhs.lastPlayed ?? .distantPast)
            }

            if comparison == .orderedSame {
                return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
            }
            return ascending ? (comparison == .orderedAscending) : (comparison == .orderedDescending)
        }
    }

    private static func compare<T: Comparable>(_ lhs: T, _ rhs: T) -> ComparisonResult {
        if lhs < rhs { return .orderedAscending }
        if lhs > rhs { return .orderedDescending }
        return .orderedSame
    }
}
