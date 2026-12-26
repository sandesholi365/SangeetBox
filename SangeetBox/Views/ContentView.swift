import SwiftUI
import SwiftData
import UIKit

struct ContentView: View {
    private enum MainTab: Hashable {
        case home
        case library
        case playlists
        case search
        case settings
    }

    @Environment(\.modelContext) private var context
    @EnvironmentObject private var audio: AudioEngineManager
    @EnvironmentObject private var offlineCache: OfflineCacheService
    @EnvironmentObject private var theme: AppThemeManager
    @Query private var allTracks: [Track]
    @StateObject private var youtubePlayer = YouTubePlayerController()
    @State private var showPlayer = false
    @State private var showQueue = false
    @State private var selectedTab: MainTab = .home

    var body: some View {
        ZStack(alignment: .bottom) {
            theme.baseBackground
                .ignoresSafeArea(.keyboard, edges: .bottom)
                .ignoresSafeArea()

            TabView(selection: $selectedTab) {
                HomeView(
                    onSearchRequested: { selectedTab = .search },
                    onLibraryRequested: { selectedTab = .library },
                    onSettingsRequested: { selectedTab = .settings }
                )
                    .tabItem { Label("Home", systemImage: "house.fill") }
                    .tag(MainTab.home)

                LibraryView(onSearchRequested: { selectedTab = .search })
                    .tabItem { Label("Library", systemImage: "square.stack") }
                    .tag(MainTab.library)

                PlaylistsView()
                    .tabItem { Label("Playlists", systemImage: "music.note.list") }
                    .tag(MainTab.playlists)

                SearchView()
                    .tabItem { Label("Search", systemImage: "magnifyingglass") }
                    .tag(MainTab.search)

                SettingsView(showsDoneButton: false)
                    .tabItem { Label("Settings", systemImage: "gearshape.fill") }
                    .tag(MainTab.settings)
            }

            if let track = audio.currentTrack {
                miniPlayer(track: track)
                    .padding(.bottom, 54)
                    .padding(.horizontal, 12)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: audio.currentTrack?.id)
        .tint(theme.accentColor)
        .preferredColorScheme(theme.preferredColorScheme)
        .sheet(isPresented: $showPlayer) {
            PlayerView()
        }
        .sheet(item: $audio.activeStreamTrack) { streamTrack in
            StreamPlayerView(track: streamTrack, youtubePlayer: youtubePlayer)
        }
        .task {
            audio.attachOfflineCache(offlineCache)
            await LibraryImporter.scanDocumentsFolder(context: context)
            offlineCache.cacheEligibleTracks(allTracks)
            audio.restoreQueue(from: allTracks)
        }
        .onChange(of: offlineCache.isOnline) { _, isOnline in
            if isOnline {
                offlineCache.cacheEligibleTracks(allTracks)
            }
        }
        .onChange(of: allTracks.count) { _, _ in
            offlineCache.cacheEligibleTracks(allTracks)
        }
        .onChange(of: youtubePlayer.isPlaying) { _, _ in
            synchronizeStreamPlaybackState()
        }
        .onChange(of: youtubePlayer.currentTime) { _, _ in
            synchronizeStreamPlaybackState()
        }
        .onChange(of: youtubePlayer.duration) { _, _ in
            synchronizeStreamPlaybackState()
        }
        .onChange(of: youtubePlayer.endedPlaybackCount) { _, _ in
            audio.nextTrack(isAutoAdvance: true)
        }
        .keyboardDoneToolbar()
    }

    private func synchronizeStreamPlaybackState() {
        guard let track = audio.currentTrack, track.source == .youtube else { return }
        audio.updateStreamPlaybackState(
            for: track,
            isPlaying: youtubePlayer.isPlaying,
            currentTime: youtubePlayer.currentTime,
            duration: youtubePlayer.duration
        )
    }

    private func miniPlayer(track: Track) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button {
                    openPlayer(for: track)
                } label: {
                    HStack(spacing: 12) {
                        ArtworkView(track: track, size: 42, cornerRadius: 8)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(track.title)
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(1)
                            HStack(spacing: 4) {
                                if track.source != .local {
                                    Image(systemName: track.source.systemImage)
                                        .font(.caption2)
                                        .foregroundStyle(track.source.tint)
                                }
                                Text(track.artist)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Open player for \(track.title)")

                Button {
                    audio.togglePlayPause()
                } label: {
                    Image(systemName: audio.isPlaying ? "pause.fill" : "play.fill")
                        .font(.title3)
                        .foregroundStyle(.primary)
                        .frame(width: 34, height: 34)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(audio.isPlaying ? "Pause" : "Play")

                Button {
                    audio.nextTrack()
                } label: {
                    Image(systemName: "forward.fill")
                        .font(.body)
                        .frame(width: 30, height: 34)
                }
                .buttonStyle(.plain)

                Button {
                    showQueue = true
                } label: {
                    Image(systemName: "list.bullet")
                        .font(.body)
                        .frame(width: 30, height: 34)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Show queue")

                Button {
                    audio.stopPlayback()
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.bold))
                        .frame(width: 30, height: 34)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Stop playback and close player")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)

            GeometryReader { geo in
                let progress = audio.duration > 0 ? min(max(audio.currentTime / audio.duration, 0), 1) : 0
                ZStack(alignment: .leading) {
                    Rectangle().fill(.white.opacity(0.12))
                    Rectangle()
                        .fill(theme.accentColor)
                        .frame(width: geo.size.width * progress)
                }
            }

            .frame(height: 2)
        }
        .background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(.white.opacity(0.1), lineWidth: 0.5)
        )
        .shadow(color: .black.opacity(0.35), radius: 10, y: 4)
        .sheet(isPresented: $showQueue) {
            QueueView()
        }
    }

    private func openPlayer(for track: Track) {
        if offlineCache.bestLocalPlayableURL(for: track) == nil && track.isRemoteOnly {
            audio.activeStreamTrack = track
        } else {
            showPlayer = true
        }
    }
}

extension View {
    func keyboardDoneToolbar() -> some View {
        toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") {
                    UIApplication.shared.sendAction(
                        #selector(UIResponder.resignFirstResponder),
                        to: nil,
                        from: nil,
                        for: nil
                    )
                }
                .fontWeight(.semibold)
            }
        }
    }
}
