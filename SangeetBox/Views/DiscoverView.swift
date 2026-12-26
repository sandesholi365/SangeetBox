import SwiftUI
import SwiftData

struct DiscoverView: View {
    @Environment(\.modelContext) private var context
    @EnvironmentObject private var audio: AudioEngineManager
    @EnvironmentObject private var theme: AppThemeManager

    @State private var searchText = ""
    @State private var searchResults: [YouTubeSearchResult] = []
    @State private var trendingResults: [YouTubeSearchResult] = []
    @State private var searched = false
    @State private var isSearching = false
    @State private var isLoadingTrending = false
    @State private var addingTrackIDs: Set<String> = []
    @State private var statusMessage: String?
    @State private var errorMessage: String?
    @State private var searchRequestID = UUID()
    @State private var activeSearchQuery = ""
    @FocusState private var searchFieldFocused: Bool

    private let genres = ["Pop", "Hip-Hop", "Rock", "R&B", "Electronic", "Latin", "Country", "Jazz", "Classical"]

    private var hasAPIKey: Bool {
        guard let key = MusicSourceService.youtubeAPIKey else { return false }
        return !key.isEmpty
    }

    var body: some View {
        NavigationStack {
            Group {
                if hasAPIKey {
                    discoveryContent
                } else {
                    apiKeyPrompt
                }
            }
            .background(theme.baseBackground)
            .navigationTitle("Discover")
            .toolbar {
                if hasAPIKey {
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        Button {
                            Task { await loadTrending() }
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
            }
            .alert(
                "Discover Music",
                isPresented: Binding(
                    get: { errorMessage != nil },
                    set: { if !$0 { errorMessage = nil } }
                )
            ) {
                Button("OK") { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "")
            }
            .task {
                await loadTrending()
            }
        }
        .keyboardDoneToolbar()
    }

    private var discoveryContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                searchSection
                genreSection
                trendingSection
                searchResultsSection

                if let statusMessage {
                    Text(statusMessage)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal)
                }
            }
            .padding(.vertical, 16)
        }
        .background {
            theme.baseBackground
                .contentShape(Rectangle())
                .onTapGesture {
                    searchFieldFocused = false
                }
        }
        .scrollDismissesKeyboard(.interactively)
        .contentMargins(.bottom, audio.currentTrack == nil ? 16 : 96, for: .scrollContent)
        .onChange(of: searchText) { _, _ in
            searchRequestID = UUID()
            activeSearchQuery = ""
            searchResults = []
            searched = false
            isSearching = false
        }
        .refreshable {
            await loadTrending()
        }
    }

    private var apiKeyPrompt: some View {
        ContentUnavailableView {
            Label("YouTube search is currently unavailable.", systemImage: "sparkles")
        } description: {
            Text("Try again later.")
        } actions: {
            Link("YouTube Terms of Service", destination: URL(string: "https://www.youtube.com/t/terms")!)
                .font(.footnote)
        }
    }

    private var searchSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Find music")
                .font(.title3.bold())

            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)

                TextField("Song, artist, or genre", text: $searchText)
                    .submitLabel(.search)
                    .autocorrectionDisabled()
                    .focused($searchFieldFocused)
                    .onSubmit {
                        searchFieldFocused = false
                        Task { await searchMusic() }
                    }

                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                        searchResults = []
                        searched = false
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear search")
                }

                Button {
                    Task { await searchMusic() }
                } label: {
                    if isSearching {
                        ProgressView()
                    } else {
                        Image(systemName: "arrow.right.circle.fill")
                            .font(.title2)
                            .foregroundStyle(theme.accentColor)
                    }
                }
                .buttonStyle(.plain)
                .disabled(isSearching || searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityLabel("Search music")
            }
            .padding(12)
            .background(theme.surfaceBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))

            Text("Results play in YouTube’s official player.")
                .font(.caption)
                .foregroundStyle(.secondary)

            Link("YouTube Terms of Service", destination: URL(string: "https://www.youtube.com/t/terms")!)
                .font(.caption)
        }
        .padding(.horizontal)
        .task(id: searchText) {
            let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !query.isEmpty else {
                searchResults = []
                searched = false
                return
            }
            await searchMusic(query: query, debounce: true)
        }
    }

    private var genreSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Browse Genres")
                .font(.title3.bold())
                .padding(.horizontal)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(genres, id: \.self) { genre in
                        Button {
                            searchText = "\(genre) music"
                            Task { await searchMusic() }
                        } label: {
                            Text(genre)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(theme.isLightAppearance ? Color.primary : Color.white)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 9)
                                .background(theme.surfaceBackground, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .disabled(isSearching)
                    }
                }
                .padding(.horizontal)
            }
        }
    }

    private var trendingSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Trending Music")
                        .font(.title3.bold())
                    Text("Popular Music-category videos on YouTube")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(.horizontal)

            if isLoadingTrending && trendingResults.isEmpty {
                ProgressView("Loading trending music...")
                    .frame(maxWidth: .infinity, minHeight: 140)
            } else if trendingResults.isEmpty {
                ContentUnavailableView(
                    "No Trending Results",
                    systemImage: "music.note",
                    description: Text("Pull to refresh or try a search.")
                )
                .frame(minHeight: 140)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(trendingResults) { result in
                            trendingCard(result)
                        }
                    }
                    .padding(.horizontal)
                }
            }
        }
    }

    private var searchResultsSection: some View {
        Group {
            if isSearching {
                ProgressView("Searching YouTube Music...")
                    .frame(maxWidth: .infinity, minHeight: 80)
            } else if searched {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Search Results")
                        .font(.title3.bold())
                        .padding(.horizontal)

                    if searchResults.isEmpty {
                        ContentUnavailableView.search(text: searchText)
                            .frame(minHeight: 150)
                    } else {
                        LazyVStack(spacing: 8) {
                            ForEach(searchResults) { result in
                                searchResultRow(result)
                            }
                        }
                        .padding(.horizontal)
                    }
                }
            }
        }
    }

    private func trendingCard(_ result: YouTubeSearchResult) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                Task { await play(result) }
            } label: {
                VStack(alignment: .leading, spacing: 8) {
                    artwork(for: result, size: CGSize(width: 188, height: 112))
                    Text(result.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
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

            HStack(spacing: 8) {
                addButton(for: result)
                Spacer(minLength: 0)
                Button {
                    Task { await play(result) }
                } label: {
                    Label("Play", systemImage: "play.fill")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(theme.accentColor)
                .disabled(addingTrackIDs.contains(result.id))
            }
        }
        .padding(12)
        .background(theme.surfaceBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .frame(width: 212)
    }

    private func searchResultRow(_ result: YouTubeSearchResult) -> some View {
        HStack(spacing: 12) {
            Button {
                Task { await play(result) }
            } label: {
                HStack(spacing: 12) {
                    artwork(for: result, size: CGSize(width: 64, height: 48))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(result.title)
                            .font(.subheadline.weight(.medium))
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
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Play \(result.title) by \(result.channelTitle)")

            Spacer(minLength: 4)
            addButton(for: result)
        }
        .padding(10)
        .background(theme.surfaceBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func artwork(for result: YouTubeSearchResult, size: CGSize) -> some View {
        AsyncImage(url: result.thumbnailURL) { phase in
            if let image = phase.image {
                image
                    .resizable()
                    .scaledToFill()
            } else if phase.error != nil {
                Color.secondary.opacity(0.15)
                    .overlay(Image(systemName: "music.note").foregroundStyle(.secondary))
            } else {
                Color.secondary.opacity(0.12)
                    .overlay(ProgressView())
            }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func addButton(for result: YouTubeSearchResult) -> some View {
        Button {
            Task { await addToLibrary(result) }
        } label: {
            if addingTrackIDs.contains(result.id) {
                ProgressView()
                    .frame(minWidth: 42, minHeight: 32)
            } else {
                Label("Add", systemImage: "plus")
                    .font(.caption.weight(.semibold))
                    .frame(minWidth: 42, minHeight: 32)
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(theme.accentColor)
        .disabled(addingTrackIDs.contains(result.id))
        .accessibilityLabel("Add \(result.title) to Library")
    }

    @MainActor
    private func loadTrending() async {
        guard hasAPIKey else {
            trendingResults = []
            return
        }

        isLoadingTrending = true
        defer { isLoadingTrending = false }
        do {
            trendingResults = try await MusicSourceService.fetchTrendingYouTubeMusic()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    @MainActor
    private func searchMusic(query: String? = nil, debounce: Bool = false) async {
        let query = query ?? searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }
        guard !(isSearching && activeSearchQuery == query) else { return }

        let requestID = UUID()
        searchRequestID = requestID
        activeSearchQuery = query
        isSearching = true
        searched = true
        statusMessage = nil
        defer {
            if searchRequestID == requestID {
                isSearching = false
            }
        }
        if debounce {
            do {
                try await Task.sleep(nanoseconds: 600_000_000)
            } catch {
                return
            }
        }
        guard !Task.isCancelled, searchRequestID == requestID else { return }
        do {
            searchResults = try await MusicSourceService.searchYouTubeMusic(query: query)
            guard !Task.isCancelled, searchRequestID == requestID else { return }
        } catch {
            guard !Task.isCancelled, searchRequestID == requestID else { return }
            searchResults = []
            errorMessage = error.localizedDescription
        }
    }

    @MainActor
    private func addToLibrary(_ result: YouTubeSearchResult) async {
        addingTrackIDs.insert(result.id)
        defer { addingTrackIDs.remove(result.id) }

        do {
            let outcome = try await track(for: result)
            statusMessage = outcome.wasAdded
                ? "Added \"\(result.title)\" to your library."
                : "\"\(result.title)\" is already in your library."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    @MainActor
    private func play(_ result: YouTubeSearchResult) async {
        addingTrackIDs.insert(result.id)
        defer { addingTrackIDs.remove(result.id) }

        do {
            let outcome = try await track(for: result)
            let queueResults = searchResults.contains(where: { $0.id == result.id })
                ? searchResults
                : trendingResults
            let queue = queueResults.map { queueResult in
                queueResult.id == result.id
                    ? outcome.track
                    : MusicSourceService.makeYouTubeTrack(from: queueResult)
            }
            audio.play(track: outcome.track, in: queue.isEmpty ? [outcome.track] : queue)
        } catch {
            errorMessage = error.localizedDescription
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
}
