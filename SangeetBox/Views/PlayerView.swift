import SwiftUI
import SwiftData
import AVKit

struct PlayerView: View {
    @Environment(\.modelContext) private var context
    @EnvironmentObject private var audio: AudioEngineManager
    @EnvironmentObject private var theme: AppThemeManager
    @Environment(\.dismiss) private var dismiss

    @State private var showQueue = false
    @State private var showTagEditor = false
    @State private var showLyrics = false
    @State private var showSettings = false
    @State private var showEqualizer = false

    private var playerForeground: Color {
        theme.isLightAppearance ? .primary : .white
    }

    private var playerSecondaryForeground: Color {
        theme.isLightAppearance ? .secondary : .white.opacity(0.7)
    }

    private var playerControlBackground: Color {
        theme.isLightAppearance ? .black.opacity(0.08) : .white.opacity(0.12)
    }

    var body: some View {
        ZStack {
            AmbientArtworkBackground(
                track: audio.currentTrack,
                isLightAppearance: theme.isLightAppearance
            )

            VStack(spacing: 18) {
                HStack {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "chevron.down")
                            .font(.headline)
                            .foregroundStyle(playerForeground.opacity(0.8))
                            .frame(width: 36, height: 36)
                    }
                    .buttonStyle(.plain)

                    Spacer()

                    Capsule()
                        .fill(playerForeground.opacity(0.32))
                        .frame(width: 40, height: 5)

                    Spacer()

                    Button {
                        showSettings = true
                    } label: {
                        Image(systemName: "slider.horizontal.3")
                            .font(.headline)
                            .foregroundStyle(playerForeground.opacity(0.8))
                            .frame(width: 36, height: 36)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 16)
                .padding(.top, 10)

                Spacer(minLength: 4)

                ArtworkView(
                    track: audio.currentTrack,
                    size: 292,
                    cornerRadius: 22,
                    iconName: "waveform"
                )
                .shadow(color: .black.opacity(0.45), radius: 24, y: 12)
                .scaleEffect(audio.isPlaying ? 1.0 : 0.93)
                .animation(.spring(response: 0.4, dampingFraction: 0.78), value: audio.isPlaying)

                if let track = audio.currentTrack {
                    VStack(spacing: 6) {
                        Text(track.title)
                            .font(.title2.bold())
                            .foregroundStyle(playerForeground)
                            .multilineTextAlignment(.center)
                            .lineLimit(2)

                        Text("\(track.artist) — \(track.album)")
                            .font(.subheadline)
                            .foregroundStyle(playerSecondaryForeground)
                            .lineLimit(1)

                        HStack(spacing: 8) {
                            HStack(spacing: 8) {
                                ForEach(1...5, id: \.self) { star in
                                    Button {
                                        track.rating = (track.rating == star) ? 0 : star
                                        try? context.save()
                                    } label: {
                                        Image(systemName: star <= track.rating ? "star.fill" : "star")
                                            .font(.body)
                                            .foregroundStyle(star <= track.rating ? .yellow : playerSecondaryForeground.opacity(0.65))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }

                            TrackFavoriteButton(track: track)
                        }
                        .padding(.top, 4)
                    }
                    .padding(.horizontal, 24)
                }

                // Scrubber
                VStack(spacing: 6) {
                    Slider(
                        value: Binding(
                            get: { audio.currentTime },
                            set: { audio.seek(to: $0) }
                        ),
                        in: 0...max(audio.duration, 1)
                    )
                    .tint(theme.accentColor)

                    HStack {
                        Text(formatTime(audio.currentTime))
                            .font(.caption.monospacedDigit())
                        Spacer()
                        if let timerLabel = audio.formattedSleepTimer {
                            Label(timerLabel, systemImage: "moon.zzz.fill")
                                .font(.caption2.weight(.semibold).monospacedDigit())
                                .foregroundStyle(theme.accentColor)
                            Spacer()
                        }
                        Text("-\(formatTime(max(0, audio.duration - audio.currentTime)))")
                            .font(.caption.monospacedDigit())
                    }
                    .foregroundStyle(playerSecondaryForeground)
                }
                .padding(.horizontal, 28)

                // Transport Controls (Shuffle • Prev • Play/Pause • Next • Repeat)
                HStack(spacing: 0) {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            audio.toggleShuffle()
                        }
                    } label: {
                        VStack(spacing: 3) {
                            Image(systemName: "shuffle")
                                .font(.body.weight(.semibold))
                                .foregroundStyle(audio.isShuffleEnabled ? theme.accentColor : playerSecondaryForeground)
                            Circle()
                                .fill(audio.isShuffleEnabled ? theme.accentColor : .clear)
                                .frame(width: 4, height: 4)
                        }
                        .frame(width: 44, height: 44)
                    }

                    Spacer()

                    Button {
                        audio.previousTrack()
                    } label: {
                        Image(systemName: "backward.fill")
                            .font(.title)
                            .foregroundStyle(playerForeground)
                    }

                    Spacer()

                    Button {
                        audio.togglePlayPause()
                    } label: {
                        Image(systemName: audio.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                            .font(.system(size: 72))
                            .foregroundStyle(playerForeground)
                    }

                    Spacer()

                    Button {
                        audio.nextTrack()
                    } label: {
                        Image(systemName: "forward.fill")
                            .font(.title)
                            .foregroundStyle(playerForeground)
                    }

                    Spacer()

                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            audio.cycleRepeatMode()
                        }
                    } label: {
                        VStack(spacing: 3) {
                            Image(systemName: audio.repeatMode.systemImage)
                                .font(.body.weight(.semibold))
                                .foregroundStyle(audio.repeatMode != .off ? theme.accentColor : playerSecondaryForeground)
                            Circle()
                                .fill(audio.repeatMode != .off ? theme.accentColor : .clear)
                                .frame(width: 4, height: 4)
                        }
                        .frame(width: 44, height: 44)
                    }
                }
                .padding(.horizontal, 20)
                .buttonStyle(.plain)

                // Utility bar: Speed • Sleep Timer • AirPlay • Edit Tags • Lyrics • Queue
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        Menu {
                            ForEach(audio.speedOptions, id: \.self) { rate in
                                Button {
                                    audio.setPlaybackRate(rate)
                                } label: {
                                    if audio.playbackRate == rate {
                                        Label(formatSpeed(rate), systemImage: "checkmark")
                                    } else {
                                        Text(formatSpeed(rate))
                                    }
                                }
                            }
                        } label: {
                            playerPill(
                                label: formatSpeed(audio.playbackRate),
                                icon: "gauge.with.needle",
                                highlighted: audio.playbackRate != 1.0
                            )
                        }

                        Menu {
                            Button {
                                audio.setSleepTimer(.off)
                            } label: {
                                Label("Off", systemImage: audio.sleepTimerOption == .off ? "checkmark" : "xmark.circle")
                            }
                            Divider()
                            ForEach(SleepTimerOption.presets) { option in
                                Button {
                                    audio.setSleepTimer(option)
                                } label: {
                                    if audio.sleepTimerOption == option {
                                        Label(option.displayName, systemImage: "checkmark")
                                    } else {
                                        Text(option.displayName)
                                    }
                                }
                            }
                        } label: {
                            playerPill(
                                label: audio.formattedSleepTimer ?? "Sleep",
                                icon: audio.sleepTimerOption == .off ? "moon.zzz" : "moon.zzz.fill",
                                highlighted: audio.sleepTimerOption != .off
                            )
                        }

                        AirPlayRouteButton(activeTint: UIColor(theme.accentColor))
                            .frame(width: 38, height: 32)
                                .background(playerControlBackground, in: Capsule())

                        Button {
                            showEqualizer = true
                        } label: {
                            playerPill(label: "EQ", icon: "slider.vertical.3", highlighted: false)
                        }

                        Button {
                            showTagEditor = true
                        } label: {
                            playerPill(label: "Tags", icon: "square.and.pencil", highlighted: false)
                        }
                        .disabled(audio.currentTrack == nil)

                        if let lyrics = audio.currentTrack?.lyrics, !lyrics.isEmpty {
                            Button {
                                showLyrics = true
                            } label: {
                                playerPill(label: "Lyrics", icon: "quote.bubble", highlighted: false)
                            }
                        }

                        Button {
                            showQueue = true
                        } label: {
                            playerPill(
                                label: audio.upNextTracks.isEmpty ? "Queue" : "Queue (\(audio.upNextTracks.count))",
                                icon: "list.bullet",
                                highlighted: false
                            )
                        }
                    }
                    .padding(.horizontal, 20)
                }
                .foregroundStyle(playerForeground.opacity(0.92))
                .buttonStyle(.plain)
                .padding(.bottom, 18)
            }
        }
        .tint(theme.accentColor)
        .preferredColorScheme(theme.preferredColorScheme)
        .sheet(isPresented: $showQueue) {
            QueueView()
        }
        .sheet(isPresented: $showTagEditor) {
            if let track = audio.currentTrack {
                TagEditorView(track: track)
            }
        }
        .sheet(isPresented: $showSettings) {
            SettingsView()
        }
        .sheet(isPresented: $showEqualizer) {
            NavigationStack {
                EqualizerView()
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("Done") { showEqualizer = false }
                        }
                    }
            }
            .tint(theme.accentColor)
            .preferredColorScheme(theme.preferredColorScheme)
        }
        .sheet(isPresented: $showLyrics) {
            NavigationStack {
                ScrollView {
                    Text(audio.currentTrack?.lyrics ?? "")
                        .font(.title3.weight(.medium))
                        .lineSpacing(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(24)
                }
                .navigationTitle(audio.currentTrack?.title ?? "Lyrics")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Done") { showLyrics = false }
                    }
                }
            }
            .preferredColorScheme(theme.preferredColorScheme)
        }
    }

    private func playerPill(label: String, icon: String, highlighted: Bool) -> some View {
        Label(label, systemImage: icon)
            .font(.caption.weight(.medium).monospacedDigit())
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .foregroundStyle(highlighted ? theme.onAccentColor : playerForeground.opacity(0.92))
            .background(highlighted ? theme.accentColor : playerControlBackground, in: Capsule())
    }

    private func formatTime(_ seconds: Double) -> String {
        let total = Int(max(0, seconds))
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    private func formatSpeed(_ rate: Float) -> String {
        if rate.truncatingRemainder(dividingBy: 1) == 0 {
            return String(format: "%.0f×", rate)
        }
        return String(format: "%.2g×", rate)
    }
}

private struct AirPlayRouteButton: UIViewRepresentable {
    var activeTint: UIColor

    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.tintColor = .label
        picker.activeTintColor = activeTint
        picker.prioritizesVideoDevices = false
        return picker
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {
        uiView.activeTintColor = activeTint
    }
}
