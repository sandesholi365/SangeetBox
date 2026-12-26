import SwiftUI
import SwiftData

@main
struct SangeetBoxApp: App {
    @StateObject private var audioManager = AudioEngineManager()
    @StateObject private var offlineCache = OfflineCacheService()
    @StateObject private var themeManager = AppThemeManager()
    @StateObject private var cloudSync = CloudSyncService()
    @StateObject private var spotifyWebAPI = SpotifyWebAPIService.shared

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(audioManager)
                .environmentObject(offlineCache)
                .environmentObject(themeManager)
                .environmentObject(cloudSync)
                .environmentObject(spotifyWebAPI)
        }
        .modelContainer(for: [Track.self, UserPlaylist.self, CustomSmartPlaylist.self])
    }
}
