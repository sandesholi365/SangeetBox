import SwiftUI

struct QueueView: View {
    @EnvironmentObject private var audio: AudioEngineManager
    @Environment(\.dismiss) private var dismiss
    @State private var editMode: EditMode = .inactive

    var body: some View {
        NavigationStack {
            List {
                if let current = audio.currentTrack {
                    Section("Now Playing") {
                        TrackRowView(track: current, isCurrent: true)
                    }
                }

                Section {
                    if audio.upNextTracks.isEmpty {
                        ContentUnavailableView(
                            "Queue Is Empty",
                            systemImage: "list.bullet",
                            description: Text("Use Play Next or Add to Queue from any song menu.")
                        )
                        .listRowBackground(Color.clear)
                    } else {
                        ForEach(audio.upNextTracks) { track in
                            Button {
                                audio.play(track: track)
                            } label: {
                                TrackRowView(track: track, isCurrent: false)
                            }
                            .buttonStyle(.plain)
                        }
                        .onMove { source, destination in
                            audio.moveUpNext(from: source, to: destination)
                        }
                        .onDelete { offsets in
                            audio.removeFromUpNext(at: offsets)
                        }
                    }
                } header: {
                    HStack {
                        Text("Up Next")
                        Spacer()
                        if !audio.upNextTracks.isEmpty {
                            Text("\(audio.upNextTracks.count) song\(audio.upNextTracks.count == 1 ? "" : "s")")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                if !audio.upNextTracks.isEmpty {
                    Section {
                        Button(role: .destructive) {
                            audio.clearUpNext()
                        } label: {
                            Label("Clear Up Next", systemImage: "trash")
                        }
                    }
                }
            }
            .environment(\.editMode, $editMode)
            .navigationTitle("Up Next")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if !audio.upNextTracks.isEmpty {
                        Button(editMode == .active ? "Done" : "Edit") {
                            withAnimation {
                                editMode = (editMode == .active) ? .inactive : .active
                            }
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Close") { dismiss() }
                }
            }
        }
    }
}
