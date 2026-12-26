import SwiftUI
import SwiftData
import UIKit

struct YouTubeMusicImportView: View {
    let linkOnly: Bool

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @EnvironmentObject private var theme: AppThemeManager
    @EnvironmentObject private var audio: AudioEngineManager
    @Query private var existingTracks: [Track]

    @State private var mode: ImportMode = .song
    @State private var urlInput = ""
    @State private var playlistURLInput = ""
    @State private var searchQuery = ""

    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var draft: RemoteTrackDraft?
    @State private var playlistDraft: ImportedPlaylistDraft?
    @State private var confirmedMusicOnly = false
    @State private var searchResults: [YouTubeSearchResult] = []
    @State private var addedMessage: String?

    private enum ImportMode: String, CaseIterable, Identifiable {
        case song = "Song"
        case playlist = "Playlist"
        case search = "Search"
        var id: String { rawValue }
    }

    init(linkOnly: Bool = false) {
        self.linkOnly = linkOnly
    }

    private var hasAPIKey: Bool {
        !(MusicSourceService.youtubeAPIKey ?? "").isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Method", selection: $mode) {
                        ForEach(ImportMode.allCases.filter { !linkOnly || $0 != .search }) { item in
                            Text(item.rawValue).tag(item)
                        }
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                }

                switch mode {
                case .song:
                    linkSection
                case .playlist:
                    playlistSection
                case .search:
                    searchSection
                }

                if let errorMessage {
                    Section {
                        Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                            .font(.subheadline)
                            .foregroundStyle(.orange)
                    }
                }

                if let addedMessage {
                    Section {
                        Label(addedMessage, systemImage: "checkmark.circle.fill")
                            .font(.subheadline)
                            .foregroundStyle(.green)
                    }
                }

                if mode == .playlist, playlistDraft != nil {
                    playlistPreviewSection
                } else if mode != .playlist, draft != nil {
                    previewSection
                }

                if !linkOnly {
                    Section {
                        Button {
                            if let url = URL(string: "https://music.youtube.com") {
                                openURL(url)
                            }
                        } label: {
                            Label("Open YouTube Music to Browse", systemImage: "arrow.up.right.square")
                        }
                    } footer: {
                        Text("YouTube Shorts are blocked so only music is added. Tracks stream via YouTube's official embedded player. For offline playback, import local audio files.")
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(linkOnly ? "Paste a Link" : "YouTube Music")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Close") { dismiss() }
                }
                if mode == .playlist, let pDraft = playlistDraft {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Import") {
                            Task { await savePlaylistDraft() }
                        }
                        .fontWeight(.semibold)
                        .disabled(isLoading || !pDraft.items.contains(where: \.isSelected))
                    }
                } else if mode != .playlist, draft != nil {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Add") { saveDraft() }
                            .fontWeight(.semibold)
                            .disabled(isLoading || !canSaveDraft)
                    }
                }
            }
        }
        .tint(theme.accentColor)
        .preferredColorScheme(theme.preferredColorScheme)
        .keyboardDoneToolbar()
    }

    private var canSaveDraft: Bool {
        guard let draft else { return false }
        let hasTitle = !draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return hasTitle && (draft.isMusicVerified || confirmedMusicOnly)
    }

    // MARK: - Single Song Link

    private var linkSection: some View {
        Section("Song Link (Music Only)") {
            HStack {
                TextField("https://music.youtube.com/watch?v=...", text: $urlInput)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)

                Button("Paste") {
                    if let text = UIPasteboard.general.string {
                        urlInput = text
                    }
                }
                .font(.caption.weight(.semibold))
                .buttonStyle(.bordered)
            }

            Button {
                Task { await fetchFromLink() }
            } label: {
                HStack {
                    if isLoading {
                        ProgressView().padding(.trailing, 4)
                    }
                    Text(isLoading ? "Fetching..." : "Fetch Song Details")
                }
                .frame(maxWidth: .infinity)
            }
            .disabled(isLoading || urlInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }

    // MARK: - Playlist Import

    private var playlistSection: some View {
        Section {
            HStack {
                TextField("https://music.youtube.com/playlist?list=...", text: $playlistURLInput)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)

                Button("Paste") {
                    if let text = UIPasteboard.general.string {
                        playlistURLInput = text
                    }
                }
                .font(.caption.weight(.semibold))
                .buttonStyle(.bordered)
            }

            Button {
                Task { await fetchPlaylist() }
            } label: {
                HStack {
                    if isLoading {
                        ProgressView().padding(.trailing, 4)
                    }
                    Text(isLoading ? "Loading Playlist..." : "Load Playlist Songs")
                }
                .frame(maxWidth: .infinity)
            }
            .disabled(isLoading || playlistURLInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        } header: {
            Text("YouTube / YT Music Playlist")
        } footer: {
            if hasAPIKey {
                Text("Public or unlisted playlists can load up to 200 songs.")
            } else {
                Text("Public playlists can load up to 15 songs. YouTube search is currently unavailable.")
            }
        }
    }

    private var playlistPreviewSection: some View {
        Group {
            if let current = playlistDraft {
                let selectedCount = current.items.filter(\.isSelected).count

                Section("Playlist Details") {
                    HStack(spacing: 14) {
                        if let data = current.coverArtworkData, let uiImage = UIImage(data: data) {
                            Image(uiImage: uiImage)
                                .resizable()
                                .scaledToFill()
                                .frame(width: 64, height: 64)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        } else {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(TrackSource.youtube.tint.opacity(0.18))
                                .frame(width: 64, height: 64)
                                .overlay(
                                    Image(systemName: TrackSource.youtube.systemImage)
                                        .foregroundStyle(TrackSource.youtube.tint)
                                )
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            Text("\(current.items.count) song\(current.items.count == 1 ? "" : "s") found")
                                .font(.subheadline.weight(.semibold))
                            if current.usedPartialPublicFeed {
                                Text("Public feed preview (up to 15)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }

                    TextField("Playlist Name", text: playlistNameBinding)
                        .fontWeight(.medium)

                    Button {
                        Task { await savePlaylistDraft() }
                    } label: {
                        Label("Import Playlist (\(selectedCount) songs)", systemImage: "text.badge.plus")
                            .fontWeight(.semibold)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isLoading || selectedCount == 0)
                }

                Section {
                    ForEach(current.items.indices, id: \.self) { index in
                        let item = current.items[index]
                        Button {
                            playlistDraft?.items[index].isSelected.toggle()
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: item.isSelected ? "checkmark.circle.fill" : "circle")
                                    .font(.title3)
                                    .foregroundStyle(item.isSelected ? theme.accentColor : .secondary)

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.title)
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    Text(item.artist)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                } header: {
                    HStack {
                        Text("Songs to Import")
                        Spacer()
                        Button(selectedCount == current.items.count ? "Deselect All" : "Select All") {
                            let newValue = (selectedCount != current.items.count)
                            for i in 0..<(playlistDraft?.items.count ?? 0) {
                                playlistDraft?.items[i].isSelected = newValue
                            }
                        }
                        .font(.caption2.weight(.semibold))
                    }
                }
            }
        }
    }

    // MARK: - Search Mode

    private var searchSection: some View {
        Group {
            if !hasAPIKey {
                Section {
                    Text("YouTube search is currently unavailable.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } header: {
                    Text("Search YouTube Music")
                }
            }

            if hasAPIKey {
                Section("Search YouTube Music") {
                    HStack {
                        TextField("Song or artist name", text: $searchQuery)
                            .submitLabel(.search)
                            .task(id: searchQuery) {
                                let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
                                searchResults = []
                                errorMessage = nil
                                guard !query.isEmpty else { return }
                                do {
                                    try await Task.sleep(nanoseconds: 600_000_000)
                                } catch {
                                    return
                                }
                                guard !Task.isCancelled else { return }
                                await runSearch(query: query)
                            }
                        if isLoading {
                            ProgressView()
                        }
                    }
                }

                if !searchResults.isEmpty {
                    Section("Music Results") {
                        ForEach(searchResults) { result in
                            HStack(spacing: 12) {
                                Button {
                                    Task { await playSearchResult(result) }
                                } label: {
                                    HStack(spacing: 12) {
                                    AsyncImage(url: result.thumbnailURL) { phase in
                                        if let image = phase.image {
                                            image.resizable().scaledToFill()
                                        } else {
                                            Color(white: 0.18)
                                                .overlay(Image(systemName: "music.note").foregroundStyle(.secondary))
                                        }
                                    }
                                    .frame(width: 48, height: 48)
                                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(result.title)
                                            .font(.subheadline.weight(.medium))
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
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
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Play \(result.title) by \(result.channelTitle)")

                                Button {
                                    Task { await addSearchResult(result) }
                                } label: {
                                    Image(systemName: "plus.circle.fill")
                                        .foregroundStyle(TrackSource.youtube.tint)
                                        .font(.title3)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Add \(result.title) to Library")
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Single Track Preview

    private var previewSection: some View {
        Section("Ready to Add") {
            if let currentDraft = draft {
                HStack(spacing: 14) {
                    if let data = currentDraft.artworkData, let uiImage = UIImage(data: data) {
                        Image(uiImage: uiImage)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 68, height: 68)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    } else {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(TrackSource.youtube.tint.opacity(0.18))
                            .frame(width: 68, height: 68)
                            .overlay(
                                Image(systemName: TrackSource.youtube.systemImage)
                                    .foregroundStyle(TrackSource.youtube.tint)
                            )
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Label(
                            currentDraft.isMusicVerified ? "Music Track Ready" : "Confirm This Is Music",
                            systemImage: currentDraft.isMusicVerified ? "checkmark.seal.fill" : "music.note"
                        )
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(currentDraft.isMusicVerified ? .green : .orange)

                        if currentDraft.duration > 0 {
                            Text("Duration: \(formatTime(currentDraft.duration))")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(.vertical, 4)

                TextField("Title", text: binding(for: \.title))
                TextField("Artist", text: binding(for: \.artist))
                TextField("Album", text: binding(for: \.album))

                if !currentDraft.isMusicVerified {
                    Toggle("This YouTube link is a music track", isOn: $confirmedMusicOnly)
                        .font(.subheadline)
                }

                Button {
                    saveDraft()
                } label: {
                    Label("Add to Library", systemImage: "plus.circle.fill")
                        .fontWeight(.semibold)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(!canSaveDraft)
            }
        }
    }

    // MARK: - Bindings & Actions

    private func binding<Value>(for keyPath: WritableKeyPath<RemoteTrackDraft, Value>) -> Binding<Value> {
        Binding(
            get: { draft![keyPath: keyPath] },
            set: { draft?[keyPath: keyPath] = $0 }
        )
    }

    private var playlistNameBinding: Binding<String> {
        Binding(
            get: { playlistDraft?.name ?? "" },
            set: { playlistDraft?.name = $0 }
        )
    }

    private func fetchFromLink() async {
        // Auto-detect playlist links pasted in Song tab
        if PlaylistImportService.parseYouTubePlaylistID(from: urlInput) != nil,
           !urlInput.contains("watch?v=") {
            playlistURLInput = urlInput
            mode = .playlist
            await fetchPlaylist()
            return
        }

        isLoading = true
        errorMessage = nil
        addedMessage = nil
        draft = nil
        confirmedMusicOnly = false
        defer { isLoading = false }

        do {
            draft = try await MusicSourceService.fetchYouTubeDraft(from: urlInput)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func fetchPlaylist() async {
        isLoading = true
        errorMessage = nil
        addedMessage = nil
        playlistDraft = nil
        defer { isLoading = false }

        do {
            playlistDraft = try await PlaylistImportService.fetchYouTubePlaylist(from: playlistURLInput)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func savePlaylistDraft() async {
        guard let playlistDraft else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            let result = try await PlaylistImportService.importPlaylist(
                draft: playlistDraft,
                context: context,
                existingTracks: existingTracks
            )
            addedMessage = "Imported \"\(result.playlist.name)\" — \(result.addedSongs) new song\(result.addedSongs == 1 ? "" : "s") added" + (result.reusedSongs > 0 ? ", \(result.reusedSongs) already in library." : ".")
            self.playlistDraft = nil
            self.playlistURLInput = ""
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func runSearch(query: String) async {
        isLoading = true
        errorMessage = nil
        addedMessage = nil
        defer { isLoading = false }

        do {
            searchResults = try await MusicSourceService.searchYouTubeMusic(query: query)
            guard !Task.isCancelled else { return }
            if searchResults.isEmpty {
                errorMessage = "No embeddable music tracks found for \"\(query)\"."
            }
        } catch {
            guard !Task.isCancelled else { return }
            errorMessage = error.localizedDescription
        }
    }

    private func playSearchResult(_ result: YouTubeSearchResult) async {
        isLoading = true
        errorMessage = nil
        addedMessage = nil
        defer { isLoading = false }

        do {
            let (track, _) = try await youtubeTrack(for: result)
            let queue = searchResults.map { searchResult in
                existingTracks.first(where: { $0.fileName == "remote:youtube:\(searchResult.id)" })
                    ?? MusicSourceService.makeYouTubeTrack(from: searchResult)
            }
            audio.play(
                track: track,
                in: queue.map { $0.fileName == track.fileName ? track : $0 }
            )
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func addSearchResult(_ result: YouTubeSearchResult) async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            let (track, wasAdded) = try await youtubeTrack(for: result)
            addedMessage = wasAdded
                ? "Added \"\(track.title)\" from YouTube Music."
                : "\"\(track.title)\" is already in your library."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func youtubeTrack(for result: YouTubeSearchResult) async throws -> (track: Track, wasAdded: Bool) {
        let fileName = "remote:youtube:\(result.id)"
        let descriptor = FetchDescriptor<Track>(predicate: #Predicate { $0.fileName == fileName })
        if let existingTrack = try context.fetch(descriptor).first {
            return (existingTrack, false)
        }
        let draft = await MusicSourceService.makeYouTubeDraft(from: result)
        return (try MusicSourceService.insertTrack(from: draft, context: context), true)
    }

    private func saveDraft() {
        guard let draft, canSaveDraft else { return }
        do {
            let added = try MusicSourceService.insertTrack(from: draft, context: context)
            addedMessage = "Added \"\(added.title)\" from YouTube Music."
            errorMessage = nil
            self.draft = nil
            self.urlInput = ""
            self.confirmedMusicOnly = false
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func formatTime(_ seconds: Double) -> String {
        let total = Int(max(0, seconds))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
