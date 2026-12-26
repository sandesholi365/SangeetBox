import SwiftUI
import SwiftData

struct SmartPlaylistDetailView: View {
    let playlist: SmartPlaylist

    @EnvironmentObject private var audio: AudioEngineManager
    @Query(sort: \Track.title) private var allTracks: [Track]
    @State private var editingTrack: Track?

    private var tracks: [Track] {
        playlist.tracks(from: allTracks)
    }

    var body: some View {
        List {
            Section {
                VStack(spacing: 14) {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(playlist.tint.opacity(0.18))
                        .frame(width: 84, height: 84)
                        .overlay {
                            Image(systemName: playlist.systemImage)
                                .font(.system(size: 36, weight: .semibold))
                                .foregroundStyle(playlist.tint)
                        }

                    VStack(spacing: 4) {
                        Text(playlist.title)
                            .font(.title2.bold())
                        Text("\(playlist.subtitle) • \(tracks.count) song\(tracks.count == 1 ? "" : "s")")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }

                    if !tracks.isEmpty {
                        HStack(spacing: 12) {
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
                        }
                        .padding(.top, 4)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .listRowBackground(Color.clear)
            }

            if tracks.isEmpty {
                ContentUnavailableView(
                    "No Matching Songs",
                    systemImage: playlist.systemImage,
                    description: Text("Songs that match \(playlist.title) will appear here automatically.")
                )
                .listRowBackground(Color.clear)
            } else {
                Section("Songs") {
                    ForEach(tracks) { track in
                        Button {
                            audio.play(track: track, in: tracks)
                        } label: {
                            TrackRowView(
                                track: track,
                                isCurrent: audio.currentTrack?.id == track.id,
                                showPlayCount: playlist == .mostPlayed
                            )
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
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
                            Divider()
                            Button {
                                editingTrack = track
                            } label: {
                                Label("Edit Tags", systemImage: "square.and.pencil")
                            }
                        }
                    }
                }
            }
        }
        .contentMargins(.bottom, audio.currentTrack == nil ? 16 : 96, for: .scrollContent)
        .navigationTitle(playlist.title)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editingTrack) { track in
            TagEditorView(track: track)
        }
    }
}

struct CreateSmartPlaylistView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var theme: AppThemeManager

    @State private var name = ""
    @State private var matchMode: SmartPlaylistMatchMode = .all
    @State private var rules = [SmartPlaylistRule(field: .rating, operation: .atLeast, value: "4")]
    @State private var errorMessage: String?

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            !rules.isEmpty &&
            rules.allSatisfy(\.isValid)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Playlist") {
                    TextField("Playlist name", text: $name)
                    Picker("Rule matching", selection: $matchMode) {
                        ForEach(SmartPlaylistMatchMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                }

                ForEach(rules.indices, id: \.self) { index in
                    Section("Rule \(index + 1)") {
                        Picker("Field", selection: $rules[index].field) {
                            ForEach(SmartPlaylistRuleField.allCases) { field in
                                Text(field.title).tag(field)
                            }
                        }
                        .onChange(of: rules[index].field) { _, field in
                            rules[index].operation = field.operations[0]
                            rules[index].value = field.defaultValue
                        }

                        Picker("Condition", selection: $rules[index].operation) {
                            ForEach(rules[index].field.operations) { operation in
                                Text(operation.title).tag(operation)
                            }
                        }

                        ruleValueEditor(at: index)

                        if rules.count > 1 {
                            Button("Remove Rule", role: .destructive) {
                                rules.remove(at: index)
                            }
                        }
                    }
                }

                Section {
                    Button {
                        rules.append(SmartPlaylistRule(field: .genre, operation: .contains))
                    } label: {
                        Label("Add Rule", systemImage: "plus.circle")
                    }
                } footer: {
                    Text("Rules are evaluated against your local SwiftData library. No network connection is required.")
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Create Smart Playlist")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Create", action: savePlaylist)
                        .fontWeight(.semibold)
                        .disabled(!canSave)
                }
            }
            .alert(
                "Couldn't Create Playlist",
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

    @ViewBuilder
    private func ruleValueEditor(at index: Int) -> some View {
        let rule = rules[index]
        switch rule.field {
        case .source:
            Picker("Source", selection: $rules[index].value) {
                ForEach(TrackSource.allCases) { source in
                    Text(source.displayName).tag(source.rawValue)
                }
            }
        case .dateAdded where rule.operation != .withinLastDays:
            DatePicker("Date", selection: $rules[index].dateValue, displayedComponents: .date)
        default:
            TextField(rule.field == .dateAdded ? "Number of days" : "Value", text: $rules[index].value)
                .keyboardType(rule.field == .genre ? .default : .numberPad)
        }
    }

    private func savePlaylist() {
        let playlist = CustomSmartPlaylist(
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            matchAll: matchMode == .all
        )
        do {
            try playlist.setRules(rules)
            context.insert(playlist)
            try context.save()
            dismiss()
        } catch {
            context.delete(playlist)
            errorMessage = error.localizedDescription
        }
    }
}

struct CustomSmartPlaylistDetailView: View {
    let playlist: CustomSmartPlaylist

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var audio: AudioEngineManager
    @EnvironmentObject private var theme: AppThemeManager
    @Query(sort: \Track.title) private var allTracks: [Track]

    @State private var editingTrack: Track?
    @State private var confirmDelete = false
    @State private var errorMessage: String?

    private var tracks: [Track] {
        playlist.tracks(from: allTracks)
    }

    var body: some View {
        List {
            Section {
                VStack(spacing: 14) {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(theme.accentColor.opacity(0.16))
                        .frame(width: 84, height: 84)
                        .overlay {
                            Image(systemName: "list.star")
                                .font(.system(size: 36, weight: .semibold))
                                .foregroundStyle(theme.accentColor)
                        }

                    VStack(spacing: 4) {
                        Text(playlist.name)
                            .font(.title2.bold())
                        Text("\(playlist.matchAll ? "Match ALL" : "Match ANY") • \(playlist.rules.count) rule\(playlist.rules.count == 1 ? "" : "s") • \(tracks.count) song\(tracks.count == 1 ? "" : "s")")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }

                    if !tracks.isEmpty {
                        HStack(spacing: 12) {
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
                                let shuffled = tracks.shuffled()
                                if let first = shuffled.first {
                                    audio.play(track: first, in: shuffled)
                                }
                            } label: {
                                Label("Shuffle", systemImage: "shuffle")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .listRowBackground(Color.clear)
            }

            if tracks.isEmpty {
                ContentUnavailableView(
                    "No Matching Songs",
                    systemImage: "list.star",
                    description: Text("Songs that match these rules will appear here automatically.")
                )
                .listRowBackground(Color.clear)
            } else {
                Section("Songs") {
                    ForEach(tracks) { track in
                        Button {
                            audio.play(track: track, in: tracks)
                        } label: {
                            TrackRowView(track: track, isCurrent: audio.currentTrack?.id == track.id)
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button {
                                audio.enqueueNext(track)
                            } label: {
                                Label("Play Next", systemImage: "text.insert")
                            }
                            Button {
                                editingTrack = track
                            } label: {
                                Label("Edit Tags", systemImage: "square.and.pencil")
                            }
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(theme.baseBackground)
        .contentMargins(.bottom, audio.currentTrack == nil ? 16 : 96, for: .scrollContent)
        .navigationTitle(playlist.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(role: .destructive) {
                    confirmDelete = true
                } label: {
                    Image(systemName: "trash")
                }
                .accessibilityLabel("Delete Smart Playlist")
            }
        }
        .sheet(item: $editingTrack) { track in
            TagEditorView(track: track)
        }
        .confirmationDialog("Delete \"\(playlist.name)\"?", isPresented: $confirmDelete) {
            Button("Delete Smart Playlist", role: .destructive, action: deletePlaylist)
            Button("Cancel", role: .cancel) { }
        }
        .alert(
            "Couldn't Delete Playlist",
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

    private func deletePlaylist() {
        context.delete(playlist)
        do {
            try context.save()
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
