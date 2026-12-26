import SwiftUI
import SwiftData
import UniformTypeIdentifiers

struct GoogleCloudSyncView: View {
    @Environment(\.modelContext) private var context
    @EnvironmentObject private var cloudSync: CloudSyncService
    @EnvironmentObject private var audio: AudioEngineManager
    @EnvironmentObject private var theme: AppThemeManager

    @Query(sort: \Track.title) private var tracks: [Track]
    @Query(sort: \UserPlaylist.dateCreated) private var playlists: [UserPlaylist]

    @State private var clientIDInput = ""
    @State private var showSetupDetails = false
    @State private var showExportSheet = false
    @State private var showImportPicker = false
    @State private var exportDocument: BackupJSONDocument?

    var body: some View {
        Form {
            // MARK: - Google Account Section
            Section {
                if let profile = cloudSync.userProfile {
                    HStack(spacing: 14) {
                        if let picURLString = profile.pictureURLString, let url = URL(string: picURLString) {
                            AsyncImage(url: url) { phase in
                                if let image = phase.image {
                                    image.resizable().scaledToFill()
                                } else {
                                    Circle().fill(theme.accentColor.opacity(0.25))
                                        .overlay(Text(String(profile.name.prefix(1))).font(.headline))
                                }
                            }
                            .frame(width: 48, height: 48)
                            .clipShape(Circle())
                        } else {
                            Circle()
                                .fill(theme.accentColor.opacity(0.22))
                                .frame(width: 48, height: 48)
                                .overlay(
                                    Image(systemName: "person.fill")
                                        .foregroundStyle(theme.accentColor)
                                )
                        }

                        VStack(alignment: .leading, spacing: 2) {
                            Text(profile.name)
                                .font(.headline)
                            Text(profile.email)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)

                    if let lastSynced = cloudSync.lastSyncedAt {
                        LabeledContent("Last Synced", value: lastSynced.formatted(date: .abbreviated, time: .shortened))
                    }

                    Button {
                        Task {
                            await cloudSync.backupToCloud(
                                tracks: tracks,
                                playlists: playlists,
                                audio: audio,
                                theme: theme
                            )
                        }
                    } label: {
                        HStack {
                            if cloudSync.isSyncing {
                                ProgressView().padding(.trailing, 6)
                            }
                            Label("Backup to Google Cloud", systemImage: "icloud.and.arrow.up.fill")
                        }
                    }
                    .disabled(cloudSync.isSyncing)

                    Button {
                        Task {
                            await cloudSync.restoreFromCloud(
                                context: context,
                                existingTracks: tracks,
                                existingPlaylists: playlists,
                                audio: audio,
                                theme: theme
                            )
                        }
                    } label: {
                        Label("Restore from Google Cloud", systemImage: "icloud.and.arrow.down.fill")
                    }
                    .disabled(cloudSync.isSyncing)

                    Button(role: .destructive) {
                        cloudSync.signOut()
                    } label: {
                        Label("Sign Out", systemImage: "rectangle.portrait.and.arrow.right")
                    }
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Sync your playlists, ratings, play counts, tags, lyrics, EQ presets, and themes across devices using your private Google Drive app folder.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)

                    Button {
                        Task { await cloudSync.signInWithGoogle() }
                    } label: {
                        HStack {
                            if cloudSync.isAuthenticating {
                                ProgressView().padding(.trailing, 6)
                            }
                            Label("Sign in with Google", systemImage: "person.badge.key.fill")
                                .fontWeight(.semibold)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(cloudSync.isAuthenticating)
                }
            } header: {
                Text("Google Cloud Sync")
            }

            if let status = cloudSync.statusMessage {
                Section {
                    Label(status, systemImage: "checkmark.circle.fill")
                        .font(.subheadline)
                        .foregroundStyle(.green)
                }
            }

            if let error = cloudSync.errorMessage {
                Section {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.subheadline)
                        .foregroundStyle(.orange)
                }
            }

            // MARK: - OAuth Client ID Setup
            Section {
                DisclosureGroup("Google OAuth Setup", isExpanded: $showSetupDetails) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("This build includes an iOS OAuth Client ID. It is a public identifier, not a secret. The Google Drive API must be enabled for its Google Cloud project.")
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        TextField("123456-abc.apps.googleusercontent.com", text: $clientIDInput)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .font(.footnote)

                        if let scheme = cloudSync.expectedRedirectScheme {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Set GOOGLE_REVERSED_CLIENT_ID in the app target's Build Settings to this value, then rebuild:")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                Text(scheme)
                                    .font(.caption2.monospaced())
                                    .textSelection(.enabled)
                            }
                        }

                        HStack {
                            Button("Save Client ID") {
                                cloudSync.saveGoogleClientID(clientIDInput)
                            }
                            .buttonStyle(.borderedProminent)
                            .font(.caption.weight(.semibold))

                            if cloudSync.hasCustomGoogleClientID {
                                Spacer()
                                Button("Reset to Default", role: .destructive) {
                                    clientIDInput = cloudSync.bundledGoogleClientID ?? ""
                                    cloudSync.saveGoogleClientID(nil)
                                }
                                .font(.caption)
                            }
                        }
                    }
                    .padding(.vertical, 6)
                }
            }

            // MARK: - Local JSON Backup (Works Immediately)
            Section {
                Button {
                    prepareExport()
                } label: {
                    Label("Export Backup File (.json)", systemImage: "square.and.arrow.up")
                }

                Button {
                    showImportPicker = true
                } label: {
                    Label("Import Backup File (.json)", systemImage: "square.and.arrow.down")
                }
            } header: {
                Text("Manual Backup")
            } footer: {
                Text("Export your playlists, ratings, play counts, tags, lyrics, and theme settings as a JSON file to save in iCloud Drive, Files, or share to another device. Raw audio files stay on device.")
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .scrollContentBackground(.hidden)
        .background(theme.baseBackground)
        .navigationTitle("Cloud Sync")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            clientIDInput = cloudSync.googleClientID ?? ""
            if cloudSync.googleClientID == nil {
                showSetupDetails = false
            }
        }
        .fileExporter(
            isPresented: $showExportSheet,
            document: exportDocument,
            contentType: .json,
            defaultFilename: "SangeetBox-Backup"
        ) { result in
            switch result {
            case .success:
                cloudSync.statusMessage = "Backup exported successfully."
                cloudSync.errorMessage = nil
            case .failure(let error):
                cloudSync.errorMessage = error.localizedDescription
            }
        }
        .fileImporter(
            isPresented: $showImportPicker,
            allowedContentTypes: [.json],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                let needsStop = url.startAccessingSecurityScopedResource()
                defer { if needsStop { url.stopAccessingSecurityScopedResource() } }
                do {
                    let data = try Data(contentsOf: url)
                    let summary = try cloudSync.applySnapshotData(
                        data,
                        context: context,
                        existingTracks: tracks,
                        existingPlaylists: playlists,
                        audio: audio,
                        theme: theme
                    )
                    cloudSync.statusMessage = "Imported \(summary.playlistsRestored) playlists, merged \(summary.tracksMerged) tracks, added \(summary.remoteTracksAdded) linked songs."
                    cloudSync.errorMessage = nil
                } catch {
                    cloudSync.errorMessage = error.localizedDescription
                }
            case .failure(let error):
                cloudSync.errorMessage = error.localizedDescription
            }
        }
        .keyboardDoneToolbar()
    }

    private func prepareExport() {
        do {
            let data = try cloudSync.exportBackupData(
                tracks: tracks,
                playlists: playlists,
                audio: audio,
                theme: theme
            )
            exportDocument = BackupJSONDocument(data: data)
            showExportSheet = true
        } catch {
            cloudSync.errorMessage = error.localizedDescription
        }
    }
}

private struct BackupJSONDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        self.data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
