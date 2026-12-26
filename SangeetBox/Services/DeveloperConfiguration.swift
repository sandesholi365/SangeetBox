import Foundation
import os

enum DeveloperConfiguration {
    private static let logger = Logger(
        subsystem: "com.sandesholi.sangeetbox",
        category: "DeveloperConfiguration"
    )

    private static let secrets: [String: String] = {
        guard let url = Bundle.main.url(forResource: "Secrets", withExtension: "plist")
            ?? Bundle.main.url(forResource: "Secrets", withExtension: "plist", subdirectory: "Config") else {
            return [:]
        }

        do {
            let data = try Data(contentsOf: url)
            let propertyList = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
            guard let values = propertyList as? [String: Any] else {
                logger.error("Bundled Secrets.plist does not contain a dictionary.")
                return [:]
            }

            return values.compactMapValues { value in
                guard let string = value as? String else { return nil }
                let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmed.isEmpty ? nil : trimmed
            }
        } catch {
            logger.error("Could not read bundled Secrets.plist: \(error.localizedDescription, privacy: .public)")
            return [:]
        }
    }()

    static var youtubeAPIKey: String? {
        value(for: "YOUTUBE_API_KEY")
    }

    static var spotifyClientID: String? {
        value(for: "SPOTIFY_CLIENT_ID")
    }

    private static func value(for key: String) -> String? {
        if let configured = secrets[key] {
            return configured
        }

        guard let infoValue = Bundle.main.object(forInfoDictionaryKey: key) as? String else {
            return nil
        }
        let trimmed = infoValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
