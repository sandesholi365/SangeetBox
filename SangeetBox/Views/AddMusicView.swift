import SwiftUI

struct EmptyLibrarySourceView: View {
    let onAddFromDevice: () -> Void
    let onSearchYouTube: () -> Void
    let onRescanFiles: () -> Void

    var body: some View {
        VStack(spacing: 22) {
            VStack(spacing: 10) {
                ZStack {
                    Circle()
                        .fill(Color.accentColor.opacity(0.16))
                        .frame(width: 72, height: 72)
                    Image(systemName: "music.note.house.fill")
                        .font(.system(size: 32, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                }

                Text("Build Your Library")
                    .font(.title2.bold())

                Text("Add offline songs from your device, or search and play music online.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 12)
            }

            VStack(spacing: 12) {
                AddSourceCard(
                    source: .local,
                    title: "Add from Device",
                    subtitle: "MP3, M4A, FLAC, WAV — offline playback with EQ",
                    badge: "Offline",
                    action: onAddFromDevice
                )

                AddSourceCard(
                    source: .youtube,
                    title: "Search Music",
                    subtitle: "Find local songs and YouTube Music results",
                    badge: "Search",
                    action: onSearchYouTube
                )

            }

            Button {
                onRescanFiles()
            } label: {
                Label("Rescan \"Sangeet Box\" Files Folder", systemImage: "arrow.clockwise")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .padding(.top, 2)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 24)
    }
}

struct AddMusicSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var offlineCache: OfflineCacheService
    @EnvironmentObject private var theme: AppThemeManager

    let onAddFromDevice: () -> Void
    let onAddFromYouTube: () -> Void
    let onRescanFiles: () -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Choose where to add music from")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 2)

                    AddSourceCard(
                        source: .local,
                        title: "Add from Device",
                        subtitle: "Import audio files (MP3, M4A, FLAC, WAV, AAC, AIFF) for full offline playback.",
                        badge: "Offline",
                        action: {
                            dismiss()
                            onAddFromDevice()
                        }
                    )

                    AddSourceCard(
                        source: .youtube,
                        title: "YouTube Music",
                        subtitle: "Import song or playlist links, or search music-only tracks (no Shorts). Streams via official player.",
                        badge: "Music Only",
                        action: {
                            dismiss()
                            onAddFromYouTube()
                        }
                    )

                    Button {
                        dismiss()
                        onRescanFiles()
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "folder.badge.gearshape")
                                .font(.title3)
                                .foregroundStyle(.secondary)
                                .frame(width: 36)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Scan Files App Folder")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                Text("Checks On My iPhone → Sangeet Box for new audio files.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "arrow.clockwise")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                        .padding(14)
                        .background(theme.surfaceBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 6)

                    // Cache & Storage summary
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Label("Offline Cache", systemImage: "internaldrive")
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                            Text(offlineCache.formattedBytes(offlineCache.cachedAudioBytes))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }

                        Text("Device files are available offline. YouTube results keep metadata cached, while playback uses YouTube's official player and requires internet.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)

                        if offlineCache.cachedAudioCount > 0 || offlineCache.cachedAudioBytes > 0 {
                            Button(role: .destructive) {
                                offlineCache.clearAllOfflineCopies()
                            } label: {
                                Label("Clear Offline Copies", systemImage: "trash")
                                    .font(.caption.weight(.medium))
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                    .padding(14)
                    .background(theme.surfaceBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .onAppear {
                        offlineCache.refreshCacheStats()
                    }
                }
                .padding(16)
            }
            .navigationTitle("Add Music")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Close") { dismiss() }
                }
            }
        }
        .preferredColorScheme(theme.preferredColorScheme)
        .presentationDetents([.medium, .large])
    }
}

private struct AddSourceCard: View {
    @EnvironmentObject private var theme: AppThemeManager

    let source: TrackSource
    let title: String
    let subtitle: String
    let badge: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(source.tint.opacity(0.18))
                        .frame(width: 50, height: 50)
                    Image(systemName: source.systemImage)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(source.tint)
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        Text(badge)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(source.tint)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(source.tint.opacity(0.14), in: Capsule())
                    }
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 4)

                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(14)
            .background(theme.surfaceBackground, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(.white.opacity(0.07), lineWidth: 0.5)
            )
        }
        .buttonStyle(.plain)
    }
}
