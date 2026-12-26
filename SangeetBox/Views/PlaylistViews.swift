import SwiftUI
import SwiftData

// MARK: - Create / Edit Playlist Sheet

struct CreateEditPlaylistView: View {
    let existingPlaylist: UserPlaylist?

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var theme: AppThemeManager
    @Query(sort: \Track.title) private var allTracks: [Track]

    @State private var name: String
    @State private var selectedTrackIDs: Set<UUID>
    @State private var searchText = ""
    @State private var saveError: String?

    init(existingPlaylist: UserPlaylist? = nil, initialTrackIDs: Set<UUID> = []) {
        self.existingPlaylist = existingPlaylist
        _name = State(initialValue: existingPlaylist?.name ?? "")
        _selectedTrackIDs = State(
            initialValue: existingPlaylist.map { Set($0.trackIDs) } ?? initialTrackIDs
        )
    }

    private var filteredTracks: [Track] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return allTracks }
        return allTracks.filter {
            $0.title.localizedCaseInsensitiveContains(query) ||
            $0.artist.localizedCaseInsensitiveContains(query) ||
            $0.album.localizedCaseInsensitiveContains(query)
        }
    }

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            List {
                Section("Playlist Name") {
                    TextField("My Playlist", text: $name)
                        .font(.body.weight(.medium))
                }

                Section {
                    if allTracks.isEmpty {
                        ContentUnavailableView(
                            "No Songs in Library",
                            systemImage: "music.note",
                            description: Text("Add songs to your library first, then pick them for this playlist.")
                        )
                        .listRowBackground(Color.clear)
                    } else if filteredTracks.isEmpty {
                        ContentUnavailableView(
                            "No Matching Songs",
                            systemImage: "magnifyingglass",
                            description: Text("No tracks match \"\(searchText)\".")
                        )
                        .listRowBackground(Color.clear)
                    } else {
                        ForEach(filteredTracks) { track in
                            let isSelected = selectedTrackIDs.contains(track.id)
                            Button {
                                if isSelected {
                                    selectedTrackIDs.remove(track.id)
                                } else {
                                    selectedTrackIDs.insert(track.id)
                                }
                            } label: {
                                HStack(spacing: 12) {
                                    ArtworkView(track: track, size: 42, cornerRadius: 8)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(track.title)
                                            .font(.subheadline.weight(.medium))
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                        Text(track.artist)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                        .font(.title3)
                                        .foregroundStyle(isSelected ? theme.accentColor : .secondary.opacity(0.6))
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                } header: {
                    HStack {
                        Text("Choose Songs from Library")
                        Spacer()
                        if !allTracks.isEmpty {
                            Text("\(selectedTrackIDs.count) selected")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(theme.baseBackground)
            .searchable(text: $searchText, prompt: "Filter songs")
            .navigationTitle(existingPlaylist == nil ? "New Playlist" : "Edit Playlist")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(existingPlaylist == nil ? "Create" : "Save") {
                        savePlaylist()
                    }
                    .fontWeight(.semibold)
                    .disabled(!canSave)
                }
            }
        }
        .tint(theme.accentColor)
        .keyboardDoneToolbar()
        .alert(
            "Couldn't Save Playlist",
            isPresented: Binding(
                get: { saveError != nil },
                set: { if !$0 { saveError = nil } }
            )
        ) {
            Button("OK", role: .cancel) { saveError = nil }
        } message: {
            Text(saveError ?? "Try again.")
        }
    }

    private func savePlaylist() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        if let existingPlaylist {
            // Preserve existing order for kept songs and append newly selected songs.
            var ordered = existingPlaylist.trackIDs.filter { selectedTrackIDs.contains($0) }
            let existingSet = Set(ordered)
            for track in allTracks where selectedTrackIDs.contains(track.id) && !existingSet.contains(track.id) {
                ordered.append(track.id)
            }
            existingPlaylist.name = trimmed
            existingPlaylist.trackIDs = ordered
            existingPlaylist.dateModified = .now
        } else {
            let ordered = allTracks.filter { selectedTrackIDs.contains($0.id) }.map(\.id)
            let playlist = UserPlaylist(name: trimmed, trackIDs: ordered)
            context.insert(playlist)
        }

        do {
            try context.save()
            dismiss()
        } catch {
            saveError = error.localizedDescription
        }
    }
}

struct PlaylistsView: View {
    @EnvironmentObject private var theme: AppThemeManager
    @Query(sort: \UserPlaylist.dateModified, order: .reverse) private var playlists: [UserPlaylist]
    @Query(sort: \Track.title) private var allTracks: [Track]

    @State private var showCreatePlaylist = false
    @State private var showQueue = false

    private var favoriteCount: Int {
        allTracks.filter(\.isFavorite).count
    }

    var body: some View {
        NavigationStack {
            List {
                Section("Your Music") {
                    NavigationLink {
                        SmartPlaylistDetailView(playlist: .favorites)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: SmartPlaylist.favorites.systemImage)
                                .font(.title3)
                                .foregroundStyle(SmartPlaylist.favorites.tint)
                                .frame(width: 44, height: 44)
                                .background(SmartPlaylist.favorites.tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 9))
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Liked Songs")
                                    .font(.body.weight(.medium))
                                    .foregroundStyle(.primary)
                                Text("\(favoriteCount) song\(favoriteCount == 1 ? "" : "s")")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                Section {
                    if playlists.isEmpty {
                        ContentUnavailableView {
                            Label("No Playlists Yet", systemImage: "music.note.list")
                        } description: {
                            Text("Create a playlist to collect and order your songs.")
                        } actions: {
                            Button("Create Playlist") {
                                showCreatePlaylist = true
                            }
                            .buttonStyle(.borderedProminent)
                        }
                        .listRowBackground(Color.clear)
                    } else {
                        ForEach(playlists) { playlist in
                            NavigationLink {
                                UserPlaylistDetailView(playlist: playlist)
                            } label: {
                                HStack(spacing: 12) {
                                    PlaylistArtworkTile(
                                        tracks: playlist.resolvedTracks(from: allTracks),
                                        size: 48,
                                        cornerRadius: 9
                                    )
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(playlist.name)
                                            .font(.body.weight(.medium))
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                        let count = playlist.resolvedTracks(from: allTracks).count
                                        Text("\(count) song\(count == 1 ? "" : "s")")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                } header: {
                    Text("Playlists")
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(theme.baseBackground)
            .navigationTitle("Playlists")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        showQueue = true
                    } label: {
                        Label("Queue", systemImage: "list.bullet")
                    }
                    .accessibilityLabel("Show queue")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showCreatePlaylist = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("Create playlist")
                }
            }
            .sheet(isPresented: $showCreatePlaylist) {
                CreateEditPlaylistView()
            }
            .sheet(isPresented: $showQueue) {
                QueueView()
            }
        }
        .tint(theme.accentColor)
    }
}

// MARK: - User Playlist Detail View

struct UserPlaylistDetailView: View {
    @Bindable var playlist: UserPlaylist

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var audio: AudioEngineManager
    @EnvironmentObject private var theme: AppThemeManager
    @EnvironmentObject private var offlineCache: OfflineCacheService
    @Query(sort: \Track.title) private var allTracks: [Track]

    @State private var showEditSheet = false
    @State private var showDeleteConfirm = false
    @State private var editingTrack: Track?
    @State private var editMode: EditMode = .inactive
    @State private var saveError: String?

    private var tracks: [Track] {
        playlist.resolvedTracks(from: allTracks)
    }

    var body: some View {
        List {
            Section {
                VStack(spacing: 14) {
                    PlaylistArtworkTile(tracks: tracks, size: 112, cornerRadius: 18)
                        .shadow(color: .black.opacity(0.35), radius: 14, y: 6)

                    VStack(spacing: 4) {
                        Text(playlist.name)
                            .font(.title2.bold())
                            .multilineTextAlignment(.center)
                        Text("\(tracks.count) song\(tracks.count == 1 ? "" : "s")")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }

                    HStack(spacing: 12) {
                        if !tracks.isEmpty {
                            Button {
                                if let first = tracks.first {
                                    audio.play(track: first, in: tracks)
                                }
                            } label: {
                                Label("Play", systemImage: "play.fill")
                                    .font(.subheadline.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)

                            Button {
                                let shuffled = tracks.shuffled()
                                if let first = shuffled.first {
                                    audio.play(track: first, in: shuffled)
                                }
                            } label: {
                                Label("Shuffle", systemImage: "shuffle")
                                    .font(.subheadline.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                        } else {
                            Button {
                                showEditSheet = true
                            } label: {
                                Label("Add Songs from Library", systemImage: "plus")
                                    .font(.subheadline.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                        }
                    }
                    .padding(.top, 4)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .listRowBackground(Color.clear)
            }

            if tracks.isEmpty {
                ContentUnavailableView(
                    "Playlist Is Empty",
                    systemImage: "music.note.list",
                    description: Text("Tap Add Songs to pick tracks from your library.")
                )
                .listRowBackground(Color.clear)
            } else {
                Section("Songs") {
                    ForEach(tracks) { track in
                        HStack(spacing: 2) {
                            Button {
                                audio.play(track: track, in: tracks)
                            } label: {
                                TrackRowView(
                                    track: track,
                                    isCurrent: audio.currentTrack?.id == track.id
                                )
                            }
                            .buttonStyle(.plain)

                            TrackFavoriteButton(track: track)

                            Menu {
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
                                    editingTrack = track
                                } label: {
                                    Label("Edit Tags", systemImage: "square.and.pencil")
                                }
                                if OfflineCacheService.isCacheableDirectAudioURL(for: track) {
                                    if offlineCache.isAudioCached(for: track) {
                                        Button(role: .destructive) {
                                            offlineCache.removeOfflineCopy(for: track)
                                        } label: {
                                            Label("Remove Offline Copy", systemImage: "icloud.slash")
                                        }
                                    } else if offlineCache.cachingTrackIDs.contains(track.id) {
                                        Button(role: .destructive) {
                                            offlineCache.removeOfflineCopy(for: track)
                                        } label: {
                                            Label("Cancel Offline Download", systemImage: "xmark.circle")
                                        }
                                    } else {
                                        Button {
                                            offlineCache.saveOfflineCopy(for: track)
                                        } label: {
                                            Label("Save for Offline", systemImage: "icloud.and.arrow.down")
                                        }
                                        .disabled(!offlineCache.isOnline)
                                    }
                                }
                                Divider()
                                Button(role: .destructive) {
                                    playlist.removeTrack(track.id)
                                    savePlaylistChanges()
                                } label: {
                                    Label("Remove from Playlist", systemImage: "minus.circle")
                                }
                            } label: {
                                Image(systemName: "ellipsis.circle")
                                    .font(.body.weight(.medium))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 36, height: 44)
                                    .contentShape(Rectangle())
                            }
                            .accessibilityLabel("Song options")
                        }
                        .contextMenu {
                            Button(role: .destructive) {
                                playlist.removeTrack(track.id)
                                savePlaylistChanges()
                            } label: {
                                Label("Remove from Playlist", systemImage: "minus.circle")
                            }
                        }
                    }
                    .onMove { source, destination in
                        var ids = tracks.map(\.id)
                        ids.move(fromOffsets: source, toOffset: destination)
                        playlist.trackIDs = ids
                        playlist.dateModified = .now
                        savePlaylistChanges()
                    }
                    .onDelete { offsets in
                        let idsToRemove = offsets.map { tracks[$0].id }
                        for id in idsToRemove {
                            playlist.removeTrack(id)
                        }
                        savePlaylistChanges()
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(theme.baseBackground)
        .environment(\.editMode, $editMode)
        .contentMargins(.bottom, audio.currentTrack == nil ? 16 : 96, for: .scrollContent)
        .navigationTitle(playlist.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if !tracks.isEmpty {
                    Button(editMode == .active ? "Done" : "Reorder") {
                        withAnimation {
                            editMode = (editMode == .active) ? .inactive : .active
                        }
                    }
                }

                Menu {
                    if !tracks.isEmpty {
                        ShareLink(
                            item: playlist.shareText(with: tracks),
                            subject: Text(playlist.name),
                            preview: SharePreview(playlist.name)
                        ) {
                            Label("Share Playlist", systemImage: "square.and.arrow.up")
                        }
                        Divider()
                    }
                    Button {
                        showEditSheet = true
                    } label: {
                        Label("Edit & Add Songs", systemImage: "pencil")
                    }
                    Divider()
                    Button(role: .destructive) {
                        showDeleteConfirm = true
                    } label: {
                        Label("Delete Playlist", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .sheet(isPresented: $showEditSheet) {
            CreateEditPlaylistView(existingPlaylist: playlist)
        }
        .sheet(item: $editingTrack) { track in
            TagEditorView(track: track)
        }
        .alert(
            "Couldn't Update Playlist",
            isPresented: Binding(
                get: { saveError != nil },
                set: { if !$0 { saveError = nil } }
            )
        ) {
            Button("OK", role: .cancel) { saveError = nil }
        } message: {
            Text(saveError ?? "Try again.")
        }
        .confirmationDialog(
            "Delete \"\(playlist.name)\"?",
            isPresented: $showDeleteConfirm,
            titleVisibility: .visible
        ) {
            Button("Delete Playlist", role: .destructive) {
                context.delete(playlist)
                try? context.save()
                dismiss()
            }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("The songs in your library will not be deleted.")
        }
    }

    private func savePlaylistChanges() {
        do {
            try context.save()
        } catch {
            saveError = error.localizedDescription
        }
    }
}

// MARK: - Add Track to Playlist Sheet

struct AddToPlaylistSheet: View {
    let track: Track

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var theme: AppThemeManager
    @Query(sort: \UserPlaylist.dateModified, order: .reverse) private var playlists: [UserPlaylist]

    @State private var showCreatePlaylist = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button {
                        showCreatePlaylist = true
                    } label: {
                        Label("New Playlist", systemImage: "plus.circle.fill")
                            .foregroundStyle(theme.accentColor)
                            .fontWeight(.semibold)
                    }
                }

                if playlists.isEmpty {
                    Section {
                        Text("No playlists yet. Create one to organize your favorite tracks.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Section("Your Playlists") {
                        ForEach(playlists) { playlist in
                            let alreadyIn = playlist.contains(trackID: track.id)
                            Button {
                                if alreadyIn {
                                    playlist.removeTrack(track.id)
                                } else {
                                    playlist.addTrack(track.id)
                                }
                                try? context.save()
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(playlist.name)
                                            .foregroundStyle(.primary)
                                        Text("\(playlist.trackIDs.count) song\(playlist.trackIDs.count == 1 ? "" : "s")")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Image(systemName: alreadyIn ? "checkmark.circle.fill" : "plus.circle")
                                        .foregroundStyle(alreadyIn ? theme.accentColor : .secondary)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(theme.baseBackground)
            .navigationTitle("Add to Playlist")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(isPresented: $showCreatePlaylist) {
                CreateEditPlaylistView(initialTrackIDs: [track.id])
            }
        }
        .tint(theme.accentColor)
        .presentationDetents([.medium, .large])
    }
}

struct BatchAddToPlaylistSheet: View {
    let tracks: [Track]

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var theme: AppThemeManager
    @Query(sort: \UserPlaylist.dateModified, order: .reverse) private var playlists: [UserPlaylist]

    @State private var selectedPlaylistID: UUID?
    @State private var showCreatePlaylist = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            List {
                if playlists.isEmpty {
                    ContentUnavailableView(
                        "No Playlists Yet",
                        systemImage: "music.note.list",
                        description: Text("Create a playlist, then add the selected songs.")
                    )
                } else {
                    Section("Choose a Playlist") {
                        ForEach(playlists) { playlist in
                            Button {
                                selectedPlaylistID = playlist.id
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(playlist.name)
                                            .foregroundStyle(.primary)
                                        Text("\(playlist.trackIDs.count) songs")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Image(systemName: selectedPlaylistID == playlist.id ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(selectedPlaylistID == playlist.id ? theme.accentColor : .secondary)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                Section {
                    Button {
                        showCreatePlaylist = true
                    } label: {
                        Label("Create Playlist", systemImage: "plus.circle")
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(theme.baseBackground)
            .navigationTitle("Add to Playlist")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Add") { addTracks() }
                        .fontWeight(.semibold)
                        .disabled(selectedPlaylistID == nil)
                }
            }
            .sheet(isPresented: $showCreatePlaylist) {
                CreateEditPlaylistView(initialTrackIDs: Set(tracks.map(\.id)))
            }
            .alert(
                "Couldn't Add Songs",
                isPresented: Binding(
                    get: { errorMessage != nil },
                    set: { if !$0 { errorMessage = nil } }
                )
            ) {
                Button("OK", role: .cancel) { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "")
            }
        }
        .tint(theme.accentColor)
    }

    private func addTracks() {
        guard let selectedPlaylistID,
              let playlist = playlists.first(where: { $0.id == selectedPlaylistID }) else {
            return
        }
        for track in tracks {
            playlist.addTrack(track.id)
        }
        do {
            try context.save()
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

struct BatchMetadataEditorView: View {
    let tracks: [Track]

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var theme: AppThemeManager

    @State private var updatesGenre = false
    @State private var updatesAlbum = false
    @State private var genre = ""
    @State private var album = ""
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("Set Genre", isOn: $updatesGenre)
                    if updatesGenre {
                        TextField("Genre (leave blank to clear)", text: $genre)
                    }

                    Toggle("Set Album", isOn: $updatesAlbum)
                    if updatesAlbum {
                        TextField("Album (leave blank to clear)", text: $album)
                    }
                } header: {
                    Text("Edit Selected Songs")
                } footer: {
                    Text("Only enabled fields will be changed for the \(tracks.count) selected songs.")
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Edit Genre / Album")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Save", action: saveChanges)
                        .fontWeight(.semibold)
                        .disabled(!updatesGenre && !updatesAlbum)
                }
            }
            .alert(
                "Couldn't Save Changes",
                isPresented: Binding(
                    get: { errorMessage != nil },
                    set: { if !$0 { errorMessage = nil } }
                )
            ) {
                Button("OK", role: .cancel) { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "")
            }
        }
        .tint(theme.accentColor)
        .keyboardDoneToolbar()
    }

    private func saveChanges() {
        if updatesGenre {
            let value = genre.trimmingCharacters(in: .whitespacesAndNewlines)
            tracks.forEach { $0.genre = value.isEmpty ? nil : value }
        }
        if updatesAlbum {
            let value = album.trimmingCharacters(in: .whitespacesAndNewlines)
            tracks.forEach { $0.album = value.isEmpty ? "Unknown Album" : value }
        }
        do {
            try context.save()
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

// MARK: - Playlist Artwork Tile

struct PlaylistArtworkTile: View {
    let tracks: [Track]
    var size: CGFloat = 120
    var cornerRadius: CGFloat = 14

    var body: some View {
        let artworkTracks = Array(tracks.prefix(4))

        Group {
            if artworkTracks.count >= 4 {
                VStack(spacing: 1) {
                    HStack(spacing: 1) {
                        FlexibleArtworkView(track: artworkTracks[0], iconSize: size * 0.16)
                        FlexibleArtworkView(track: artworkTracks[1], iconSize: size * 0.16)
                    }
                    HStack(spacing: 1) {
                        FlexibleArtworkView(track: artworkTracks[2], iconSize: size * 0.16)
                        FlexibleArtworkView(track: artworkTracks[3], iconSize: size * 0.16)
                    }
                }
            } else if let first = artworkTracks.first {
                ArtworkView(track: first, size: size, cornerRadius: cornerRadius, iconName: "music.note.list")
            } else {
                LinearGradient(
                    colors: [Color(white: 0.22), Color(white: 0.13)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .overlay(
                    Image(systemName: "music.note.list")
                        .font(.system(size: size * 0.34, weight: .semibold))
                        .foregroundStyle(.secondary)
                )
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(.white.opacity(0.08), lineWidth: 0.5)
        )
    }
}
