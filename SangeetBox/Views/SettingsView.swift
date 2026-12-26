import SwiftUI

struct SettingsView: View {
    var showsDoneButton = true

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var theme: AppThemeManager
    @EnvironmentObject private var offlineCache: OfflineCacheService
    @EnvironmentObject private var cloudSync: CloudSyncService

    @State private var showDuplicateReview = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Appearance") {
                    Picker("Theme", selection: $theme.appearance) {
                        ForEach(AppAppearance.allCases) { appearance in
                            Text(appearance.displayName).tag(appearance)
                        }
                    }
                    .pickerStyle(.segmented)
                    ColorPicker(
                        "Accent Color",
                        selection: Binding(
                            get: { theme.accentColor },
                            set: { theme.setAccentColor($0) }
                        ),
                        supportsOpacity: false
                    )

                    if theme.hasCustomAccentColor {
                        Button("Reset Accent Color") {
                            theme.resetAccentColor()
                        }
                    }
                }

                Section("Playback") {
                    NavigationLink {
                        PlaybackSettingsView()
                    } label: {
                        Label {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Playback Controls")
                                Text("Speed, equalizer, crossfade, and sleep timer")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        } icon: {
                            Image(systemName: "waveform")
                                .foregroundStyle(theme.accentColor)
                        }
                    }
                }

                Section("Offline Audio") {
                    NavigationLink {
                        OfflineStorageSettingsView()
                    } label: {
                        LabeledContent("Storage") {
                            VStack(alignment: .trailing, spacing: 3) {
                                Text("\(offlineCache.formattedBytes(offlineCache.cachedAudioBytes)) / \(offlineCache.formattedBytes(OfflineCacheService.maximumAudioCacheBytes))")
                                    .font(.subheadline)
                                Text("\(offlineCache.cachedAudioCount) saved")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                Section("Library") {
                    Button {
                        showDuplicateReview = true
                    } label: {
                        Label("Find Duplicates", systemImage: "doc.on.doc")
                    }
                }

                // MARK: - Cloud Sync
                Section("Account & Cloud Sync") {
                    NavigationLink {
                        GoogleCloudSyncView()
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: cloudSync.isSignedIn ? "icloud.fill" : "person.badge.key.fill")
                                .font(.title3)
                                .foregroundStyle(theme.accentColor)
                                .frame(width: 28)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(cloudSync.isSignedIn ? (cloudSync.userProfile?.name ?? "Google Account") : "Sign in with Google")
                                    .font(.subheadline.weight(.medium))
                                Text(cloudSync.isSignedIn ? "Backup & restore playlists and metadata" : "Sync playlists & music data across devices")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                // MARK: - About
                Section("About") {
                    LabeledContent("App", value: "Sangeet Box")
                    LabeledContent("Version", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0")
                    LabeledContent {
                        Label(
                            offlineCache.isOnline ? "Online" : "Offline",
                            systemImage: offlineCache.isOnline ? "wifi" : "wifi.slash"
                        )
                        .foregroundStyle(offlineCache.isOnline ? .green : .orange)
                    } label: {
                        Text("Mode")
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollDismissesKeyboard(.interactively)
            .scrollContentBackground(.hidden)
            .background(theme.baseBackground)
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if showsDoneButton {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Done") { dismiss() }
                            .fontWeight(.semibold)
                    }
                }
            }
            .sheet(isPresented: $showDuplicateReview) {
                DuplicateReviewView()
            }
            .onAppear {
                offlineCache.refreshCacheStats()
            }
        }
        .tint(theme.accentColor)
        .preferredColorScheme(theme.preferredColorScheme)
    }

}

private struct PlaybackSettingsView: View {
    @EnvironmentObject private var audio: AudioEngineManager
    @EnvironmentObject private var theme: AppThemeManager

    var body: some View {
        Form {
            Section("Playback") {
                Toggle("Gapless Playback", isOn: Binding(
                    get: { audio.gaplessEnabled },
                    set: { audio.setGaplessEnabled($0) }
                ))

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Crossfade")
                        Spacer()
                        Text(audio.crossfadeDuration == 0 ? "Off" : "\(Int(audio.crossfadeDuration)) sec")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Slider(
                        value: Binding(
                            get: { audio.crossfadeDuration },
                            set: { audio.setCrossfadeDuration($0) }
                        ),
                        in: 0...12,
                        step: 1
                    )
                }

                Picker("Playback Speed", selection: Binding(
                    get: { audio.playbackRate },
                    set: { audio.setPlaybackRate($0) }
                )) {
                    ForEach(audio.speedOptions, id: \.self) { rate in
                        Text(formatSpeed(rate)).tag(rate)
                    }
                }
            }

            Section("Equalizer") {
                NavigationLink {
                    EqualizerView()
                } label: {
                    Label("Open Equalizer", systemImage: "slider.vertical.3")
                }

                Picker("Equalizer Mode", selection: Binding(
                    get: { audio.eqBandMode },
                    set: { audio.setEQBandMode($0) }
                )) {
                    ForEach(EQBandMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
            }

            Section("Sleep Timer") {
                Menu {
                    Button("Off") {
                        audio.setSleepTimer(.off)
                    }
                    Divider()
                    ForEach(SleepTimerOption.presets) { option in
                        Button(option.displayName) {
                            audio.setSleepTimer(option)
                        }
                    }
                } label: {
                    LabeledContent("Timer") {
                        Text(audio.formattedSleepTimer ?? "Off")
                            .foregroundStyle(audio.sleepTimerOption == .off ? Color.secondary : theme.accentColor)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(theme.baseBackground)
        .navigationTitle("Playback")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func formatSpeed(_ rate: Float) -> String {
        if rate == 1.0 { return "1.0× (Normal)" }
        if rate.truncatingRemainder(dividingBy: 1) == 0 {
            return String(format: "%.0f×", rate)
        }
        return String(format: "%.2g×", rate)
    }
}

private struct OfflineStorageSettingsView: View {
    @EnvironmentObject private var offlineCache: OfflineCacheService
    @EnvironmentObject private var theme: AppThemeManager

    var body: some View {
        Form {
            Section("Saved Audio") {
                LabeledContent(
                    "Storage Used",
                    value: "\(offlineCache.formattedBytes(offlineCache.cachedAudioBytes)) / \(offlineCache.formattedBytes(OfflineCacheService.maximumAudioCacheBytes))"
                )
                LabeledContent("Saved Files", value: "\(offlineCache.cachedAudioCount)")

                if let cacheNotice = offlineCache.cacheNotice {
                    Text(cacheNotice)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Button("Dismiss Notice") {
                        offlineCache.dismissCacheNotice()
                    }
                    .font(.footnote)
                }
            }

            Section("Manage") {
                Button(role: .destructive) {
                    offlineCache.clearAllOfflineCopies()
                } label: {
                    Label("Clear Offline Audio Copies", systemImage: "trash")
                }
                .disabled(offlineCache.cachedAudioCount == 0 && offlineCache.cachedAudioBytes == 0)
            }

            Section("How Offline Audio Works") {
                Label("Eligible direct audio files save automatically while online.", systemImage: "arrow.down.circle")
                Label("The 512 MB limit keeps existing copies; new downloads stop when full.", systemImage: "internaldrive")
                Label("YouTube and Spotify streams require an internet connection.", systemImage: "wifi")
                Label("Imported files stay in Files and are never deleted here.", systemImage: "folder")
            }
            .font(.footnote)
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(theme.baseBackground)
        .navigationTitle("Offline Audio")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            offlineCache.refreshCacheStats()
        }
    }
}
