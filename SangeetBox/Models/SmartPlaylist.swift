import Foundation
import SwiftData
import SwiftUI

enum SmartPlaylist: String, CaseIterable, Identifiable {
    case topRated
    case mostPlayed
    case recentlyPlayed
    case unplayed
    case recentlyAdded
    case favorites

    var id: String { rawValue }

    var title: String {
        switch self {
        case .topRated: "4+ Stars"
        case .mostPlayed: "Most Played"
        case .recentlyPlayed: "Recently Played"
        case .unplayed: "Unplayed"
        case .recentlyAdded: "Recently Added"
        case .favorites: "Favorites"
        }
    }

    var subtitle: String {
        switch self {
        case .topRated: "Your highest-rated tracks"
        case .mostPlayed: "On heavy rotation"
        case .recentlyPlayed: "Played lately"
        case .unplayed: "Fresh listens waiting"
        case .recentlyAdded: "Latest additions"
        case .favorites: "Songs you hearted"
        }
    }

    var systemImage: String {
        switch self {
        case .topRated: "star.fill"
        case .mostPlayed: "flame.fill"
        case .recentlyPlayed: "clock.arrow.circlepath"
        case .unplayed: "sparkles"
        case .recentlyAdded: "clock.fill"
        case .favorites: "heart.fill"
        }
    }

    var tint: Color {
        switch self {
        case .topRated: .yellow
        case .mostPlayed: .orange
        case .recentlyPlayed: .indigo
        case .unplayed: .cyan
        case .recentlyAdded: .green
        case .favorites: .pink
        }
    }

    func tracks(from library: [Track]) -> [Track] {
        switch self {
        case .topRated:
            return library
                .filter { $0.rating >= 4 }
                .sorted { lhs, rhs in
                    if lhs.rating != rhs.rating { return lhs.rating > rhs.rating }
                    if lhs.playCount != rhs.playCount { return lhs.playCount > rhs.playCount }
                    return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
                }
        case .mostPlayed:
            return library
                .filter { $0.playCount > 0 }
                .sorted { lhs, rhs in
                    if lhs.playCount != rhs.playCount { return lhs.playCount > rhs.playCount }
                    return (lhs.lastPlayed ?? .distantPast) > (rhs.lastPlayed ?? .distantPast)
                }
        case .recentlyPlayed:
            return library
                .filter { $0.lastPlayed != nil }
                .sorted { ($0.lastPlayed ?? .distantPast) > ($1.lastPlayed ?? .distantPast) }
        case .unplayed:
            return library
                .filter { $0.playCount == 0 }
                .sorted { $0.dateAdded > $1.dateAdded }
        case .recentlyAdded:
            return Array(library.sorted { $0.dateAdded > $1.dateAdded }.prefix(30))
        case .favorites:
            return library
                .filter(\.isFavorite)
                .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        }
    }
}

enum SmartPlaylistRuleField: String, CaseIterable, Codable, Identifiable, Sendable {
    case rating
    case playCount
    case genre
    case year
    case source
    case dateAdded

    var id: String { rawValue }

    var title: String {
        switch self {
        case .rating: "Rating"
        case .playCount: "Play Count"
        case .genre: "Genre"
        case .year: "Year"
        case .source: "Source"
        case .dateAdded: "Date Added"
        }
    }

    var operations: [SmartPlaylistRuleOperation] {
        switch self {
        case .rating, .playCount, .year:
            [.equals, .atLeast, .atMost]
        case .genre:
            [.equals, .contains]
        case .source:
            [.equals]
        case .dateAdded:
            [.withinLastDays, .before, .after]
        }
    }

    var defaultValue: String {
        switch self {
        case .rating: "4"
        case .playCount, .year: "1"
        case .genre: ""
        case .source: TrackSource.local.rawValue
        case .dateAdded: "30"
        }
    }
}

enum SmartPlaylistRuleOperation: String, CaseIterable, Codable, Identifiable, Sendable {
    case equals
    case atLeast
    case atMost
    case contains
    case withinLastDays
    case before
    case after

    var id: String { rawValue }

    var title: String {
        switch self {
        case .equals: "is"
        case .atLeast: "is at least"
        case .atMost: "is at most"
        case .contains: "contains"
        case .withinLastDays: "within the last days"
        case .before: "before"
        case .after: "after"
        }
    }
}

enum SmartPlaylistMatchMode: String, CaseIterable, Identifiable, Sendable {
    case all
    case any

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: "Match ALL rules"
        case .any: "Match ANY rule"
        }
    }
}

struct SmartPlaylistRule: Codable, Identifiable, Equatable, Sendable {
    var id: UUID
    var field: SmartPlaylistRuleField
    var operation: SmartPlaylistRuleOperation
    var value: String
    var dateValue: Date

    init(
        id: UUID = UUID(),
        field: SmartPlaylistRuleField,
        operation: SmartPlaylistRuleOperation? = nil,
        value: String? = nil,
        dateValue: Date = .now
    ) {
        self.id = id
        self.field = field
        self.operation = operation ?? field.operations[0]
        self.value = value ?? field.defaultValue
        self.dateValue = dateValue
    }

    var isValid: Bool {
        switch field {
        case .rating:
            guard let rating = Int(value) else { return false }
            return (0...5).contains(rating)
        case .playCount:
            return Int(value).map { $0 >= 0 } ?? false
        case .year:
            return Int(value).map { (1...9999).contains($0) } ?? false
        case .genre:
            return !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .source:
            return TrackSource(rawValue: value) != nil
        case .dateAdded:
            return operation != .withinLastDays || (Int(value).map { $0 > 0 } ?? false)
        }
    }

    func matches(_ track: Track, now: Date = .now) -> Bool {
        switch field {
        case .rating:
            guard let target = Int(value) else { return false }
            return matchesNumber(track.rating, target: target)
        case .playCount:
            guard let target = Int(value) else { return false }
            return matchesNumber(track.playCount, target: target)
        case .year:
            guard let year = track.year, let target = Int(value) else { return false }
            return matchesNumber(year, target: target)
        case .genre:
            guard let genre = track.genre, !value.isEmpty else { return false }
            if operation == .contains {
                return genre.localizedCaseInsensitiveContains(value)
            }
            return genre.localizedCaseInsensitiveCompare(value) == .orderedSame
        case .source:
            guard let source = TrackSource(rawValue: value) else { return false }
            return track.source == source
        case .dateAdded:
            switch operation {
            case .withinLastDays:
                guard let days = Int(value),
                      let startDate = Calendar.current.date(byAdding: .day, value: -days, to: now) else {
                    return false
                }
                return track.dateAdded >= startDate
            case .before:
                return track.dateAdded < dateValue
            case .after:
                return track.dateAdded >= dateValue
            default:
                return false
            }
        }
    }

    private func matchesNumber(_ candidate: Int, target: Int) -> Bool {
        switch operation {
        case .equals: candidate == target
        case .atLeast: candidate >= target
        case .atMost: candidate <= target
        default: false
        }
    }
}

@Model
final class CustomSmartPlaylist {
    @Attribute(.unique) var id: UUID
    var name: String
    var matchAll: Bool
    var rulesData: Data
    var dateCreated: Date

    init(
        id: UUID = UUID(),
        name: String,
        matchAll: Bool = true,
        rulesData: Data = Data(),
        dateCreated: Date = .now
    ) {
        self.id = id
        self.name = name
        self.matchAll = matchAll
        self.rulesData = rulesData
        self.dateCreated = dateCreated
    }

    var rules: [SmartPlaylistRule] {
        (try? JSONDecoder().decode([SmartPlaylistRule].self, from: rulesData)) ?? []
    }

    func setRules(_ rules: [SmartPlaylistRule]) throws {
        rulesData = try JSONEncoder().encode(rules)
    }

    func tracks(from library: [Track]) -> [Track] {
        let playlistRules = rules
        guard !playlistRules.isEmpty else { return [] }

        return library
            .filter { track in
                matchAll
                    ? playlistRules.allSatisfy { $0.matches(track) }
                    : playlistRules.contains { $0.matches(track) }
            }
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }
}
