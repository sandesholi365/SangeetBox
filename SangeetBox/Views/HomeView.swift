import SwiftUI
import SwiftData
import UniformTypeIdentifiers

private enum HomeQuickAccessItem: Identifiable {
    case playlist(UserPlaylist)
    case customSmartPlaylist(CustomSmartPlaylist)

    var id: String {
        switch self {
        case .playlist(let playlist): "playlist-\(playlist.id)"
        case .customSmartPlaylist(let playlist): "custom-\(playlist.id)"
        }
    }
}

struct HomeView: View {
    var onSearchRequested: () -> Void = { }
    var onLibraryRequested: () -> Void = { }
    var onSettingsRequested: () -> Void = { }

    @Environment(\.modelContext) private var context
    @EnvironmentObject private var audio: AudioEngineManager
    @EnvironmentObject private var theme: AppThemeManager
    @Query(sort: \Track.dateAdded, order: .reverse) private var allTracks: [Track]
    @Query(sort: \UserPlaylist.dateModified, order: .reverse) private var userPlaylists: [UserPlaylist]
    @Query(sort: \CustomSmartPlaylist.dateCreated, order: .reverse) private var customSmartPlaylists: [CustomSmartPlaylist]

    @State private var editingTrack: Track?
    @State private var playlistTrack: Track?
    @State private var showCreatePlaylist = false
    @State private var showCreateSmartPlaylist = false
    @State private var showFileImporter = false
    @State private var importSummary: LocalAudioImportSummary?
    @State private var trendingResults: [YouTubeSearchResult] = []
    @State private var isLoadingTrending = false
    @State private var processingTrendingTrackIDs: Set<String> = []
    @State private var trendingError: String?
    @State private var trendingStatusMessage: String?

    private let featuredMixes: [SmartPlaylist] = [.topRated, .mostPlayed, .recentlyAdded, .unplayed]

    private var recentlyPlayed: [Track] {
        Array(SmartPlaylist.recentlyPlayed.tracks(from: allTracks).prefix(6))
    }

    private var mostPlayedTracks: [Track] {
        let recentTrackIDs = Set(recentlyPlayed.map(\.id))
        return Array(
            SmartPlaylist.mostPlayed.tracks(from: allTracks)
                .filter { !recentTrackIDs.contains($0.id) }
                .prefix(8)
        )
    }

    private var recommendationSeed: Track? {
        recentlyPlayed.first
            ?? mostPlayedTracks.first
            ?? allTracks.first(where: \.isFavorite)
            ?? allTracks.first
    }

    private var similarTracks: [Track] {
        guard let recommendationSeed else { return [] }

        let seedArtists = Set(
            [recommendationSeed.artist, recommendationSeed.albumArtist]
                .compactMap(normalizedMetadata)
        )
        let seedGenre = normalizedMetadata(recommendationSeed.genre)
        let seedAlbum = normalizedMetadata(recommendationSeed.album)

        let matches = allTracks.compactMap { track -> (track: Track, score: Int)? in
            guard track.id != recommendationSeed.id else { return nil }
            let artists = Set([track.artist, track.albumArtist].compactMap(normalizedMetadata))
            var score = artists.isDisjoint(with: seedArtists) ? 0 : 4
            if let seedGenre, normalizedMetadata(track.genre) == seedGenre {
                score += 3
            }
            if let seedAlbum, normalizedMetadata(track.album) == seedAlbum {
                score += 1
            }
            return score > 0 ? (track, score) : nil
        }

        return matches
            .sorted {
                if $0.score != $1.score { return $0.score > $1.score }
                if $0.track.playCount != $1.track.playCount {
                    return $0.track.playCount > $1.track.playCount
                }
                return $0.track.title.localizedCaseInsensitiveCompare($1.track.title) == .orderedAscending
            }
            .prefix(8)
            .map(\.track)
    }

    private var suggestedTracks: [Track] {
        let featuredTrackIDs = Set((recentlyPlayed + mostPlayedTracks).map(\.id))
        let similar = similarTracks.filter { !featuredTrackIDs.contains($0.id) }
        if !similar.isEmpty { return similar }
        guard let recommendationSeed else { return [] }
        let rated = SmartPlaylist.topRated.tracks(from: allTracks)
            .filter { !featuredTrackIDs.contains($0.id) && $0.id != recommendationSeed.id }
        if !rated.isEmpty { return Array(rated.prefix(8)) }
        return allTracks
            .filter { !featuredTrackIDs.contains($0.id) && $0.id != recommendationSeed.id }
            .sorted {
                if $0.playCount != $1.playCount { return $0.playCount > $1.playCount }
                if $0.rating != $1.rating { return $0.rating > $1.rating }
                return $0.dateAdded > $1.dateAdded
            }
            .prefix(8)
            .map { $0 }
    }

    private var suggestedTracksTitle: String {
        let featuredTrackIDs = Set((recentlyPlayed + mostPlayedTracks).map(\.id))
        let hasUnfeaturedSimilarTrack = similarTracks.contains {
            !featuredTrackIDs.contains($0.id)
        }
        guard hasUnfeaturedSimilarTrack, let recommendationSeed else { return "Recommended for You" }
        return "More Like \(recommendationSeed.title)"
    }

    private var recentlyAdded: [Track] {
        let featuredTrackIDs = Set((recentlyPlayed + mostPlayedTracks + suggestedTracks).map(\.id))
        return Array(allTracks.filter { !featuredTrackIDs.contains($0.id) }.prefix(6))
    }

    private var quickAccessItems: [HomeQuickAccessItem] {
        var items: [HomeQuickAccessItem] = userPlaylists.prefix(2).map(HomeQuickAccessItem.playlist)
        items += customSmartPlaylists.prefix(2).map(HomeQuickAccessItem.customSmartPlaylist)
        return Array(items.prefix(4))
    }

    private var greeting: String {
        switch Calendar.current.component(.hour, from: .now) {
        case 5..<12: "Good morning"
        case 12..<17: "Good afternoon"
        default: "Good evening"
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    homeHeader

                    if allTracks.isEmpty {
                        emptyLibraryPrompt
                        onlineSuggestionsSection
                    } else {
                        if !recentlyPlayed.isEmpty {
                            recentlyPlayedSection
                        }

                        if !mostPlayedTracks.isEmpty {
                            songCarouselSection("Most Played", tracks: mostPlayedTracks)
                        }

                        if !suggestedTracks.isEmpty {
                            songCarouselSection(suggestedTracksTitle, tracks: suggestedTracks)
                        }

                        if !quickAccessItems.isEmpty {
                            quickAccessSection
                        }
                        madeForYouSection
                        if !recentlyAdded.isEmpty {
                            recentlyAddedSection
                        }
                    }
                }
                .padding(.top, 12)
                .padding(.bottom, audio.currentTrack == nil ? 24 : 104)
            }
            .scrollIndicators(.hidden)
            .background(theme.baseBackground)
            .contentMargins(.bottom, audio.currentTrack == nil ? 16 : 96, for: .scrollContent)
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $showCreatePlaylist) {
                CreateEditPlaylistView()
            }
            .sheet(isPresented: $showCreateSmartPlaylist) {
                CreateSmartPlaylistView()
            }
            .sheet(item: $editingTrack) { track in
                TagEditorView(track: track)
            }
            .sheet(item: $playlistTrack) { track in
                AddToPlaylistSheet(track: track)
            }
            .fileImporter(
                isPresented: $showFileImporter,
                allowedContentTypes: [.audio],
                allowsMultipleSelection: true
            ) { result in
                if case .success(let urls) = result {
                    Task {
                        importSummary = await LibraryImporter.importFiles(from: urls, context: context)
                    }
                }
            }
            .alert(
                "Audio Import",
                isPresented: Binding(
                    get: { importSummary != nil },
                    set: { if !$0 { importSummary = nil } }
                )
            ) {
                Button("OK") { importSummary = nil }
            } message: {
                Text(importSummary?.message ?? "")
            }
        }
        .tint(theme.accentColor)
        .preferredColorScheme(theme.preferredColorScheme)
        .task(id: allTracks.isEmpty) {
            guard allTracks.isEmpty else { return }
            await loadTrendingMusic()
        }
    }

    private var homeHeader: some View {
        HStack(alignment: .center) {
            Text(greeting)
                .font(.largeTitle.bold())
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)

            Spacer(minLength: 12)

            Menu {
                ForEach(AppAppearance.allCases) { appearance in
                    Button {
                        theme.appearance = appearance
                    } label: {
                        if theme.appearance == appearance {
                            Label(appearance.displayName, systemImage: "checkmark")
                        } else {
                            Text(appearance.displayName)
                        }
                    }
                }

                Divider()

                Button(action: onSettingsRequested) {
                    Label("Settings", systemImage: "gearshape")
                }
                Button {
                    showCreatePlaylist = true
                } label: {
                    Label("New Playlist", systemImage: "music.note.list")
                }
                Button {
                    showCreateSmartPlaylist = true
                } label: {
                    Label("Create Smart Playlist", systemImage: "list.star")
                }
            } label: {
                Image(systemName: theme.isLightAppearance ? "sun.max" : "moon.stars")
                    .font(.body.weight(.medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 42, height: 42)
                    .background(theme.surfaceBackground.opacity(0.82), in: Circle())
            }
            .accessibilityLabel("Appearance and settings")
        }
        .padding(.horizontal, 20)
    }

    private var emptyLibraryPrompt: some View {
        VStack(spacing: 14) {
            Image(systemName: "music.note.list")
                .font(.system(size: 32, weight: .medium))
                .foregroundStyle(theme.accentColor)

            Text("Build Your Music Home")
                .font(.headline)
                .foregroundStyle(.primary)

            Text("Import songs or search YouTube to build your home feed.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            HStack(spacing: 12) {
                Button {
                    showFileImporter = true
                } label: {
                    Label("Import Songs", systemImage: "plus")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 42)
                        .background(theme.accentColor, in: Capsule())
                        .foregroundStyle(theme.onAccentColor)
                }
                .buttonStyle(.plain)

                Button(action: onSearchRequested) {
                    Label("Search YouTube", systemImage: "magnifyingglass")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 42)
                        .background(theme.accentColor.opacity(0.14), in: Capsule())
                        .foregroundStyle(theme.accentColor)
                }
                .buttonStyle(.plain)
            }
            .padding(.top, 4)
        }
        .padding(22)
        .frame(maxWidth: .infinity)
        .background(theme.surfaceBackground, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .padding(.horizontal, 16)
        .padding(.top, 24)
    }

    private var onlineSuggestionsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    sectionTitle("Trending Music")
                    Text("Popular music videos on YouTube")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if MusicSourceService.hasYouTubeAPIKey {
                    Button {
                        Task { await loadTrendingMusic() }
                    } label: {
                        if isLoadingTrending {
                            ProgressView()
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                    }
                    .disabled(isLoadingTrending)
                    .accessibilityLabel("Refresh trending music")
                }
            }
            .padding(.horizontal, 20)

            if !MusicSourceService.hasYouTubeAPIKey {
                Label(
                    "Trending suggestions need a configured YouTube API key.",
                    systemImage: "key"
                )
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 20)
            } else if isLoadingTrending && trendingResults.isEmpty {
                ProgressView("Loading suggestions...")
                    .frame(maxWidth: .infinity, minHeight: 140)
            } else if let trendingError, trendingResults.isEmpty {
                VStack(spacing: 8) {
                    Text(trendingError)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    Button("Try Again") {
                        Task { await loadTrendingMusic() }
                    }
                    .buttonStyle(.bordered)
                }
                .frame(maxWidth: .infinity, minHeight: 120)
                .padding(.horizontal, 20)
            } else if trendingResults.isEmpty {
                ContentUnavailableView(
                    "No Trending Suggestions",
                    systemImage: "music.note",
                    description: Text("Try refreshing or search for a song.")
                )
                .frame(minHeight: 140)
            } else {
                if let trendingError {
                    Text(trendingError)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 20)
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(trendingResults) { result in
                            onlineSuggestionCard(result)
                        }
                    }
                    .padding(.horizontal, 20)
                }
                if let trendingStatusMessage {
                    Text(trendingStatusMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 20)
                }
            }
        }
    }

    private func onlineSuggestionCard(_ result: YouTubeSearchResult) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                Task { await playTrendingResult(result) }
            } label: {
                VStack(alignment: .leading, spacing: 8) {
                    AsyncImage(url: result.thumbnailURL) { phase in
                        if let image = phase.image {
                            image
                                .resizable()
                                .scaledToFill()
                        } else {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(theme.surfaceBackground)
                                .overlay {
                                    Image(systemName: "music.note")
                                        .foregroundStyle(.secondary)
                                }
                        }
                    }
                    .frame(width: 188, height: 106)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                    Text(result.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                    Text(result.channelTitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    if let duration = result.formattedDuration {
                        Text(duration)
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(width: 188, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Play \(result.title) by \(result.channelTitle)")

            HStack(spacing: 12) {
                Button {
                    Task { await addTrendingResult(result) }
                } label: {
                    if processingTrendingTrackIDs.contains(result.id) {
                        ProgressView()
                    } else {
                        Label("Add", systemImage: "plus")
                            .font(.caption.weight(.semibold))
                    }
                }
                .buttonStyle(.plain)
                .foregroundStyle(theme.accentColor)
                .disabled(processingTrendingTrackIDs.contains(result.id))

                Spacer(minLength: 0)

                Button {
                    Task { await playTrendingResult(result) }
                } label: {
                    Label("Play", systemImage: "play.fill")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(theme.accentColor)
                .disabled(processingTrendingTrackIDs.contains(result.id))
            }
        }
        .padding(12)
        .background(theme.surfaceBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .frame(width: 212)
    }

    @MainActor
    private func loadTrendingMusic() async {
        guard allTracks.isEmpty, !isLoadingTrending else { return }
        guard MusicSourceService.hasYouTubeAPIKey else { return }

        isLoadingTrending = true
        trendingError = nil
        defer { isLoadingTrending = false }
        do {
            let results = try await MusicSourceService.fetchTrendingYouTubeMusic()
            guard !Task.isCancelled, allTracks.isEmpty else { return }
            trendingResults = results
        } catch {
            guard !Task.isCancelled else { return }
            trendingError = error.localizedDescription
        }
    }

    @MainActor
    private func addTrendingResult(_ result: YouTubeSearchResult) async {
        guard processingTrendingTrackIDs.insert(result.id).inserted else { return }
        defer { processingTrendingTrackIDs.remove(result.id) }

        do {
            let outcome = try await track(for: result)
            trendingStatusMessage = outcome.wasAdded
                ? "Added \"\(result.title)\" to your library."
                : "\"\(result.title)\" is already in your library."
        } catch {
            trendingError = error.localizedDescription
        }
    }

    @MainActor
    private func playTrendingResult(_ result: YouTubeSearchResult) async {
        guard processingTrendingTrackIDs.insert(result.id).inserted else { return }
        defer { processingTrendingTrackIDs.remove(result.id) }

        do {
            let outcome = try await track(for: result)
            audio.play(track: outcome.track, in: [outcome.track])
        } catch {
            trendingError = error.localizedDescription
        }
    }

    @MainActor
    private func track(for result: YouTubeSearchResult) async throws -> (track: Track, wasAdded: Bool) {
        let fileName = "remote:youtube:\(result.id)"
        let descriptor = FetchDescriptor<Track>(predicate: #Predicate { $0.fileName == fileName })
        if let existingTrack = try context.fetch(descriptor).first {
            return (existingTrack, false)
        }

        let draft = await MusicSourceService.makeYouTubeDraft(from: result)
        let track = try MusicSourceService.insertTrack(from: draft, context: context)
        return (track, true)
    }

    private var quickAccessSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("Quick Access")
                .padding(.horizontal, 20)

            LazyVGrid(
                columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)],
                spacing: 10
            ) {
                ForEach(quickAccessItems) { item in
                    quickAccessTile(item)
                }
            }
            .padding(.horizontal, 16)
        }
    }

    @ViewBuilder
    private func quickAccessTile(_ item: HomeQuickAccessItem) -> some View {
        switch item {
        case .playlist(let playlist):
            NavigationLink {
                UserPlaylistDetailView(playlist: playlist)
            } label: {
                quickAccessCard(title: playlist.name) {
                    PlaylistArtworkTile(
                        tracks: playlist.resolvedTracks(from: allTracks),
                        size: 44,
                        cornerRadius: 8
                    )
                }
            }
            .buttonStyle(.plain)

        case .customSmartPlaylist(let playlist):
            NavigationLink {
                CustomSmartPlaylistDetailView(playlist: playlist)
            } label: {
                quickAccessCard(title: playlist.name) {
                    quickAccessIcon("list.star", tint: theme.accentColor)
                }
            }
            .buttonStyle(.plain)
        }
    }

    private func quickAccessCard<Artwork: View>(
        title: String,
        @ViewBuilder artwork: () -> Artwork
    ) -> some View {
        HStack(spacing: 9) {
            artwork()
                .frame(width: 44, height: 44)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(2)
                .multilineTextAlignment(.leading)

            Spacer(minLength: 0)
        }
        .padding(7)
        .frame(maxWidth: .infinity, minHeight: 58, alignment: .leading)
        .background(theme.surfaceBackground, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
    }

    private func quickAccessIcon(_ symbol: String, tint: Color) -> some View {
        RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(tint.opacity(0.16))
            .overlay {
                Image(systemName: symbol)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(tint)
            }
    }

    private var recentlyPlayedSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("Jump Back In")
                .padding(.horizontal, 20)

            if recentlyPlayed.count == 1, let track = recentlyPlayed.first {
                singleTrackRow(track)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 14) {
                        ForEach(recentlyPlayed) { track in
                            Button {
                                audio.play(track: track, in: recentlyPlayed)
                            } label: {
                                VStack(alignment: .leading, spacing: 7) {
                                    ArtworkView(track: track, size: 142, cornerRadius: 14)
                                    Text(track.title)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    Text(track.artist)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .frame(width: 142)
                            }
                            .buttonStyle(.plain)
                            .contextMenu { trackContextMenu(track) }
                        }
                    }
                    .padding(.horizontal, 20)
                }
            }
        }
    }

    private func songCarouselSection(_ title: String, tracks: [Track]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle(title)
                .padding(.horizontal, 20)

            if tracks.count == 1, let track = tracks.first {
                singleTrackRow(track)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 14) {
                        ForEach(tracks) { track in
                            Button {
                                audio.play(track: track, in: tracks)
                            } label: {
                                VStack(alignment: .leading, spacing: 7) {
                                    ArtworkView(track: track, size: 142, cornerRadius: 14)
                                    Text(track.title)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    Text(track.artist)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .frame(width: 142)
                            }
                            .buttonStyle(.plain)
                            .contextMenu { trackContextMenu(track) }
                        }
                    }
                    .padding(.horizontal, 20)
                }
            }
        }
    }

    private func singleTrackRow(_ track: Track) -> some View {
        Button {
            audio.play(track: track, in: [track])
        } label: {
            HStack(spacing: 12) {
                ArtworkView(track: track, size: 58, cornerRadius: 10)

                VStack(alignment: .leading, spacing: 4) {
                    Text(track.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(track.artist)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                Image(systemName: "play.fill")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(theme.accentColor)
                    .frame(width: 36, height: 36)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(theme.surfaceBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
        .contextMenu { trackContextMenu(track) }
    }

    private func normalizedMetadata(_ value: String?) -> String? {
        guard let value else { return nil }
        let normalized = value.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
        guard !normalized.isEmpty,
              normalized != "unknown artist",
              normalized != "unknown album" else {
            return nil
        }
        return normalized
    }

    private var madeForYouSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("Made For You")
                .padding(.horizontal, 20)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 14) {
                    ForEach(featuredMixes) { playlist in
                        NavigationLink {
                            SmartPlaylistDetailView(playlist: playlist)
                        } label: {
                            VStack(alignment: .leading, spacing: 8) {
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .fill(playlist.tint.opacity(0.17))
                                    .frame(width: 142, height: 142)
                                    .overlay {
                                        Image(systemName: playlist.systemImage)
                                            .font(.system(size: 38, weight: .semibold))
                                            .foregroundStyle(playlist.tint)
                                    }

                                Text(playlist.title)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)

                                Text(playlist.subtitle)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            .frame(width: 142, alignment: .leading)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 20)
            }
        }
    }

    private var recentlyAddedSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                sectionTitle("Recently Added")
                Spacer()
                Button("See All", action: onLibraryRequested)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(theme.accentColor)
            }
            .padding(.horizontal, 20)

            LazyVStack(spacing: 2) {
                ForEach(recentlyAdded) { track in
                    Button {
                        audio.play(track: track, in: recentlyAdded)
                    } label: {
                        HStack(spacing: 12) {
                            ArtworkView(track: track, size: 50, cornerRadius: 8)

                            VStack(alignment: .leading, spacing: 3) {
                                Text(track.title)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(audio.currentTrack?.id == track.id ? theme.accentColor : .primary)
                                    .lineLimit(1)
                                Text(track.artist)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }

                            Spacer(minLength: 4)

                            if audio.currentTrack?.id == track.id && audio.isPlaying {
                                Image(systemName: "waveform")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(theme.accentColor)
                            }
                        }
                        .contentShape(Rectangle())
                        .padding(.horizontal, 20)
                        .padding(.vertical, 6)
                    }
                    .buttonStyle(.plain)
                    .contextMenu { trackContextMenu(track) }
                }
            }
        }
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.title3.bold())
            .foregroundStyle(.primary)
    }

    @ViewBuilder
    private func trackContextMenu(_ track: Track) -> some View {
        TrackShareLink(track: track)
        Divider()
        Button {
            audio.enqueueNext(track)
        } label: {
            Label("Play Next", systemImage: "text.insert")
        }
        Button {
            audio.enqueueLast(track)
        } label: {
            Label("Add to Queue", systemImage: "text.append")
        }
        Button {
            playlistTrack = track
        } label: {
            Label("Add to Playlist", systemImage: "text.badge.plus")
        }
        Divider()
        Button {
            editingTrack = track
        } label: {
            Label("Edit Tags", systemImage: "square.and.pencil")
        }
    }
}
