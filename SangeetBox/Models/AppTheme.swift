import SwiftUI
import UIKit

enum AppAppearance: String, CaseIterable, Identifiable, Sendable {
    case daylight
    case night

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .daylight: "Daylight"
        case .night: "Night"
        }
    }

    var baseBackground: Color {
        switch self {
        case .daylight: Color(red: 0.96, green: 0.97, blue: 0.99)
        case .night: Color(red: 0.035, green: 0.04, blue: 0.065)
        }
    }

    var surfaceBackground: Color {
        switch self {
        case .daylight: .white
        case .night: Color(red: 0.105, green: 0.11, blue: 0.15)
        }
    }

    var accentColor: Color {
        switch self {
        case .daylight: Color(red: 0.30, green: 0.28, blue: 0.78)
        case .night: Color(red: 0.62, green: 0.54, blue: 1.0)
        }
    }

    var onAccentColor: Color { .white }
    var isLightAppearance: Bool { self == .daylight }
    var preferredColorScheme: ColorScheme { isLightAppearance ? .light : .dark }
}

@MainActor
final class AppThemeManager: ObservableObject {
    private static let customAccentHexDefaultsKey = "sangeetbox.theme.customAccentHex"

    @Published var appearance: AppAppearance {
        didSet {
            UserDefaults.standard.set(appearance.rawValue, forKey: appearanceDefaultsKey)
        }
    }
    @Published private var storedCustomAccentHex: String? {
        didSet {
            if let storedCustomAccentHex {
                UserDefaults.standard.set(storedCustomAccentHex, forKey: Self.customAccentHexDefaultsKey)
            } else {
                UserDefaults.standard.removeObject(forKey: Self.customAccentHexDefaultsKey)
            }
        }
    }

    private let appearanceDefaultsKey = "sangeetbox.theme.appearance"
    private let legacyBackgroundDefaultsKey = "sangeetbox.theme.background"

    var accentColor: Color {
        guard let storedCustomAccentHex,
              let components = Self.rgbComponents(fromHex: storedCustomAccentHex) else {
            return appearance.accentColor
        }
        return Color(.sRGB, red: components.red, green: components.green, blue: components.blue, opacity: 1)
    }
    var customAccentColorHex: String? { storedCustomAccentHex }
    var hasCustomAccentColor: Bool { storedCustomAccentHex != nil }
    var baseBackground: Color { appearance.baseBackground }
    var surfaceBackground: Color { appearance.surfaceBackground }
    var onAccentColor: Color { appearance.onAccentColor }
    var isLightAppearance: Bool { appearance.isLightAppearance }
    var preferredColorScheme: ColorScheme { appearance.preferredColorScheme }

    func setAccentColor(_ color: Color) {
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        guard UIColor(color).getRed(&red, green: &green, blue: &blue, alpha: nil) else { return }

        storedCustomAccentHex = String(
            format: "#%02X%02X%02X",
            Int((red * 255).rounded()),
            Int((green * 255).rounded()),
            Int((blue * 255).rounded())
        )
    }

    func setAccentColor(hex: String) {
        guard let normalizedHex = Self.normalizedAccentHex(hex) else { return }
        storedCustomAccentHex = normalizedHex
    }

    func resetAccentColor() {
        storedCustomAccentHex = nil
    }

    static func isValidAccentColorHex(_ hex: String) -> Bool {
        normalizedAccentHex(hex) != nil
    }

    init() {
        let defaults = UserDefaults.standard
        let savedAppearance = defaults.string(forKey: appearanceDefaultsKey)
        let legacyBackground = defaults.string(forKey: legacyBackgroundDefaultsKey)
        storedCustomAccentHex = defaults.string(forKey: Self.customAccentHexDefaultsKey)
            .flatMap(Self.normalizedAccentHex)

        if let savedAppearance, let parsed = AppAppearance(rawValue: savedAppearance) {
            self.appearance = parsed
        } else {
            self.appearance = legacyBackground == "daylight" ? .daylight : .night
        }
    }

    private static func normalizedAccentHex(_ hex: String) -> String? {
        let digits = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        guard digits.count == 6, UInt32(digits, radix: 16) != nil else { return nil }
        return "#\(digits.uppercased())"
    }

    private static func rgbComponents(fromHex hex: String) -> (red: Double, green: Double, blue: Double)? {
        guard let value = UInt32(hex.dropFirst(), radix: 16) else { return nil }
        return (
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255
        )
    }
}
