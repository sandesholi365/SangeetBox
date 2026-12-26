import SwiftUI
import SwiftData

struct ArtworkView: View {
    let track: Track?
    var size: CGFloat = 48
    var cornerRadius: CGFloat = 8
    var iconName: String = "music.note"

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Group {
            if let track, let uiImage = ArtworkService.image(for: track) {
                Image(uiImage: uiImage)
                    .resizable()
                    .scaledToFill()
            } else {
                LinearGradient(
                    colors: [
                        colorScheme == .light ? Color(white: 0.82) : Color(white: 0.22),
                        colorScheme == .light ? Color(white: 0.72) : Color(white: 0.12)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .overlay(
                    Image(systemName: iconName)
                        .font(.system(size: size * 0.36, weight: .medium))
                        .foregroundStyle(.secondary)
                )
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(colorScheme == .light ? .black.opacity(0.08) : .white.opacity(0.08), lineWidth: 0.5)
        )
    }
}

struct FlexibleArtworkView: View {
    let track: Track?
    var iconSize: CGFloat = 34
    var iconName: String = "music.note"

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        GeometryReader { geo in
            if let track, let uiImage = ArtworkService.image(for: track) {
                Image(uiImage: uiImage)
                    .resizable()
                    .scaledToFill()
                    .frame(width: geo.size.width, height: geo.size.height)
                    .clipped()
            } else {
                LinearGradient(
                    colors: [
                        colorScheme == .light ? Color(white: 0.82) : Color(white: 0.22),
                        colorScheme == .light ? Color(white: 0.72) : Color(white: 0.12)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .overlay(
                    Image(systemName: iconName)
                        .font(.system(size: iconSize, weight: .medium))
                        .foregroundStyle(.secondary)
                )
                .frame(width: geo.size.width, height: geo.size.height)
            }
        }
    }
}

struct AmbientArtworkBackground: View {
    let track: Track?
    var isLightAppearance = false

    var body: some View {
        ZStack {
            isLightAppearance ? Color(red: 0.96, green: 0.97, blue: 0.99) : Color(white: 0.06)

            if let track, let uiImage = ArtworkService.image(for: track) {
                Image(uiImage: uiImage)
                    .resizable()
                    .scaledToFill()
                    .scaleEffect(1.3)
                    .blur(radius: isLightAppearance ? 48 : 65)
                    .saturation(isLightAppearance ? 0.85 : 1.35)
                    .opacity(isLightAppearance ? 0.18 : 0.65)
            } else {
                LinearGradient(
                    colors: isLightAppearance
                        ? [Color.indigo.opacity(0.12), Color.purple.opacity(0.08), .white]
                        : [Color.indigo.opacity(0.35), Color.purple.opacity(0.18), Color(white: 0.06)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            }

            LinearGradient(
                colors: isLightAppearance
                    ? [Color.white.opacity(0.2), Color.white.opacity(0.62), Color.white.opacity(0.9)]
                    : [Color.black.opacity(0.30), Color.black.opacity(0.55), Color.black.opacity(0.88)],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.45), value: track?.id)
    }
}

struct TrackFavoriteButton: View {
    @Bindable var track: Track

    @Environment(\.modelContext) private var context
    @State private var saveError: String?

    var body: some View {
        Button {
            let previousValue = track.isFavorite
            track.isFavorite.toggle()
            do {
                try context.save()
            } catch {
                track.isFavorite = previousValue
                saveError = error.localizedDescription
            }
        } label: {
            Image(systemName: track.isFavorite ? "heart.fill" : "heart")
                .font(.body.weight(.semibold))
                .foregroundStyle(track.isFavorite ? .red : .secondary)
                .frame(width: 40, height: 40)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(track.isFavorite ? "Remove from Favorites" : "Add to Favorites")
        .alert(
            "Couldn't Save Favorite",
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
}

struct TrackRowView: View {
    let track: Track
    let isCurrent: Bool
    var showPlayCount: Bool = false

    @EnvironmentObject private var offlineCache: OfflineCacheService

    var body: some View {
        HStack(spacing: 12) {
            ArtworkView(track: track, size: 46, cornerRadius: 8)

            VStack(alignment: .leading, spacing: 3) {
                Text(track.title)
                    .font(.body.weight(isCurrent ? .semibold : .regular))
                    .foregroundStyle(isCurrent ? Color.accentColor : Color.primary)
                    .lineLimit(1)

                HStack(spacing: 5) {
                    if isCurrent {
                        Image(systemName: "waveform")
                            .font(.caption2)
                            .foregroundStyle(Color.accentColor)
                    }
                    if track.source != .local {
                        Image(systemName: track.source.systemImage)
                            .font(.caption2)
                            .foregroundStyle(track.source.tint)
                    }
                    Text("\(track.artist) • \(track.album)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 3) {
                if track.rating > 0 {
                    Label("\(track.rating)", systemImage: "star.fill")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.yellow)
                }
                if showPlayCount && track.playCount > 0 {
                    Text("\(track.playCount) play\(track.playCount == 1 ? "" : "s")")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                } else if track.duration > 0 {
                    Text(formatDuration(track.duration))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                if track.isDownloaded || offlineCache.isAudioCached(for: track) {
                    Image(systemName: "checkmark.icloud.fill")
                        .font(.caption2)
                        .foregroundStyle(.green)
                        .accessibilityLabel("Available offline")
                } else if offlineCache.cachingTrackIDs.contains(track.id) {
                    ProgressView()
                        .controlSize(.mini)
                        .accessibilityLabel("Saving for offline playback")
                }
            }
        }
        .contentShape(Rectangle())
    }

    private func formatDuration(_ seconds: Double) -> String {
        let total = Int(max(0, seconds))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

struct TrackShareLink: View {
    let track: Track

    var body: some View {
        ShareLink(
            item: track.shareText,
            subject: Text(track.title),
            preview: SharePreview(track.title)
        ) {
            Label("Share Song", systemImage: "square.and.arrow.up")
        }
    }
}
