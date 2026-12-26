import Foundation

struct SavedEQPreset: Codable, Identifiable, Equatable, Sendable {
    var id: UUID
    var name: String
    var gains: [Float] // 10 bands (dB)
    var preamp: Float  // dB

    init(id: UUID = UUID(), name: String, gains: [Float], preamp: Float = 0) {
        self.id = id
        self.name = name
        self.gains = gains
        self.preamp = preamp
    }
}

enum EQBandMode: String, CaseIterable, Identifiable, Sendable {
    case fiveBand
    case tenBand

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .fiveBand: "5-Band"
        case .tenBand: "10-Band"
        }
    }

    /// Indices into the 10-band ISO frequency array.
    var visibleIndices: [Int] {
        switch self {
        case .fiveBand: [1, 3, 5, 7, 9] // 62Hz, 250Hz, 1kHz, 4kHz, 16kHz
        case .tenBand: Array(0..<10)
        }
    }
}

enum EQPreset: String, CaseIterable, Identifiable, Sendable {
    case flat
    case bassBoost
    case vocal
    case rock
    case electronic
    case acoustic
    case classical
    case treble
    case lateNight
    case custom

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .flat: "Flat"
        case .bassBoost: "Bass Boost"
        case .vocal: "Vocal"
        case .rock: "Rock"
        case .electronic: "Electronic"
        case .acoustic: "Acoustic"
        case .classical: "Classical"
        case .treble: "Treble"
        case .lateNight: "Late Night"
        case .custom: "Custom"
        }
    }

    /// 10-band gains (dB) for: 31Hz, 62Hz, 125Hz, 250Hz, 500Hz, 1kHz, 2kHz, 4kHz, 8kHz, 16kHz.
    var gains: [Float]? {
        switch self {
        case .flat:       [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
        case .bassBoost:  [6, 5.5, 4.5, 3, 1, 0, 0, 0, 0.5, 1]
        case .vocal:      [-2, -2, -1, 0, 2.5, 4, 3.5, 2, 0.5, 0]
        case .rock:       [5, 4.5, 3, 1, -1, -1, 1, 3, 4.5, 5]
        case .electronic: [5.5, 5, 2, 0, -2, 0, 1.5, 3.5, 4.5, 5]
        case .acoustic:   [3, 2.5, 1.5, 0.5, 1.5, 2, 2.5, 3, 2.5, 1.5]
        case .classical:  [4, 3, 2, 0, -1, -1, 0, 2, 3, 4]
        case .treble:     [0, 0, 0, 0, 0.5, 1, 2.5, 4, 5.5, 6]
        case .lateNight:  [3, 2.5, 1.5, 1, 0.5, 0, 1, 1.5, 1, 0]
        case .custom:     nil
        }
    }
}

enum RepeatMode: String, CaseIterable, Identifiable, Sendable {
    case off
    case all
    case one

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .off: "Repeat Off"
        case .all: "Repeat All"
        case .one: "Repeat One"
        }
    }

    var systemImage: String {
        switch self {
        case .off, .all: "repeat"
        case .one: "repeat.1"
        }
    }

    var next: RepeatMode {
        switch self {
        case .off: .all
        case .all: .one
        case .one: .off
        }
    }
}

enum SleepTimerOption: Equatable, Identifiable, Sendable {
    case off
    case minutes(Int)
    case endOfTrack

    var id: String {
        switch self {
        case .off: "off"
        case .minutes(let m): "min-\(m)"
        case .endOfTrack: "endOfTrack"
        }
    }

    var displayName: String {
        switch self {
        case .off: "Off"
        case .minutes(let m): "\(m) minutes"
        case .endOfTrack: "End of Track"
        }
    }

    static let presets: [SleepTimerOption] = [
        .minutes(15),
        .minutes(30),
        .minutes(45),
        .minutes(60),
        .endOfTrack
    ]
}
