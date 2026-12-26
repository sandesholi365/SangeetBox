import SwiftUI
import SwiftData
import UniformTypeIdentifiers

private struct LibraryAlphabetTarget: Identifiable {
    let letter: String
    let trackID: UUID

    var id: String { letter }
}

struct LibraryView: View {
    var onSearchRequested: () -> Void = { }

    @Environment(\.modelContext) private var context
    @EnvironmentObject private var audio: AudioEngineManager
    @EnvironmentObject private var offlineCache: OfflineCacheService
    @EnvironmentObject private var theme: AppThemeManager
    @Query(sort: \Track.title) private var tracks: [Track]

    @AppStorage("library.sortOption") private var sortOptionRaw = LibrarySortOption.title.rawValue
    @AppStorage("library.sortAscending") private var sortAscending = true
    @AppStorage("library.viewMode") private var viewModeRaw = LibraryViewMode.list.rawValue

    @State private var searchText = ""
    @State private var isSearchPresented = false
    @FocusState private var searchFieldFocused: Bool
    @State private var sourceFilter: LibrarySourceFilter = .all
    @State private var topRatedOnly = false
    @State private var unplayedOnly = false

    @State private var showImporter = false
    @State private var showYouTubeImporter = false
    @State private var showDuplicateReview = false
    @State private var isSelectingTracks = false
    @State private var selectedTrackIDs: Set<UUID> = []
    @State private var showBatchPlaylistSheet = false
    @State private var showBatchMetadataSheet = false
    @State private var showBatchDeleteConfirm = false
    @State private var batchActionError: String?
    @State private var editingTrack: Track?
    @State private var renameTrack: Track?
    @State private var playlistTrack: Track?
    @State private var trackPendingDeletion: Track?
    @State private var importSummary: LocalAudioImportSummary?

    private var sortOption: LibrarySortOption {
        get { LibrarySortOption(rawValue: sortOptionRaw) ?? .title }
        nonmutating set { sortOptionRaw = newValue.rawValue }
    }

    private var viewMode: LibraryViewMode {
        get { LibraryViewMode(rawValue: viewModeRaw) ?? .list }
        nonmutating set { viewModeRaw = newValue.rawValue }
    }

    private var hasActiveFilters: Bool {
        sourceFilter != .all || topRatedOnly || unplayedOnly
    }

    private var displayedTracks: [Track] {
        LibraryFilterEngine.apply(
            to: tracks,
            searchText: searchText,
            sourceFilter: sourceFilter,
            sortOption: sortOption,
            ascending: sortAscending,
            topRatedOnly: topRatedOnly,
            unplayedOnly: unplayedOnly
        )
    }

    private var selectedTracks: [Track] {
        tracks.filter { selectedTrackIDs.contains($0.id) }
    }

    private let gridColumns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12)
    ]

    var body: some View {
        let visibleTracks = displayedTracks
        let alphabetTargets = viewMode == .list && sortOption == .title
            ? alphabetIndexTargets(in: visibleTracks)
            : []

        return NavigationStack {
            ScrollViewReader { scrollProxy in
                List {
                    if hasActiveFilters && !tracks.isEmpty {
                        Section {
                            activeFiltersBar
                                .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
                                .listRowBackground(Color.clear)
                                .listRowSeparator(.hidden)
                        }
                    }

                    Section {
                        if tracks.isEmpty && searchText.isEmpty && !hasActiveFilters {
                            EmptyLibrarySourceView(
                                onAddFromDevice: { showImporter = true },
                                onSearchYouTube: onSearchRequested,
                                onRescanFiles: {
                                    Task { await LibraryImporter.scanDocumentsFolder(context: context) }
                                }
                            )
                            .listRowInsets(EdgeInsets())
                            .listRowBackground(Color.clear)
                        } else if visibleTracks.isEmpty {
                            emptyFilteredView
                                .listRowBackground(Color.clear)
                                .listRowSeparator(.hidden)
                        } else {
                            libraryPlaybackActions(for: visibleTracks)
                                .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                                .listRowBackground(Color.clear)
                                .listRowSeparator(.hidden)

                            switch viewMode {
                            case .list:
                                listTracksContent(tracks: visibleTracks, letterTargets: alphabetTargets)
                            case .grid:
                                gridTracksContent(for: visibleTracks)
                            case .card:
                                cardTracksContent(for: visibleTracks)
                            }
                        }
                    } header: {
                        if !tracks.isEmpty {
                            songsHeader(trackCount: visibleTracks.count)
                        }
                    }

                }
                .scrollDismissesKeyboard(.interactively)
                .safeAreaInset(edge: .trailing, spacing: 0) {
                    if viewMode == .list,
                       sortOption == .title,
                       !visibleTracks.isEmpty {
                        alphabetJumpIndex(targets: alphabetTargets, proxy: scrollProxy)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background {
                theme.baseBackground
                    .contentShape(Rectangle())
                    .onTapGesture {
                        searchFieldFocused = false
                        isSearchPresented = false
                    }
            }
            .contentMargins(.bottom, audio.currentTrack == nil ? 16 : 96, for: .scrollContent)
            .navigationTitle("Library")
            .searchable(
                text: $searchText,
                isPresented: $isSearchPresented,
                placement: .navigationBarDrawer(displayMode: .automatic),
                prompt: "Search library"
            )
            .searchFocusedCompat($searchFieldFocused)
            .onSubmit(of: .search) {
                searchFieldFocused = false
                isSearchPresented = false
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            isSearchPresented = true
                        }
                    } label: {
                        Image(systemName: isSearchPresented || !searchText.isEmpty ? "magnifyingglass.circle.fill" : "magnifyingglass")
                    }
                    .accessibilityLabel("Search library")
                }

                ToolbarItemGroup(placement: .topBarTrailing) {
                    if searchFieldFocused || isSearchPresented || !searchText.isEmpty {
                        Button("Cancel") {
                            searchText = ""
                            searchFieldFocused = false
                            isSearchPresented = false
                        }
                    } else if isSelectingTracks {
                        Button("Done") {
                            isSelectingTracks = false
                            selectedTrackIDs.removeAll()
                        }
                        if !selectedTrackIDs.isEmpty {
                            batchActionsMenu
                        }
                    } else {
                        filterAndSortMenu
                        viewModeMenu
                        Button("Select") {
                            isSelectingTracks = true
                            selectedTrackIDs.removeAll()
                        }
                        .disabled(tracks.isEmpty)
                        Menu {
                            Button {
                                showImporter = true
                            } label: {
                                Label("Import Audio Files", systemImage: "doc.badge.plus")
                            }
                            Button {
                                showYouTubeImporter = true
                            } label: {
                                Label("Paste a YouTube Link", systemImage: "link")
                            }
                            Button {
                                Task { await LibraryImporter.scanDocumentsFolder(context: context) }
                            } label: {
                                Label("Scan Files Folder", systemImage: "arrow.clockwise")
                            }
                        } label: {
                            Image(systemName: "plus")
                        }
                        .accessibilityLabel("Add music")
                    }
                }

            }
            .sheet(isPresented: $showYouTubeImporter) {
                YouTubeMusicImportView(linkOnly: true)
            }
            .sheet(isPresented: $showDuplicateReview) {
                DuplicateReviewView()
            }
            .sheet(isPresented: $showBatchPlaylistSheet) {
                BatchAddToPlaylistSheet(tracks: selectedTracks)
            }
            .sheet(isPresented: $showBatchMetadataSheet) {
                BatchMetadataEditorView(tracks: selectedTracks)
            }
            .fileImporter(
                isPresented: $showImporter,
                allowedContentTypes: [.audio],
                allowsMultipleSelection: true
            ) { result in
                if case .success(let urls) = result {
                    Task {
                        importSummary = await LibraryImporter.importFiles(from: urls, context: context)
                    }
                }
            }
            .sheet(item: $editingTrack) { track in
                TagEditorView(track: track)
            }
            .sheet(item: $renameTrack) { track in
                TrackRenameView(track: track)
            }
            .sheet(item: $playlistTrack) { track in
                AddToPlaylistSheet(track: track)
            }
            .confirmationDialog(
                "Delete \"\(trackPendingDeletion?.title ?? "song")\"?",
                isPresented: Binding(
                    get: { trackPendingDeletion != nil },
                    set: { if !$0 { trackPendingDeletion = nil } }
                ),
                titleVisibility: .visible
            ) {
                Button("Delete Song", role: .destructive) {
                    if let trackPendingDeletion {
                        deleteTrack(trackPendingDeletion)
                    }
                    trackPendingDeletion = nil
                }
                Button("Cancel", role: .cancel) {
                    trackPendingDeletion = nil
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
            .confirmationDialog(
                "Delete \(selectedTracks.count) selected song\(selectedTracks.count == 1 ? "" : "s")?",
                isPresented: $showBatchDeleteConfirm,
                titleVisibility: .visible
            ) {
                Button("Delete Songs", role: .destructive) {
                    deleteSelectedTracks()
                }
                Button("Cancel", role: .cancel) { }
            } message: {
                Text("This removes the selected tracks and their imported local files from Sangeet Box.")
            }
            .alert(
                "Couldn't Update Library",
                isPresented: Binding(
                    get: { batchActionError != nil },
                    set: { if !$0 { batchActionError = nil } }
                )
            ) {
                Button("OK", role: .cancel) { batchActionError = nil }
            } message: {
                Text(batchActionError ?? "")
            }
        }
        .keyboardDoneToolbar()
    }

    // MARK: - Toolbar Menus

    private var batchActionsMenu: some View {
        Menu {
            Button {
                showBatchPlaylistSheet = true
            } label: {
                Label("Add to Playlist", systemImage: "text.badge.plus")
            }

            Menu {
                ForEach(1...5, id: \.self) { rating in
                    Button {
                        setSelectedTracksRating(rating)
                    } label: {
                        Label("\(rating) Star\(rating == 1 ? "" : "s")", systemImage: "star.fill")
                    }
                }
                Button("Clear Rating", systemImage: "star.slash") {
                    setSelectedTracksRating(0)
                }
            } label: {
                Label("Set Rating", systemImage: "star")
            }

            Button {
                showBatchMetadataSheet = true
            } label: {
                Label("Edit Genre / Album", systemImage: "tag")
            }

            Button(role: .destructive) {
                showBatchDeleteConfirm = true
            } label: {
                Label("Delete Selected", systemImage: "trash")
            }
        } label: {
            Label("\(selectedTrackIDs.count)", systemImage: "checkmark.circle.fill")
        }
        .accessibilityLabel("Batch actions for \(selectedTrackIDs.count) songs")
    }

    private var filterAndSortMenu: some View {
        Menu {
            Section("Sort By") {
                ForEach(LibrarySortOption.allCases) { option in
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            if sortOption == option {
                                sortAscending.toggle()
                            } else {
                                sortOption = option
                                sortAscending = option.defaultAscending
                            }
                        }
                    } label: {
                        if sortOption == option {
                            Label(
                                "\(option.displayName) (\(sortAscending ? "↑" : "↓"))",
                                systemImage: "checkmark"
                            )
                        } else {
                            Label(option.displayName, systemImage: option.systemImage)
                        }
                    }
                }
            }

            Section("Order") {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        sortAscending = true
                    }
                } label: {
                    Label("Ascending", systemImage: sortAscending ? "checkmark" : "arrow.up")
                }
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        sortAscending = false
                    }
                } label: {
                    Label("Descending", systemImage: !sortAscending ? "checkmark" : "arrow.down")
                }
            }

            Section("Source") {
                Picker("Source", selection: $sourceFilter) {
                    ForEach(LibrarySourceFilter.allCases) { filter in
                        Label(filter.displayName, systemImage: filter.systemImage)
                            .tag(filter)
                    }
                }
            }

            Section("Quick Filters") {
                Toggle(isOn: $topRatedOnly) {
                    Label("4+ Stars Only", systemImage: "star.fill")
                }
                Toggle(isOn: $unplayedOnly) {
                    Label("Unplayed Only", systemImage: "sparkles")
                }
            }

            Section("Library Tools") {
                Button {
                    showDuplicateReview = true
                } label: {
                    Label("Review Exact Duplicates", systemImage: "doc.on.doc")
                }
            }

            if hasActiveFilters {
                Section {
                    Button(role: .destructive) {
                        resetFilters()
                    } label: {
                        Label("Clear All Filters", systemImage: "xmark.circle")
                    }
                }
            }
        } label: {
            Image(systemName: hasActiveFilters ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                .symbolRenderingMode(.hierarchical)
        }
        .accessibilityLabel("Sort and filter")
    }

    private var viewModeMenu: some View {
        Menu {
            Picker("View Mode", selection: Binding(
                get: { viewMode },
                set: { newMode in
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                        viewMode = newMode
                    }
                }
            )) {
                ForEach(LibraryViewMode.allCases) { mode in
                    Label(mode.displayName, systemImage: mode.systemImage)
                        .tag(mode)
                }
            }
        } label: {
            Image(systemName: viewMode.systemImage)
        }
        .accessibilityLabel("Change view layout")
    }

    // MARK: - Headers & Chips

    private func songsHeader(trackCount: Int) -> some View {
        HStack(spacing: 6) {
            Text("Songs")
            Text("\(trackCount)")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
            Spacer()
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    sortAscending.toggle()
                }
            } label: {
                HStack(spacing: 3) {
                    Text(sortOption.displayName)
                    Image(systemName: sortAscending ? "arrow.up" : "arrow.down")
                }
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
                .textCase(nil)
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder
    private func libraryPlaybackActions(for tracks: [Track]) -> some View {
        if isSelectingTracks {
            HStack {
                Label("\(selectedTrackIDs.count) selected", systemImage: "checkmark.circle")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Select Visible") {
                    selectedTrackIDs.formUnion(tracks.map(\.id))
                }
                .font(.caption.weight(.semibold))
                Button("Clear") {
                    selectedTrackIDs.removeAll()
                }
                .font(.caption.weight(.semibold))
                .disabled(selectedTrackIDs.isEmpty)
            }
            .frame(maxWidth: .infinity)
        } else {
            HStack(spacing: 10) {
                Button {
                    if let first = tracks.first {
                        audio.play(track: first, in: tracks)
                    }
                } label: {
                    Label("Play", systemImage: "play.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)

                Button {
                    let shuffledTracks = tracks.shuffled()
                    if let first = shuffledTracks.first {
                        audio.play(track: first, in: shuffledTracks)
                    }
                } label: {
                    Label("Shuffle", systemImage: "shuffle")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
            .frame(maxWidth: .infinity)
        }
    }

    private func alphabetIndexTargets(in tracks: [Track]) -> [LibraryAlphabetTarget] {
        var targets: [LibraryAlphabetTarget] = []
        var seenLetters = Set<String>()

        for track in tracks {
            let letter = alphabetLetter(for: track)
            guard seenLetters.insert(letter).inserted else { continue }
            targets.append(LibraryAlphabetTarget(letter: letter, trackID: track.id))
        }

        return targets
    }

    private func alphabetLetter(for track: Track) -> String {
        guard let first = track.title.trimmingCharacters(in: .whitespacesAndNewlines).first else {
            return "#"
        }
        let letter = String(first).uppercased()
        guard letter.count == 1,
              let scalar = letter.unicodeScalars.first,
              (65...90).contains(scalar.value) else {
            return "#"
        }
        return letter
    }

    private func alphabetJumpIndex(
        targets: [LibraryAlphabetTarget],
        proxy: ScrollViewProxy
    ) -> some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 1) {
                ForEach(targets) { target in
                    Button {
                        withAnimation(.easeInOut(duration: 0.15)) {
                            proxy.scrollTo(target.trackID, anchor: .top)
                        }
                    } label: {
                        Text(target.letter)
                            .font(.system(size: 10, weight: .semibold))
                            .frame(width: 20, height: 18)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Jump to \(target.letter)")
                }
            }
            .padding(.vertical, 5)
        }
        .frame(width: 24)
        .frame(maxHeight: .infinity)
        .background(.ultraThinMaterial, in: Capsule())
        .padding(.trailing, 4)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Alphabetical song index")
    }

    private var activeFiltersBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if sourceFilter != .all {
                    filterChip(title: sourceFilter.shortLabel, icon: sourceFilter.systemImage) {
                        sourceFilter = .all
                    }
                }
                if topRatedOnly {
                    filterChip(title: "4+ Stars", icon: "star.fill") {
                        topRatedOnly = false
                    }
                }
                if unplayedOnly {
                    filterChip(title: "Unplayed", icon: "sparkles") {
                        unplayedOnly = false
                    }
                }
                Button("Reset") {
                    resetFilters()
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(Color.accentColor)
                .padding(.horizontal, 4)
            }
            .padding(.vertical, 2)
        }
    }

    private func filterChip(title: String, icon: String, onRemove: @escaping () -> Void) -> some View {
        Button {
            withAnimation(.easeInOut(duration: 0.2)) {
                onRemove()
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.caption2)
                Text(title)
                    .font(.caption.weight(.medium))
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .foregroundStyle(.primary)
            .background(Color.accentColor.opacity(0.18), in: Capsule())
            .overlay(Capsule().strokeBorder(Color.accentColor.opacity(0.45), lineWidth: 0.5))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Track Layouts

    @ViewBuilder
    private func listTracksContent(
        tracks visibleTracks: [Track],
        letterTargets: [LibraryAlphabetTarget]
    ) -> some View {
        let letterTrackIDs = Set(letterTargets.map(\.trackID))
        ForEach(visibleTracks) { track in
            VStack(alignment: .leading, spacing: 0) {
                if letterTrackIDs.contains(track.id) {
                    Text(alphabetLetter(for: track))
                        .font(.headline.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.top, 12)
                        .padding(.bottom, 4)
                }

                HStack(spacing: 2) {
                    Button {
                        handleTrackTap(track, queue: visibleTracks)
                    } label: {
                        TrackRowView(
                            track: track,
                            isCurrent: audio.currentTrack?.id == track.id,
                            showPlayCount: sortOption == .playCount
                        )
                    }
                    .buttonStyle(.plain)

                    if isSelectingTracks {
                        Image(systemName: selectedTrackIDs.contains(track.id) ? "checkmark.circle.fill" : "circle")
                            .font(.title3)
                            .foregroundStyle(selectedTrackIDs.contains(track.id) ? theme.accentColor : .secondary)
                            .frame(width: 36, height: 44)
                            .accessibilityHidden(true)
                    } else {
                        TrackFavoriteButton(track: track)

                        Button {
                            playlistTrack = track
                        } label: {
                            Image(systemName: "plus")
                                .font(.body.weight(.medium))
                                .foregroundStyle(theme.accentColor)
                                .frame(width: 32, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Add \(track.title) to playlist")

                        Menu {
                            trackContextMenu(track)
                        } label: {
                            Image(systemName: "ellipsis.circle")
                                .font(.body.weight(.medium))
                                .foregroundStyle(.secondary)
                                .frame(width: 36, height: 44)
                                .contentShape(Rectangle())
                        }
                        .menuStyle(.borderlessButton)
                        .accessibilityLabel("Song options")
                    }
                }
                .contentShape(Rectangle())
            }
            .id(track.id)
            .swipeActions(edge: .leading, allowsFullSwipe: false) {
                if !isSelectingTracks {
                    Button {
                        editingTrack = track
                    } label: {
                        Label("Tags", systemImage: "square.and.pencil")
                    }
                    .tint(.indigo)

                    Button {
                        audio.enqueueNext(track)
                    } label: {
                        Label("Next", systemImage: "text.insert")
                    }
                    .tint(.orange)
                }
            }
            .contextMenu {
                trackContextMenu(track)
            }
        }
        .onDelete(perform: deleteTracks)
    }

    @ViewBuilder
    private func gridTracksContent(for visibleTracks: [Track]) -> some View {
        LazyVGrid(columns: gridColumns, spacing: 14) {
            ForEach(visibleTracks) { track in
                let isCurrent = audio.currentTrack?.id == track.id
                VStack(alignment: .leading, spacing: 8) {
                    ZStack {
                        Button {
                            handleTrackTap(track, queue: visibleTracks)
                        } label: {
                            FlexibleArtworkView(track: track, iconSize: 34)
                                .aspectRatio(1, contentMode: .fit)
                                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .strokeBorder(isCurrent ? Color.accentColor : .white.opacity(0.08), lineWidth: isCurrent ? 2 : 0.5)
                                )
                        }
                        .buttonStyle(.plain)

                        if track.source != .local {
                            Image(systemName: track.source.systemImage)
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(.white)
                                .padding(6)
                                .background(track.source.tint.opacity(0.9), in: Circle())
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                                .padding(8)
                                .allowsHitTesting(false)
                        }

                        if isSelectingTracks {
                            Image(systemName: selectedTrackIDs.contains(track.id) ? "checkmark.circle.fill" : "circle")
                                .font(.title2)
                                .foregroundStyle(selectedTrackIDs.contains(track.id) ? theme.accentColor : .secondary)
                                .padding(7)
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                                .allowsHitTesting(false)
                        } else {
                            TrackFavoriteButton(track: track)
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                                .padding(2)
                        }
                    }

                    Button {
                        handleTrackTap(track, queue: visibleTracks)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(track.title)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(isCurrent ? Color.accentColor : .primary)
                                .lineLimit(1)

                            HStack(spacing: 4) {
                                Text(track.artist)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                Spacer(minLength: 4)
                                if track.rating > 0 {
                                    Label("\(track.rating)", systemImage: "star.fill")
                                        .font(.caption2)
                                        .foregroundStyle(.yellow)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                }
                .padding(10)
                .background(theme.surfaceBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .contextMenu {
                    trackContextMenu(track)
                }
            }
        }
        .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
    }

    @ViewBuilder
    private func cardTracksContent(for visibleTracks: [Track]) -> some View {
        ForEach(visibleTracks) { track in
            let isCurrent = audio.currentTrack?.id == track.id
            VStack(alignment: .leading, spacing: 12) {
                ZStack(alignment: .topTrailing) {
                    Button {
                        handleTrackTap(track, queue: visibleTracks)
                    } label: {
                        FlexibleArtworkView(track: track, iconSize: 42)
                            .frame(maxWidth: .infinity)
                            .frame(height: 170)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.plain)

                    Text(track.source.badgeLabel)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(track.source.tint.opacity(0.88), in: Capsule())
                        .padding(10)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                        .allowsHitTesting(false)

                    if isSelectingTracks {
                        Image(systemName: selectedTrackIDs.contains(track.id) ? "checkmark.circle.fill" : "circle")
                            .font(.title2)
                            .foregroundStyle(selectedTrackIDs.contains(track.id) ? theme.accentColor : .secondary)
                            .padding(8)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                            .allowsHitTesting(false)
                    } else {
                        TrackFavoriteButton(track: track)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                            .padding(4)
                    }
                }

                Button {
                    handleTrackTap(track, queue: visibleTracks)
                } label: {
                    HStack(alignment: .center, spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(track.title)
                                .font(.headline)
                                .foregroundStyle(isCurrent ? Color.accentColor : .primary)
                                .lineLimit(1)

                            Text("\(track.artist) • \(track.album)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)

                            HStack(spacing: 10) {
                                if track.rating > 0 {
                                    Label("\(track.rating)", systemImage: "star.fill")
                                        .font(.caption2.weight(.medium))
                                        .foregroundStyle(.yellow)
                                }
                                if track.playCount > 0 {
                                    Label("\(track.playCount)", systemImage: "flame.fill")
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.orange)
                                }
                                if track.duration > 0 {
                                    Text(formatDuration(track.duration))
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }

                        Spacer(minLength: 8)

                        Image(systemName: isCurrent && audio.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                            .font(.system(size: 38))
                            .foregroundStyle(isCurrent ? Color.accentColor : .primary)
                    }
                    .padding(.horizontal, 4)
                }
                .buttonStyle(.plain)
            }
            .padding(12)
            .background(theme.surfaceBackground, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(
                        isCurrent
                            ? Color.accentColor.opacity(0.8)
                            : (theme.isLightAppearance ? Color.black.opacity(0.06) : Color.white.opacity(0.06)),
                        lineWidth: isCurrent ? 1.5 : 0.5
                    )
            )
            .contextMenu {
                trackContextMenu(track)
            }
            .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
        }
    }

    // MARK: - Helpers

    private var emptyFilteredView: some View {
        ContentUnavailableView {
            Label("No Matching Library Songs", systemImage: "line.3.horizontal.decrease.circle")
        } description: {
            if !searchText.isEmpty && hasActiveFilters {
                Text("No library tracks match \"\(searchText)\" with your active filters.")
            } else if !searchText.isEmpty {
                Text("No library tracks match \"\(searchText)\".")
            } else {
                Text("No tracks match your active filters.")
            }
        } actions: {
            Button("Clear Search & Filters") {
                searchText = ""
                resetFilters()
            }
            .buttonStyle(.borderedProminent)
        }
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
        Button {
            renameTrack = track
        } label: {
            Label("Rename", systemImage: "pencil")
        }
        Button {
            editingTrack = track
        } label: {
            Label("Edit Tags", systemImage: "square.and.pencil")
        }
        Divider()
        Button(role: .destructive) {
            trackPendingDeletion = track
        } label: {
            Label("Delete", systemImage: "trash")
        }
    }

    private func resetFilters() {
        withAnimation(.easeInOut(duration: 0.2)) {
            sourceFilter = .all
            topRatedOnly = false
            unplayedOnly = false
        }
    }

    private func deleteTracks(at offsets: IndexSet) {
        let toDelete = offsets.map { displayedTracks[$0] }
        for track in toDelete {
            deleteTrack(track)
        }
    }

    private func deleteTrack(_ track: Track) {
        offlineCache.deleteTrackPermanently(
            track,
            remainingTracks: tracks,
            audio: audio,
            context: context
        )
    }

    private func handleTrackTap(_ track: Track, queue: [Track]) {
        guard isSelectingTracks else {
            audio.play(track: track, in: queue)
            return
        }

        if selectedTrackIDs.contains(track.id) {
            selectedTrackIDs.remove(track.id)
        } else {
            selectedTrackIDs.insert(track.id)
        }
    }

    private func setSelectedTracksRating(_ rating: Int) {
        for track in selectedTracks {
            track.rating = rating
            audio.refreshNowPlayingIfNeeded(for: track)
        }
        do {
            try context.save()
        } catch {
            batchActionError = error.localizedDescription
        }
    }

    private func deleteSelectedTracks() {
        let tracksToDelete = selectedTracks
        for track in tracksToDelete {
            deleteTrack(track)
        }
        selectedTrackIDs.removeAll()
        isSelectingTracks = false
    }

    private func formatDuration(_ seconds: Double) -> String {
        let total = Int(max(0, seconds))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

private extension View {
    @ViewBuilder
    func searchFocusedCompat(_ focused: FocusState<Bool>.Binding) -> some View {
        if #available(iOS 18.0, *) {
            searchFocused(focused)
        } else {
            self
        }
    }
}
