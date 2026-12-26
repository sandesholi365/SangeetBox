import SwiftUI
import SwiftData

private enum MusicSearchFilter: String, CaseIterable, Identifiable {
    case all
    case songs
    case playlists
    case local

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: "All"
        case .songs: "Songs"
        case .playlists: "Playlists"
        case .local: "Local"
        }
    }
}

struct SearchView: View {
    @Environment(\.modelContext) private var context
    @EnvironmentObject private var audio: AudioEngineManager
    @EnvironmentObject private var theme: AppThemeManager
    @Query(sort: \Track.title) private var libraryTracks: [Track]
    @Query(sort: \UserPlaylist.dateModified, order: .reverse) private var playlists: [UserPlaylist]

    @AppStorage("library.sortOption") private var sortOptionRaw = LibrarySortOption.title.rawValue
    @AppStorage("library.sortAscending") private var sortAscending = true
    @AppStorage("search.recentQueries") private var recentSearchesJSON = "[]"

    @State private var searchText = ""
    @State private var shouldDebounceNextSearch = true
    @State private var filter: MusicSearchFilter = .all
    @State private var youtubeResults: [YouTubeSearchResult] = []
    @State private var isSearchingYouTube = false
    @State private var searchError: String?
    @State private var statusMessage: String?
    @State private var addingVideoIDs: Set<String> = []
    @State private var showPasteLink = false
    @FocusState private var searchFieldFocused: Bool

    private var query: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var sortOption: LibrarySortOption {
        LibrarySortOption(rawValue: sortOptionRaw) ?? .title
    }

    private var localTracks: [Track] {
        guard filter != .playlists else { return [] }
        return LibraryFilterEngine.apply(
            to: libraryTracks,
            searchText: query,
            sourceFilter: .local,
            sortOption: sortOption,
            ascending: sortAscending,
            topRatedOnly: false,
            unplayedOnly: false
        )
    }

    private var matchingPlaylists: [UserPlaylist] {
        guard filter == .all || filter == .playlists else { return [] }
        guard !query.isEmpty else { return filter == .playlists ? playlists : [] }
        return playlists.filter { $0.name.localizedCaseInsensitiveContains(query) }
    }

    private var shouldSearchYouTube: Bool {
        filter == .all || filter == .songs
    }

    private var savedYouTubeVideoIDs: Set<String> {
        Set(libraryTracks.compactMap(\.youtubeVideoID))
    }

    private var searchTaskID: String {
        "\(query)|\(filter.rawValue)"
    }

    private var recentSearches: [String] {
        guard let data = recentSearchesJSON.data(using: .utf8),
              let queries = try? JSONDecoder().decode([String].self, from: data) else {
            return []
        }
        return queries
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    searchBar

                    if query.isEmpty, !recentSearches.isEmpty {
                        recentSearchesSection
                    }

                    filterRow

                    if !localTracks.isEmpty {
                        localTracksSection
                    }

                    if shouldSearchYouTube && !query.isEmpty {
                        youtubeResultsSection
                    }

                    if !matchingPlaylists.isEmpty {
                        playlistsSection
                    }

                    if !query.isEmpty && localTracks.isEmpty &&
                        (!shouldSearchYouTube ||
                            (MusicSourceService.hasYouTubeAPIKey && !isSearchingYouTube && youtubeResults.isEmpty)) &&
                        matchingPlaylists.isEmpty && searchError == nil {
                        ContentUnavailableView(
                            "No Matching Music",
                            systemImage: "magnifyingglass",
                            description: Text("Try a different title, artist, album, or playlist.")
                        )
                        .padding(.top, 24)
                    } else if query.isEmpty && recentSearches.isEmpty && libraryTracks.isEmpty {
                        ContentUnavailableView(
                            "Search Music",
                            systemImage: "magnifyingglass",
                            description: Text("Search your Library and YouTube for songs and playlists.")
                        )
                        .padding(.top, 24)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, audio.currentTrack == nil ? 24 : 104)
            }
            .scrollDismissesKeyboard(.interactively)
            .background {
                theme.baseBackground
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture {
                        searchFieldFocused = false
                    }
            }
            .navigationTitle("Search")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button {
                            showPasteLink = true
                        } label: {
                            Label("Paste a YouTube Link", systemImage: "link")
                        }
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("Add music")
                }
            }
            .sheet(isPresented: $showPasteLink) {
                YouTubeMusicImportView(linkOnly: true)
            }
            .task(id: searchTaskID) {
                guard shouldSearchYouTube, !query.isEmpty else {
                    youtubeResults = []
                    isSearchingYouTube = false
                    searchError = nil
                    return
                }
                let debounce = shouldDebounceNextSearch
                shouldDebounceNextSearch = true
                await searchYouTubeMusic(query: query, debounce: debounce)
            }
            .onChange(of: searchText) { _, _ in
                youtubeResults = []
                searchError = nil
                statusMessage = nil
            }
        }
        .tint(theme.accentColor)
        .preferredColorScheme(theme.preferredColorScheme)
        .keyboardDoneToolbar()
    }

    private var searchBar: some View {
        HStack(spacing: 10) {
            if searchFieldFocused || !query.isEmpty {
                Button(action: exitSearchMode) {
                    Image(systemName: "chevron.left")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(theme.accentColor)
                        .frame(width: 28, height: 36)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Back from search")
            } else {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(theme.accentColor)
                    .frame(width: 28)
            }

            TextField("Search Music", text: $searchText)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .focused($searchFieldFocused)
                .onSubmit {
                    saveRecentSearch()
                    searchFieldFocused = false
                }

            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 48)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.surfaceBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var recentSearchesSection: some View {
        VStack(spacing: 0) {
            Button("Clear Recent Searches", action: clearRecentSearches)
                .font(.caption.weight(.medium))
                .foregroundStyle(theme.accentColor)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 2)

            LazyVStack(spacing: 0) {
                ForEach(recentSearches, id: \.self) { recentQuery in
                    HStack(spacing: 12) {
                        Button {
                            runRecentSearch(recentQuery)
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "clock.arrow.circlepath")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .frame(width: 22)
                                Text(recentQuery)
                                    .font(.subheadline)
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        Button {
                            removeRecentSearch(recentQuery)
                        } label: {
                            Image(systemName: "xmark")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.tertiary)
                                .frame(width: 32, height: 36)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Remove \(recentQuery) from recent searches")
                    }
                    .padding(.vertical, 5)
                }
            }
        }
    }

    private var filterRow: some View {
        HStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(MusicSearchFilter.allCases) { option in
                        Button {
                            filter = option
                        } label: {
                            Text(option.title)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(filter == option ? theme.onAccentColor : .secondary)
                                .padding(.horizontal, 13)
                                .frame(height: 32)
                                .background(
                                    filter == option ? theme.accentColor : theme.surfaceBackground,
                                    in: Capsule()
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if filter == .local || filter == .songs || filter == .all {
                Menu {
                    ForEach(LibrarySortOption.allCases) { option in
                        Button {
                            if sortOption == option {
                                sortAscending.toggle()
                            } else {
                                sortOptionRaw = option.rawValue
                                sortAscending = option.defaultAscending
                            }
                        } label: {
                            if sortOption == option {
                                Label(option.displayName, systemImage: "checkmark")
                            } else {
                                Text(option.displayName)
                            }
                        }
                    }
                } label: {
                    Image(systemName: "arrow.up.arrow.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 34, height: 32)
                        .background(theme.surfaceBackground, in: Capsule())
                }
                .accessibilityLabel("Sort local songs")
            }
        }
    }

    private var localTracksSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionHeading("Library", count: localTracks.count)

            LazyVStack(spacing: 4) {
                ForEach(localTracks) { track in
                    Button {
                        saveRecentSearch()
                        audio.play(track: track, in: localTracks)
                    } label: {
                        HStack(spacing: 11) {
                            ArtworkView(track: track, size: 48, cornerRadius: 9)

                            VStack(alignment: .leading, spacing: 3) {
                                Text(track.title)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(audio.currentTrack?.id == track.id ? theme.accentColor : .primary)
                                    .lineLimit(1)
                                Text("\(track.artist) • \(track.album)")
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
                        .padding(.vertical, 4)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var youtubeResultsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionHeading("YouTube", count: youtubeResults.count)

            if !MusicSourceService.hasYouTubeAPIKey {
                Text("YouTube search is currently unavailable.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 8)
            } else if isSearchingYouTube {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Searching YouTube…")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 10)
            } else if let searchError {
                Text(searchError)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 8)
            } else if youtubeResults.isEmpty {
                Text("No YouTube songs found.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 8)
            } else {
                if let topResult = youtubeResults.first {
                    Label(
                        topResult.viewCount == nil ? "Top Match" : "Most Viewed Match",
                        systemImage: topResult.viewCount == nil ? "sparkle" : "eye"
                    )
                    .font(.subheadline.weight(.semibold))
                    .padding(.top, 4)

                    youtubeResultRow(topResult)

                    if youtubeResults.count > 1 {
                        Text("More Results")
                            .font(.subheadline.weight(.semibold))
                            .padding(.top, 8)

                        LazyVStack(spacing: 4) {
                            ForEach(youtubeResults.dropFirst()) { result in
                                youtubeResultRow(result)
                            }
                        }
                    }
                }
            }

            if let statusMessage {
                Text(statusMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.top, 2)
            }
        }
    }

    private var playlistsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionHeading("Playlists", count: matchingPlaylists.count)

            ForEach(matchingPlaylists) { playlist in
                NavigationLink {
                    UserPlaylistDetailView(playlist: playlist)
                } label: {
                    HStack(spacing: 12) {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(theme.accentColor.opacity(0.15))
                            .frame(width: 46, height: 46)
                            .overlay {
                                Image(systemName: "music.note.list")
                                    .foregroundStyle(theme.accentColor)
                            }

                        VStack(alignment: .leading, spacing: 3) {
                            Text(playlist.name)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Text("\(playlist.trackIDs.count) songs")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.vertical, 4)
                }
                .simultaneousGesture(
                    TapGesture().onEnded {
                        saveRecentSearch()
                    }
                )
            }
        }
    }

    private func youtubeResultRow(_ result: YouTubeSearchResult) -> some View {
        let isSaved = savedYouTubeVideoIDs.contains(result.id)
        let subtitle = result.formattedViewCount.map {
            "\(result.channelTitle) · \($0) views"
        } ?? result.channelTitle

        return HStack(spacing: 10) {
            Button {
                playYouTubeResult(result)
            } label: {
                HStack(spacing: 10) {
                    AsyncImage(url: result.thumbnailURL) { image in
                        image.resizable().scaledToFill()
                    } placeholder: {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(theme.surfaceBackground)
                            .overlay {
                                Image(systemName: TrackSource.youtube.systemImage)
                                    .foregroundStyle(TrackSource.youtube.tint)
                            }
                    }
                    .frame(width: 54, height: 54)
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))

                    VStack(alignment: .leading, spacing: 3) {
                        Text(result.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Play \(result.title) by \(result.channelTitle)")

            if addingVideoIDs.contains(result.id) {
                ProgressView()
                    .frame(width: 34, height: 40)
            } else {
                Button {
                    addYouTubeResult(result)
                } label: {
                    Image(systemName: isSaved ? "checkmark.circle.fill" : "plus")
                        .font(isSaved ? .title3 : .body.weight(.medium))
                        .foregroundStyle(isSaved ? theme.accentColor : .secondary)
                        .frame(width: 34, height: 40)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(isSaved)
                .accessibilityLabel(isSaved ? "Already in Library" : "Add \(result.title) to Library")
            }
        }
        .padding(8)
        .background(theme.surfaceBackground.opacity(0.7), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
    }

    private func sectionHeading(_ title: String, count: Int) -> some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.headline)
            Text("\(count)")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(.bottom, 2)
    }

    @MainActor
    private func searchYouTubeMusic(query: String, debounce: Bool) async {
        guard MusicSourceService.hasYouTubeAPIKey else {
            youtubeResults = []
            isSearchingYouTube = false
            searchError = nil
            return
        }

        searchError = nil
        youtubeResults = []
        isSearchingYouTube = true

        if debounce {
            do {
                try await Task.sleep(nanoseconds: 450_000_000)
            } catch {
                return
            }
        }
        guard !Task.isCancelled else { return }

        do {
            youtubeResults = try await MusicSourceService.searchYouTubeMusic(query: query)
        } catch {
            guard !Task.isCancelled else { return }
            searchError = error.localizedDescription
        }

        if !Task.isCancelled {
            isSearchingYouTube = false
        }
    }

    private func playYouTubeResult(_ result: YouTubeSearchResult) {
        saveRecentSearch()
        let queue = youtubeResults.map { item in
            libraryTracks.first(where: { $0.youtubeVideoID == item.id })
                ?? MusicSourceService.makeYouTubeTrack(from: item)
        }
        guard let track = queue.first(where: { $0.youtubeVideoID == result.id }) else { return }
        audio.play(track: track, in: queue)
    }

    @MainActor
    private func addYouTubeResult(_ result: YouTubeSearchResult) {
        guard !addingVideoIDs.contains(result.id) else { return }
        addingVideoIDs.insert(result.id)
        saveRecentSearch()

        Task {
            defer { addingVideoIDs.remove(result.id) }
            do {
                let fileName = "remote:youtube:\(result.id)"
                let descriptor = FetchDescriptor<Track>(
                    predicate: #Predicate { $0.fileName == fileName }
                )
                if try context.fetch(descriptor).first != nil {
                    statusMessage = "This song is already in your Library."
                    return
                }

                let draft = await MusicSourceService.makeYouTubeDraft(from: result)
                _ = try MusicSourceService.insertTrack(from: draft, context: context)
                statusMessage = "Added to your Library."
            } catch {
                statusMessage = error.localizedDescription
            }
        }
    }

    private func runRecentSearch(_ recentQuery: String) {
        shouldDebounceNextSearch = false
        filter = .all
        searchText = recentQuery
        searchFieldFocused = false
        saveRecentSearch(recentQuery)
    }

    private func exitSearchMode() {
        searchText = ""
        filter = .all
        searchFieldFocused = false
        youtubeResults = []
        searchError = nil
        statusMessage = nil
    }

    private func saveRecentSearch(_ search: String? = nil) {
        let value = (search ?? query).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        let previous = recentSearches.filter {
            $0.localizedCaseInsensitiveCompare(value) != .orderedSame
        }
        persistRecentSearches(Array(([value] + previous).prefix(10)))
    }

    private func removeRecentSearch(_ search: String) {
        persistRecentSearches(
            recentSearches.filter {
                $0.localizedCaseInsensitiveCompare(search) != .orderedSame
            }
        )
    }

    private func clearRecentSearches() {
        recentSearchesJSON = "[]"
    }

    private func persistRecentSearches(_ queries: [String]) {
        guard let data = try? JSONEncoder().encode(queries),
              let encoded = String(data: data, encoding: .utf8) else {
            return
        }
        recentSearchesJSON = encoded
    }
}
