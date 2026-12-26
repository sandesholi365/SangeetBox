import SwiftUI

struct EqualizerView: View {
    @EnvironmentObject private var audio: AudioEngineManager
    @EnvironmentObject private var theme: AppThemeManager

    @State private var showSavePresetAlert = false
    @State private var newPresetName = ""

    var body: some View {
        Form {
            Section("Mode") {
                Picker(
                    "Bands",
                    selection: Binding(
                        get: { audio.eqBandMode },
                        set: { newMode in
                            withAnimation(.easeInOut(duration: 0.2)) {
                                audio.setEQBandMode(newMode)
                            }
                        }
                    )
                ) {
                    ForEach(EQBandMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
            }

            Section("Presets") {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(EQPreset.allCases) { preset in
                            let isSelected =
                                (audio.activeSavedPresetID == nil
                                    && audio.selectedEQPreset == preset)
                            Button {
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    audio.applyEQPreset(preset)
                                }
                            } label: {
                                Text(preset.displayName)
                                    .font(.subheadline.weight(isSelected ? .semibold : .regular))
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 8)
                                    .foregroundStyle(
                                        isSelected ? theme.onAccentColor : Color.primary
                                    )
                                    .background(
                                        isSelected ? theme.accentColor : theme.surfaceBackground,
                                        in: Capsule()
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 4)
                }
                .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))

                if !audio.savedEQPresets.isEmpty {
                    ForEach(audio.savedEQPresets) { saved in
                        let isSelected = audio.activeSavedPresetID == saved.id
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                audio.applySavedEQPreset(saved)
                            }
                        } label: {
                            HStack {
                                Label(
                                    saved.name,
                                    systemImage: isSelected
                                        ? "checkmark.circle.fill" : "slider.horizontal.3"
                                )
                                .foregroundStyle(isSelected ? theme.accentColor : .primary)
                                Spacer()
                                Text(String(format: "Pre %+.1f dB", saved.preamp))
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .buttonStyle(.plain)
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) {
                                audio.deleteSavedEQPreset(saved)
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                        }
                    }
                }
            }

            Section("EQ Curve") {
                eqCurvePreview
                    .frame(height: 98)
                    .padding(.vertical, 4)
            }

            Section("Preamp") {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Preamp Gain")
                            .font(.subheadline)
                        Spacer()
                        Text(String(format: "%+.1f dB", audio.eqPreamp))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Slider(
                        value: Binding(
                            get: { Double(audio.eqPreamp) },
                            set: { audio.setEQPreamp(Float($0)) }
                        ),
                        in: -12...12,
                        step: 0.5
                    )
                }
            }

            Section("\(audio.eqBandMode.displayName) Graphic EQ") {
                ForEach(audio.eqBandMode.visibleIndices, id: \.self) { index in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(audio.frequencyLabels[index])
                                .font(.subheadline)
                            Spacer()
                            Text(String(format: "%+.1f dB", audio.eqGains[index]))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        Slider(
                            value: Binding(
                                get: { Double(audio.eqGains[index]) },
                                set: { audio.setEQGain(band: index, gain: Float($0)) }
                            ),
                            in: -12...12,
                            step: 0.5
                        )
                    }
                }
            }

            Section {
                Button {
                    newPresetName = ""
                    showSavePresetAlert = true
                } label: {
                    Label("Save Current EQ as Preset", systemImage: "plus.circle")
                }

                Button("Reset Flat (0 dB)") {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        audio.applyEQPreset(.flat)
                        audio.setEQPreamp(0)
                    }
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .scrollContentBackground(.hidden)
        .background(theme.baseBackground)
        .contentMargins(.bottom, audio.currentTrack == nil ? 16 : 96, for: .scrollContent)
        .navigationTitle("Equalizer")
        .alert("Save EQ Preset", isPresented: $showSavePresetAlert) {
            TextField("Preset name", text: $newPresetName)
            Button("Save") {
                audio.saveCustomEQPreset(name: newPresetName)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Save your current 10-band curve and preamp setting for quick access later.")
        }
        .keyboardDoneToolbar()
    }

    private var eqCurvePreview: some View {
        GeometryReader { geo in
            let height = geo.size.height
            let width = geo.size.width
            let count = audio.eqGains.count
            let stepX = count > 1 ? width / CGFloat(count - 1) : 0
            let midY = height / 2

            let points: [CGPoint] = (0..<count).map { index in
                let x = CGFloat(index) * stepX
                let normalized = CGFloat(audio.eqGains[index]) / 12.0
                let y = midY - normalized * (height * 0.42)
                return CGPoint(x: x, y: y)
            }

            ZStack {
                // 0 dB reference line
                Path { path in
                    path.move(to: CGPoint(x: 0, y: midY))
                    path.addLine(to: CGPoint(x: width, y: midY))
                }
                .stroke(.secondary.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))

                // Subtle gradient fill under curve
                if let first = points.first, let last = points.last {
                    Path { path in
                        path.move(to: CGPoint(x: first.x, y: midY))
                        for point in points {
                            path.addLine(to: point)
                        }
                        path.addLine(to: CGPoint(x: last.x, y: midY))
                        path.closeSubpath()
                    }
                    .fill(
                        LinearGradient(
                            colors: [
                                theme.accentColor.opacity(0.32), theme.accentColor.opacity(0.04),
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                }

                // Gain curve
                Path { path in
                    guard let first = points.first else { return }
                    path.move(to: first)
                    for point in points.dropFirst() {
                        path.addLine(to: point)
                    }
                }
                .stroke(
                    theme.accentColor,
                    style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))

                // Band points
                ForEach(0..<points.count, id: \.self) { index in
                    let isActive = audio.eqBandMode.visibleIndices.contains(index)
                    Circle()
                        .fill(isActive ? theme.accentColor : theme.accentColor.opacity(0.45))
                        .frame(width: isActive ? 8 : 5, height: isActive ? 8 : 5)
                        .position(points[index])
                }
            }
        }
    }
}
