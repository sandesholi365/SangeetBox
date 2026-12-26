import Foundation
import SwiftData

@Model
final class UserPlaylist {
    @Attribute(.unique) var id: UUID
    var name: String
    var dateCreated: Date
    var dateModified: Date
    var trackIDs: [UUID]

    init(
        id: UUID = UUID(),
        name: String,
        dateCreated: Date = .now,
        dateModified: Date = .now,
        trackIDs: [UUID] = []
    ) {
        self.id = id
        self.name = name
        self.dateCreated = dateCreated
        self.dateModified = dateModified
        self.trackIDs = trackIDs
    }

    func resolvedTracks(from library: [Track]) -> [Track] {
        let lookup = Dictionary(uniqueKeysWithValues: library.map { ($0.id, $0) })
        return trackIDs.compactMap { lookup[$0] }
    }

    func contains(trackID: UUID) -> Bool {
        trackIDs.contains(trackID)
    }

    func addTrack(_ trackID: UUID) {
        guard !trackIDs.contains(trackID) else { return }
        trackIDs.append(trackID)
        dateModified = .now
    }

    func removeTrack(_ trackID: UUID) {
        trackIDs.removeAll { $0 == trackID }
        dateModified = .now
    }

    func shareText(with tracks: [Track]) -> String {
        var lines = [
            name,
            "\(tracks.count) song\(tracks.count == 1 ? "" : "s")",
            ""
        ]

        for (index, track) in tracks.enumerated() {
            lines.append("\(index + 1). \(track.title) — \(track.artist)")
            if let url = track.shareableSourceURL {
                lines.append("   \(url.absoluteString)")
            }
        }

        return lines.joined(separator: "\n")
    }
}
