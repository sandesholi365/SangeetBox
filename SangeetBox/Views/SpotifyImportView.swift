import SwiftUI
import SwiftData
import UIKit

struct SpotifyImportView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @EnvironmentObject private var theme: AppThemeManager
    @EnvironmentObject private var spotifyWebAPI: SpotifyWebAPIService
    @Query private var existingTracks: [Track]

    @State private var mode: ImportMode = .track
    @State private var urlInput = ""
    @State private var playlistURLInput = ""
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var addedMessage: String?
    @State private var draft: RemoteTrackDraft?
    @State private var playlistDraft: ImportedPlaylistDraft?

    private enum ImportMode: String, CaseIterable, Identifiable {
        case track = "Single Track"
        case playlist = "Playlist / Album"
        var id: String { rawValue }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Mode", selection: $mode) {
                        ForEach(ImportMode.allCases) { item in
                            Text(item.rawValue).tag(item)
                        }
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                }

                if mode == .track {
                    singleTrackSection
                } else {
                    playlistSection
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
                } else if mode == .track, draft != nil {
                    singleTrackPreviewSection
                }

                Section {
                    Button {
                        if let appURL = URL(string: "spotify://"), UIApplication.shared.canOpenURL(appURL) {
                            openURL(appURL)
                        } else if let webURL = URL(string: "https://open.spotify.com") {
                            openURL(webURL)
                        }
                    } label: {
                        Label("Open Spotify to Copy a Link", systemImage: "arrow.up.right.square")
                    }
                } footer: {
                    Text("Import single songs, playlists, or albums into Sangeet Box. Connect Spotify to load collection track lists; playback uses Spotify's official embed or app.")
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Spotify")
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
                } else if mode == .track, draft != nil {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Add") { saveDraft() }
                            .fontWeight(.semibold)
                    }
                }
            }
        }
        .tint(theme.accentColor)
        .preferredColorScheme(theme.preferredColorScheme)
        .keyboardDoneToolbar()
    }

    // MARK: - Single Track Input

    private var singleTrackSection: some View {
        Section("Spotify Track Link or URI") {
            HStack {
                TextField("https://open.spotify.com/track/...", text: $urlInput)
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
                Task { await fetchFromSpotify() }
            } label: {
                HStack {
                    if isLoading {
                        ProgressView().padding(.trailing, 4)
                    }
                    Text(isLoading ? "Fetching..." : "Fetch Spotify Details")
                }
                .frame(maxWidth: .infinity)
            }
            .disabled(isLoading || urlInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }

    // MARK: - Playlist / Album Input

    private var playlistSection: some View {
        Section {
            NavigationLink {
                SpotifyConnectionView()
            } label: {
                Label(
                    spotifyWebAPI.isAuthorized ? "Spotify Account Connected" : "Connect Spotify for Track Lists",
                    systemImage: spotifyWebAPI.isAuthorized ? "checkmark.circle.fill" : "person.badge.key.fill"
                )
                .foregroundStyle(spotifyWebAPI.isAuthorized ? .green : TrackSource.spotify.tint)
            }

            HStack {
                TextField("https://open.spotify.com/playlist/...", text: $playlistURLInput)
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
                Task { await fetchPlaylistFromSpotify() }
            } label: {
                HStack {
                    if isLoading {
                        ProgressView().padding(.trailing, 4)
                    }
                    Text(isLoading ? "Loading Songs..." : "Load Playlist / Album")
                }
                .frame(maxWidth: .infinity)
            }
            .disabled(
                isLoading ||
                !spotifyWebAPI.isAuthorized ||
                playlistURLInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            )
        } header: {
            Text("Spotify Playlist or Album Link")
        } footer: {
            Text("Connect a Spotify account, then paste a public playlist or album link. Sangeet Box loads its tracks with Spotify's official Web API and creates a matching playlist. Spotify audio stays in the official player.")
        }
    }

    // MARK: - Previews

    private var singleTrackPreviewSection: some View {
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
                            .fill(TrackSource.spotify.tint.opacity(0.18))
                            .frame(width: 68, height: 68)
                            .overlay(
                                Image(systemName: TrackSource.spotify.systemImage)
                                    .foregroundStyle(TrackSource.spotify.tint)
                            )
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        if let label = currentDraft.entityLabel {
                            Text("Spotify \(label)")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(TrackSource.spotify.tint)
                        }
                        Text(currentDraft.title)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(2)
                    }
                }
                .padding(.vertical, 4)

                TextField("Title", text: binding(for: \.title))
                TextField("Artist", text: binding(for: \.artist))
                TextField("Album", text: binding(for: \.album))

                Button {
                    saveDraft()
                } label: {
                    Label("Add to Library", systemImage: "plus.circle.fill")
                        .fontWeight(.semibold)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(TrackSource.spotify.tint)
                .disabled(currentDraft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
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
                                .fill(TrackSource.spotify.tint.opacity(0.18))
                                .frame(width: 64, height: 64)
                                .overlay(
                                    Image(systemName: TrackSource.spotify.systemImage)
                                        .foregroundStyle(TrackSource.spotify.tint)
                                )
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            Text("\(current.items.count) track\(current.items.count == 1 ? "" : "s") loaded")
                                .font(.subheadline.weight(.semibold))
                            if current.usedPartialPublicFeed {
                                Text("Saved as a linked Spotify collection")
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
                    .tint(TrackSource.spotify.tint)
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
                                    .foregroundStyle(item.isSelected ? TrackSource.spotify.tint : .secondary)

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
                                if item.duration > 0 {
                                    Text(formatTime(item.duration))
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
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

    private func fetchFromSpotify() async {
        // Automatically route Spotify playlist/album links to the Playlist / Album importer
        if PlaylistImportService.isSpotifyCollectionURL(urlInput) {
            playlistURLInput = urlInput
            mode = .playlist
            await fetchPlaylistFromSpotify()
            return
        }

        isLoading = true
        errorMessage = nil
        addedMessage = nil
        draft = nil
        defer { isLoading = false }

        do {
            draft = try await MusicSourceService.fetchSpotifyDraft(from: urlInput)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func fetchPlaylistFromSpotify() async {
        isLoading = true
        errorMessage = nil
        addedMessage = nil
        playlistDraft = nil
        defer { isLoading = false }

        do {
            playlistDraft = try await PlaylistImportService.fetchSpotifyCollection(from: playlistURLInput)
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

    private func saveDraft() {
        guard let draft else { return }
        do {
            let added = try MusicSourceService.insertTrack(from: draft, context: context)
            addedMessage = "Added \"\(added.title)\" from Spotify."
            errorMessage = nil
            self.draft = nil
            self.urlInput = ""
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func formatTime(_ seconds: Double) -> String {
        let total = Int(max(0, seconds))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
