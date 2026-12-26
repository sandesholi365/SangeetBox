import SwiftUI

enum TrackSource: String, Codable, CaseIterable, Identifiable, Sendable {
    case local
    case youtube
    case spotify

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .local: "Device File"
        case .youtube: "YouTube Music"
        case .spotify: "Spotify"
        }
    }

    var badgeLabel: String {
        switch self {
        case .local: "Offline"
        case .youtube: "YT Music"
        case .spotify: "Spotify"
        }
    }

    var systemImage: String {
        switch self {
        case .local: "internaldrive.fill"
        case .youtube: "play.rectangle.fill"
        case .spotify: "waveform.circle.fill"
        }
    }

    var tint: Color {
        switch self {
        case .local: .accentColor
        case .youtube: Color(red: 1.0, green: 0.23, blue: 0.30)
        case .spotify: Color(red: 0.11, green: 0.73, blue: 0.33)
        }
    }

    var shortDescription: String {
        switch self {
        case .local: "Import MP3, M4A, FLAC, or WAV for offline playback"
        case .youtube: "Add music-only tracks via YouTube Music link or search"
        case .spotify: "Import track, album, or playlist links from Spotify"
        }
    }
}
