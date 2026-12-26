import SwiftUI
import SwiftData

private struct DuplicateReviewGroup: Identifiable {
    let id: UUID
    let trackIDs: [UUID]
}

private struct DuplicateReviewGroupDisplay: Identifiable {
    let group: DuplicateReviewGroup
    let tracks: [Track]

    var id: UUID { group.id }
}

struct DuplicateReviewView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @EnvironmentObject private var audio: AudioEngineManager
    @EnvironmentObject private var offlineCache: OfflineCacheService
    @EnvironmentObject private var theme: AppThemeManager
    @Query(sort: \Track.title) private var libraryTracks: [Track]
    @Query private var playlists: [UserPlaylist]

    @State private var duplicateGroups: [DuplicateReviewGroup] = []
    @State private var tracksByID: [UUID: Track] = [:]
    @State private var keepTrackIDs: [UUID: UUID] = [:]
    @State private var scanFailureMessages: [String] = []
    @State private var scannedFileCount = 0
    @State private var isScanning = false
    @State private var hasScanned = false
    @State private var message: String?
    @State private var groupPendingRemoval: DuplicateReviewGroup?
    @State private var keepTrackPendingRemoval: UUID?
    @State private var rescanTask: Task<Void, Never>?

    private var visibleGroups: [DuplicateReviewGroupDisplay] {
        return duplicateGroups.compactMap { group in
            let tracks = group.trackIDs.compactMap { tracksByID[$0] }
            guard tracks.count > 1 else { return nil }
            return DuplicateReviewGroupDisplay(group: group, tracks: tracks)
        }
        .sorted {
            ($0.tracks.first?.title ?? "").localizedStandardCompare($1.tracks.first?.title ?? "") == .orderedAscending
        }
    }

    private var pendingRemovalCount: Int {
        max(0, (groupPendingRemoval?.trackIDs.count ?? 0) - 1)
    }

    var body: some View {
        NavigationStack {
            Group {
                if isScanning {
                    ProgressView("Checking local audio files...")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if !hasScanned {
                    ContentUnavailableView(
                        "Review Exact Duplicates",
                        systemImage: "doc.on.doc",
                        description: Text("Sangeet Box compares SHA-256 hashes of local audio files. Streaming links aren't downloaded or compared.")
                    )
                } else if scannedFileCount == 0 {
                    ContentUnavailableView(
                        "No Local Audio Files",
                        systemImage: "internaldrive",
                        description: Text("Import local audio files to check for byte-identical copies.")
                    )
                } else if visibleGroups.isEmpty && scanFailureMessages.isEmpty {
                    ContentUnavailableView(
                        "No Exact Duplicates",
                        systemImage: "checkmark.circle",
                        description: Text("Checked \(scannedFileCount) local audio file\(scannedFileCount == 1 ? "" : "s").")
                    )
                } else {
                    duplicateList
                }
            }
            .background(theme.baseBackground)
            .navigationTitle("Duplicate Review")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Done") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        rescanTask?.cancel()
                        rescanTask = Task { await scanLibrary() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .disabled(isScanning)
                    .accessibilityLabel("Scan library again")
                }
            }
            .task {
                await scanLibrary()
            }
            .onDisappear {
                rescanTask?.cancel()
            }
            .alert(
                "Duplicate Review",
                isPresented: Binding(
                    get: { message != nil },
                    set: { if !$0 { message = nil } }
                )
            ) {
                Button("OK", role: .cancel) { message = nil }
            } message: {
                Text(message ?? "")
            }
            .confirmationDialog(
                "Remove \(pendingRemovalCount) duplicate cop\(pendingRemovalCount == 1 ? "y" : "ies")?",
                isPresented: Binding(
                    get: { groupPendingRemoval != nil },
                    set: { if !$0 { clearPendingRemoval() } }
                ),
                titleVisibility: .visible
            ) {
                Button("Remove Other Copies", role: .destructive) {
                    removeOtherCopies()
                }
                Button("Cancel", role: .cancel) {
                    clearPendingRemoval()
                }
            } message: {
                Text("The selected copy stays. Other copies are deleted from this device and removed from playlists.")
            }
        }
        .tint(theme.accentColor)
    }

    private var duplicateList: some View {
        List {
            Section {
                Text("Choose the copy to keep in each group. Removing the others deletes their local audio files.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            ForEach(visibleGroups) { display in
                let keepID = selectedKeepID(for: display.group, from: display.tracks)

                Section {
                    ForEach(display.tracks) { track in
                        keepCopyRow(track, group: display.group, selectedKeepID: keepID)
                    }

                    Button(role: .destructive) {
                        groupPendingRemoval = display.group
                        keepTrackPendingRemoval = keepID
                    } label: {
                        Label("Remove Other Copies", systemImage: "trash")
                    }
                    .disabled(keepID == nil)
                } header: {
                    Text("\(display.tracks.count) identical copies")
                } footer: {
                    Text("Keep the copy with the metadata or file location you prefer.")
                }
            }

            if visibleGroups.isEmpty {
                Section {
                    ContentUnavailableView(
                        "No Exact Duplicates Found",
                        systemImage: "checkmark.circle",
                        description: Text("No duplicates were found among the local files that could be checked.")
                    )
                    .listRowBackground(Color.clear)
                }
            }

            if !scanFailureMessages.isEmpty {
                Section("Files Not Checked") {
                    ForEach(Array(scanFailureMessages.prefix(3).enumerated()), id: \.offset) { item in
                        Text(item.element)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if scanFailureMessages.count > 3 {
                        Text("\(scanFailureMessages.count - 3) additional files couldn't be checked.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
    }

    private func keepCopyRow(
        _ track: Track,
        group: DuplicateReviewGroup,
        selectedKeepID: UUID?
    ) -> some View {
        let isSelected = selectedKeepID == track.id
        return Button {
            keepTrackIDs[group.id] = track.id
        } label: {
            HStack(spacing: 12) {
                ArtworkView(track: track, size: 48, cornerRadius: 8)
                VStack(alignment: .leading, spacing: 3) {
                    Text(track.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(track.artist)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Text(track.fileName)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .lineLimit(2)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 4)
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(isSelected ? theme.accentColor : .secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(isSelected ? "Keep" : "Choose to keep") \(track.title)")
    }

    private func selectedKeepID(for group: DuplicateReviewGroup, from tracks: [Track]) -> UUID? {
        if let selected = keepTrackIDs[group.id], tracks.contains(where: { $0.id == selected }) {
            return selected
        }
        return tracks.min { $0.dateAdded < $1.dateAdded }?.id
    }

    @MainActor
    private func scanLibrary() async {
        guard !isScanning else { return }
        isScanning = true
        hasScanned = false
        scanFailureMessages = []
        defer { isScanning = false }

        let tracksBeingScanned = libraryTracks
        let result: DuplicateScanResult
        do {
            result = try await DuplicateReviewService.scan(tracks: tracksBeingScanned)
        } catch is CancellationError {
            return
        } catch {
            message = "The library couldn't be scanned: \(error.localizedDescription)"
            return
        }

        for track in tracksBeingScanned {
            if let hash = result.hashesByTrackID[track.id] {
                if track.contentSHA256 != hash {
                    track.contentSHA256 = hash
                }
            }
        }

        do {
            try context.save()
        } catch {
            message = "The scan finished, but its results couldn't be saved: \(error.localizedDescription)"
        }

        scannedFileCount = result.scannedFileCount
        scanFailureMessages = result.failureMessages
        duplicateGroups = result.duplicateGroups.compactMap { trackIDs in
            guard let id = trackIDs.first else { return nil }
            return DuplicateReviewGroup(id: id, trackIDs: trackIDs)
        }
        tracksByID = Dictionary(uniqueKeysWithValues: libraryTracks.map { ($0.id, $0) })
        hasScanned = true
    }

    private func removeOtherCopies() {
        guard let group = groupPendingRemoval,
              let keepID = keepTrackPendingRemoval else {
            clearPendingRemoval()
            return
        }

        let copiesToRemove = group.trackIDs
            .filter { $0 != keepID }
            .compactMap { tracksByID[$0] }
        var failures: [String] = []

        for track in copiesToRemove {
            let localURL = track.localURL
            let fileName = track.fileName
            for playlist in playlists where playlist.contains(trackID: track.id) {
                playlist.removeTrack(track.id)
            }
            offlineCache.deleteTrackPermanently(
                track,
                remainingTracks: libraryTracks,
                audio: audio,
                context: context
            )
            tracksByID[track.id] = nil
            if FileManager.default.fileExists(atPath: localURL.path) {
                failures.append("\(fileName) is still on the device and may need manual removal.")
            }
        }

        do {
            try context.save()
        } catch {
            failures.append("The library changes couldn't be saved: \(error.localizedDescription)")
        }

        if !failures.isEmpty {
            message = failures.joined(separator: "\n")
        }
        clearPendingRemoval()
    }

    private func clearPendingRemoval() {
        groupPendingRemoval = nil
        keepTrackPendingRemoval = nil
    }
}
