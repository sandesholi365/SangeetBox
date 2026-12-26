import Foundation
import AVFoundation
import MediaPlayer
import UIKit

@MainActor
protocol ActiveStreamPlaybackControlling: AnyObject {
    func remotePlay()
    func remotePause()
    func remoteSeek(to seconds: Double)
    func remoteStop()
}

@MainActor
final class AudioEngineManager: ObservableObject {
    // MARK: - Published Playback State

    @Published var currentTrack: Track?
    @Published var activeStreamTrack: Track?
    @Published var isPlaying = false
    @Published var currentTime: Double = 0
    @Published var duration: Double = 1
    @Published var queue: [Track] = []

    // Modes & Enhancements
    @Published var isShuffleEnabled = false
    @Published var repeatMode: RepeatMode = .off
    @Published var playbackRate: Float = 1.0 // 0.5 ... 2.0
    @Published var crossfadeDuration: Double = 0 // 0 ... 12 seconds
    @Published var gaplessEnabled = true

    // Sleep Timer
    @Published var sleepTimerOption: SleepTimerOption = .off
    @Published var sleepTimerRemainingSeconds: Int?

    // Equalizer (10-band ISO + Preamp + Custom Named Presets)
    @Published var eqGains: [Float] = Array(repeating: 0, count: 10)
    @Published var eqPreamp: Float = 0 // -12 ... +12 dB
    @Published var selectedEQPreset: EQPreset = .flat
    @Published var activeSavedPresetID: UUID?
    @Published var eqBandMode: EQBandMode = .fiveBand
    @Published var savedEQPresets: [SavedEQPreset] = []

    let frequencies: [Float] = [31, 62, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]
    let frequencyLabels = ["31 Hz", "62 Hz", "125 Hz", "250 Hz", "500 Hz", "1 kHz", "2 kHz", "4 kHz", "8 kHz", "16 kHz"]
    let speedOptions: [Float] = [0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0]

    // MARK: - Audio Graph

    private enum PlayerSlot {
        case a, b
    }

    private let engine = AVAudioEngine()
    private let playerA = AVAudioPlayerNode()
    private let playerB = AVAudioPlayerNode()
    private let trackMixer = AVAudioMixerNode()
    private let timePitchNode = AVAudioUnitTimePitch()
    private let eqNode = AVAudioUnitEQ(numberOfBands: 10)

    private var activeSlot: PlayerSlot = .a
    private var audioFile: AVAudioFile?
    private var seekOffsetFrames: AVAudioFramePosition = 0
    private var progressTimer: Timer?
    private var crossfadeTask: Task<Void, Never>?
    private var sleepTimerTask: Task<Void, Never>?
    private var sleepFadeTask: Task<Void, Never>?
    private var interruptionTask: Task<Void, Never>?
    private var routeChangeTask: Task<Void, Never>?
    private var isCrossfading = false
    private var wasPlayingBeforeInterruption = false
    private var originalQueue: [Track] = []
    private var lastPersistedTime: Double = 0
    private weak var streamPlaybackController: (any ActiveStreamPlaybackControlling)?
    private var streamPlaybackTrackID: UUID?
    private var pendingPlaybackID: UUID?

    private weak var offlineCache: OfflineCacheService?

    // MARK: - Persistence Keys

    private let eqPresetDefaultsKey = "sangeetbox.eq.preset"
    private let eqCustomGainsDefaultsKey = "sangeetbox.eq.customGains"
    private let eqPreampDefaultsKey = "sangeetbox.eq.preamp"
    private let eqBandModeDefaultsKey = "sangeetbox.eq.bandMode"
    private let eqSavedPresetsDefaultsKey = "sangeetbox.eq.savedPresets"
    private let eqActiveSavedPresetDefaultsKey = "sangeetbox.eq.activeSavedPresetID"

    private let shuffleDefaultsKey = "sangeetbox.playback.shuffle"
    private let repeatDefaultsKey = "sangeetbox.playback.repeat"
    private let rateDefaultsKey = "sangeetbox.playback.rate"
    private let crossfadeDefaultsKey = "sangeetbox.playback.crossfade"
    private let gaplessDefaultsKey = "sangeetbox.playback.gapless"

    private let savedQueueIDsKey = "sangeetbox.queue.ids"
    private let savedOriginalQueueIDsKey = "sangeetbox.queue.originalIDs"
    private let savedCurrentTrackIDKey = "sangeetbox.queue.currentID"
    private let savedCurrentTimeKey = "sangeetbox.queue.currentTime"

    private var activePlayerNode: AVAudioPlayerNode {
        activeSlot == .a ? playerA : playerB
    }

    private var inactivePlayerNode: AVAudioPlayerNode {
        activeSlot == .a ? playerB : playerA
    }

    private func toggleSlot() {
        activeSlot = (activeSlot == .a) ? .b : .a
    }

    init() {
        setupEngine()
        loadPlaybackPreferences()
        loadSavedEQ()
        setupRemoteCommands()
        observeAudioNotifications()
    }

    deinit {
        interruptionTask?.cancel()
        routeChangeTask?.cancel()
        crossfadeTask?.cancel()
        sleepTimerTask?.cancel()
        sleepFadeTask?.cancel()
    }

    func attachOfflineCache(_ service: OfflineCacheService) {
        offlineCache = service
    }

    // MARK: - Queue Helpers & Persistence

    var currentQueueIndex: Int? {
        guard let currentTrack else { return nil }
        return queue.firstIndex(where: { $0.id == currentTrack.id })
    }

    var upNextTracks: [Track] {
        guard let idx = currentQueueIndex else { return queue }
        let nextStart = idx + 1
        guard nextStart < queue.count else { return [] }
        return Array(queue[nextStart...])
    }

    func restoreQueue(from library: [Track]) {
        guard currentTrack == nil, queue.isEmpty else { return }
        let defaults = UserDefaults.standard
        let lookup = Dictionary(uniqueKeysWithValues: library.map { ($0.id.uuidString, $0) })

        let savedIDs = defaults.stringArray(forKey: savedQueueIDsKey) ?? []
        let restoredQueue = savedIDs.compactMap { lookup[$0] }
        guard !restoredQueue.isEmpty else { return }

        queue = restoredQueue
        let savedOriginalIDs = defaults.stringArray(forKey: savedOriginalQueueIDsKey) ?? []
        let restoredOriginal = savedOriginalIDs.compactMap { lookup[$0] }
        originalQueue = restoredOriginal.isEmpty ? restoredQueue : restoredOriginal

        if let currentID = defaults.string(forKey: savedCurrentTrackIDKey),
           let restoredCurrent = lookup[currentID] {
            currentTrack = restoredCurrent
            let savedTime = defaults.double(forKey: savedCurrentTimeKey)
            preparePausedTrack(restoredCurrent, at: savedTime)
        }
    }

    func enqueueNext(_ track: Track) {
        if queue.isEmpty {
            play(track: track, in: [track])
            return
        }
        queue.removeAll { $0.id == track.id && $0.id != currentTrack?.id }
        if let idx = currentQueueIndex {
            queue.insert(track, at: idx + 1)
        } else {
            queue.insert(track, at: 0)
        }
        if !originalQueue.contains(where: { $0.id == track.id }) {
            originalQueue.append(track)
        }
        persistQueue()
    }

    func enqueueLast(_ track: Track) {
        if queue.isEmpty {
            play(track: track, in: [track])
            return
        }
        if !queue.contains(where: { $0.id == track.id }) {
            queue.append(track)
        }
        if !originalQueue.contains(where: { $0.id == track.id }) {
            originalQueue.append(track)
        }
        persistQueue()
    }

    func moveUpNext(from offsets: IndexSet, to destination: Int) {
        var upcoming = upNextTracks
        upcoming.move(fromOffsets: offsets, toOffset: destination)
        if let idx = currentQueueIndex {
            queue = Array(queue[...idx]) + upcoming
        } else {
            queue = upcoming
        }
        if !isShuffleEnabled {
            originalQueue = queue
        }
        persistQueue()
    }

    func removeFromUpNext(at offsets: IndexSet) {
        var upcoming = upNextTracks
        upcoming.remove(atOffsets: offsets)
        if let idx = currentQueueIndex {
            queue = Array(queue[...idx]) + upcoming
        } else {
            queue = upcoming
        }
        if !isShuffleEnabled {
            originalQueue = queue
        }
        persistQueue()
    }

    func removeFromQueue(track: Track) {
        originalQueue.removeAll { $0.id == track.id }
        if currentTrack?.id == track.id {
            let nextIndex = currentQueueIndex.map { $0 + 1 }
            let replacement: Track? = nextIndex.flatMap { $0 < queue.count ? queue[$0] : nil }
            queue.removeAll { $0.id == track.id }
            if let replacement {
                play(track: replacement)
            } else {
                stopPlayback()
            }
        } else {
            queue.removeAll { $0.id == track.id }
        }
        persistQueue()
    }

    func clearUpNext() {
        if let idx = currentQueueIndex {
            queue = Array(queue[...idx])
        } else {
            queue.removeAll()
        }
        if !isShuffleEnabled {
            originalQueue = queue
        }
        persistQueue()
    }

    // MARK: - Playback Modes (Shuffle, Repeat, Speed, Crossfade, Gapless)

    func toggleShuffle() {
        isShuffleEnabled.toggle()
        UserDefaults.standard.set(isShuffleEnabled, forKey: shuffleDefaultsKey)

        guard !queue.isEmpty else { return }
        if isShuffleEnabled {
            originalQueue = queue
            if let current = currentTrack {
                var others = queue.filter { $0.id != current.id }
                others.shuffle()
                queue = [current] + others
            } else {
                queue.shuffle()
            }
        } else if !originalQueue.isEmpty {
            let existingIDs = Set(queue.map(\.id))
            let restored = originalQueue.filter { existingIDs.contains($0.id) }
            if !restored.isEmpty {
                queue = restored
            }
        }
        persistQueue()
    }

    func cycleRepeatMode() {
        repeatMode = repeatMode.next
        UserDefaults.standard.set(repeatMode.rawValue, forKey: repeatDefaultsKey)
    }

    func setRepeatMode(_ mode: RepeatMode) {
        repeatMode = mode
        UserDefaults.standard.set(mode.rawValue, forKey: repeatDefaultsKey)
    }

    func setPlaybackRate(_ rate: Float) {
        let clamped = min(max(rate, 0.5), 2.0)
        playbackRate = clamped
        timePitchNode.rate = clamped
        UserDefaults.standard.set(Double(clamped), forKey: rateDefaultsKey)
        updateNowPlaying()
    }

    func setCrossfadeDuration(_ seconds: Double) {
        let clamped = min(max(seconds, 0), 12)
        crossfadeDuration = clamped
        UserDefaults.standard.set(clamped, forKey: crossfadeDefaultsKey)
    }

    func setGaplessEnabled(_ enabled: Bool) {
        gaplessEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: gaplessDefaultsKey)
    }

    // MARK: - Sleep Timer

    func setSleepTimer(_ option: SleepTimerOption) {
        sleepTimerTask?.cancel()
        sleepTimerTask = nil
        sleepFadeTask?.cancel()
        sleepFadeTask = nil
        engine.mainMixerNode.outputVolume = 1.0

        sleepTimerOption = option

        switch option {
        case .off, .endOfTrack:
            sleepTimerRemainingSeconds = nil
        case .minutes(let mins):
            let totalSeconds = max(1, mins * 60)
            sleepTimerRemainingSeconds = totalSeconds
            sleepTimerTask = Task { @MainActor [weak self] in
                while let self, !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(1))
                    guard !Task.isCancelled else { return }
                    guard let remaining = self.sleepTimerRemainingSeconds else { return }
                    if remaining <= 1 {
                        self.triggerSleepTimerFadeOut()
                        return
                    }
                    self.sleepTimerRemainingSeconds = remaining - 1
                }
            }
        }
    }

    var formattedSleepTimer: String? {
        switch sleepTimerOption {
        case .off:
            return nil
        case .endOfTrack:
            return "End"
        case .minutes:
            guard let seconds = sleepTimerRemainingSeconds else { return nil }
            let mins = seconds / 60
            let secs = seconds % 60
            return String(format: "%d:%02d", mins, secs)
        }
    }

    private func triggerSleepTimerFadeOut() {
        sleepTimerRemainingSeconds = nil
        sleepTimerOption = .off
        guard isPlaying else { return }

        sleepFadeTask?.cancel()
        sleepFadeTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let steps = 20
            for step in 0...steps {
                guard !Task.isCancelled else {
                    self.engine.mainMixerNode.outputVolume = 1.0
                    return
                }
                let volume = Float(1.0 - Double(step) / Double(steps))
                self.engine.mainMixerNode.outputVolume = max(0, volume)
                try? await Task.sleep(for: .milliseconds(80))
            }
            self.activePlayerNode.pause()
            self.streamPlaybackController?.remotePause()
            self.inactivePlayerNode.stop()
            self.isPlaying = false
            self.engine.mainMixerNode.outputVolume = 1.0
            self.updateNowPlaying()
            self.persistQueue()
        }
    }

    // MARK: - Playback

    func play(track: Track, in newQueue: [Track] = []) {
        cancelCrossfade()
        engine.mainMixerNode.outputVolume = 1.0
        let playbackID = UUID()
        pendingPlaybackID = playbackID
        if track.source == .youtube {
            streamPlaybackController?.remotePause()
        } else {
            streamPlaybackController?.remoteStop()
        }
        streamPlaybackController = nil
        streamPlaybackTrackID = nil
        activeStreamTrack = nil
        progressTimer?.invalidate()
        progressTimer = nil
        playerA.stop()
        playerB.stop()
        audioFile = nil
        isPlaying = false

        if !newQueue.isEmpty {
            originalQueue = newQueue
            if isShuffleEnabled {
                var others = newQueue.filter { $0.id != track.id }
                others.shuffle()
                queue = [track] + others
            } else {
                queue = newQueue
            }
        } else if !queue.contains(where: { $0.id == track.id }) {
            queue.append(track)
            if !originalQueue.contains(where: { $0.id == track.id }) {
                originalQueue.append(track)
            }
        }

        currentTrack = track
        track.playCount += 1
        track.lastPlayed = .now
        persistQueue()

        let playableURL = offlineCache?.bestLocalPlayableURL(for: track) ?? (track.isDownloaded ? track.localURL : nil)

        if playableURL == nil, track.isRemoteOnly {
            offlineCache?.cacheTrackIfEligible(track)
            currentTime = 0
            duration = max(track.duration, 1)
            updateNowPlaying()
            activateAudioSession { [weak self] activated in
                guard let self,
                      self.pendingPlaybackID == playbackID,
                      self.currentTrack?.id == track.id else {
                    return
                }
                self.pendingPlaybackID = nil
                guard activated else { return }
                self.activeStreamTrack = track
                self.updateNowPlaying()
            }
            return
        }

        guard let fileURL = playableURL else {
            pendingPlaybackID = nil
            isPlaying = false
            return
        }

        do {
            let file = try AVAudioFile(forReading: fileURL)
            currentTime = 0
            duration = max(track.duration, 1)
            updateNowPlaying()
            activateAudioSession { [weak self] activated in
                guard let self,
                      self.pendingPlaybackID == playbackID,
                      self.currentTrack?.id == track.id else {
                    return
                }
                self.pendingPlaybackID = nil
                guard activated else { return }
                self.startLocalFile(file, on: self.activePlayerNode, startPausedAt: nil)
                self.updateNowPlaying()
            }
        } catch {
            pendingPlaybackID = nil
            print("Playback failed: \(error)")
            isPlaying = false
        }
    }

    func togglePlayPause() {
        cancelCrossfade()
        if pendingPlaybackID != nil {
            pendingPlaybackID = nil
            return
        }
        if let currentTrack,
           offlineCache?.bestLocalPlayableURL(for: currentTrack) == nil,
           currentTrack.isRemoteOnly {
            if streamControllerIsActive {
                if isPlaying {
                    streamPlaybackController?.remotePause()
                    isPlaying = false
                } else {
                    remotePlay()
                }
                updateNowPlaying()
            } else {
                activeStreamTrack = currentTrack
            }
            return
        }
        guard audioFile != nil else {
            if let currentTrack {
                play(track: currentTrack)
            }
            return
        }
        if isPlaying {
            activePlayerNode.pause()
            isPlaying = false
            persistQueue()
        } else {
            guard let trackID = currentTrack?.id else { return }
            let playbackID = UUID()
            pendingPlaybackID = playbackID
            activateAudioSession { [weak self] activated in
                guard let self,
                      self.pendingPlaybackID == playbackID,
                      self.currentTrack?.id == trackID else {
                    return
                }
                self.pendingPlaybackID = nil
                guard activated, self.audioFile != nil else { return }
                if self.currentTime >= self.duration - 0.3 {
                    self.seek(to: 0)
                }
                if !self.engine.isRunning { try? self.engine.start() }
                self.activePlayerNode.volume = 1.0
                self.activePlayerNode.play()
                self.isPlaying = true
                self.startTimer()
                self.updateNowPlaying()
            }
            return
        }
        updateNowPlaying()
    }

    func stopPlayback() {
        cancelCrossfade()
        streamPlaybackController?.remoteStop()
        progressTimer?.invalidate()
        progressTimer = nil
        playerA.stop()
        playerB.stop()
        audioFile = nil
        isPlaying = false
        currentTrack = nil
        activeStreamTrack = nil
        streamPlaybackController = nil
        streamPlaybackTrackID = nil
        pendingPlaybackID = nil
        currentTime = 0
        duration = 1
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        MPNowPlayingInfoCenter.default().playbackState = .stopped
        setRemoteCommandsEnabled(false)
        persistQueue()
    }

    func seek(to seconds: Double) {
        cancelCrossfade()
        if streamControllerIsActive {
            let target = min(max(seconds, 0), duration)
            streamPlaybackController?.remoteSeek(to: target)
            currentTime = target
            updateNowPlaying()
            persistQueue()
            return
        }
        guard let file = audioFile else { return }
        let sampleRate = file.processingFormat.sampleRate
        guard sampleRate > 0, file.length > 0 else { return }

        let targetFrame = max(0, min(AVAudioFramePosition(seconds * sampleRate), file.length - 1))
        let remainingFrames = AVAudioFrameCount(file.length - targetFrame)

        activePlayerNode.stop()
        seekOffsetFrames = targetFrame
        currentTime = min(max(seconds, 0), duration)

        activePlayerNode.scheduleSegment(file, startingFrame: targetFrame, frameCount: remainingFrames, at: nil, completionHandler: nil)
        activePlayerNode.volume = 1.0
        if isPlaying {
            if !engine.isRunning { try? engine.start() }
            activePlayerNode.play()
        }
        updateNowPlaying()
        persistQueue()
    }

    func nextTrack(isAutoAdvance: Bool = false) {
        cancelCrossfade()

        if isAutoAdvance && sleepTimerOption == .endOfTrack {
            sleepTimerOption = .off
            sleepTimerRemainingSeconds = nil
            progressTimer?.invalidate()
            progressTimer = nil
            activePlayerNode.pause()
            isPlaying = false
            currentTime = duration
            updateNowPlaying()
            persistQueue()
            return
        }

        if isAutoAdvance && repeatMode == .one, let file = audioFile {
            seekOffsetFrames = 0
            currentTime = 0
            activePlayerNode.stop()
            activePlayerNode.scheduleFile(file, at: nil, completionHandler: nil)
            activePlayerNode.volume = 1.0
            activePlayerNode.play()
            isPlaying = true
            updateNowPlaying()
            return
        }

        if let next = nextQueueTrack() {
            play(track: next)
        } else {
            progressTimer?.invalidate()
            progressTimer = nil
            activePlayerNode.pause()
            isPlaying = false
            currentTime = duration
            updateNowPlaying()
            persistQueue()
        }
    }

    func previousTrack() {
        cancelCrossfade()
        if currentTime > 3 {
            seek(to: 0)
            return
        }
        guard let idx = currentQueueIndex else {
            seek(to: 0)
            return
        }
        if idx > 0 {
            play(track: queue[idx - 1])
        } else if repeatMode == .all, let last = queue.last {
            play(track: last)
        } else {
            seek(to: 0)
        }
    }

    func refreshNowPlayingIfNeeded(for track: Track) {
        guard currentTrack?.id == track.id else { return }
        updateNowPlaying()
    }

    func attachStreamPlaybackController(
        _ controller: any ActiveStreamPlaybackControlling,
        for track: Track
    ) {
        guard currentTrack?.id == track.id else { return }
        streamPlaybackController = controller
        streamPlaybackTrackID = track.id
        activeStreamTrack = track
        updateNowPlaying()
    }

    func updateStreamPlaybackState(
        for track: Track,
        isPlaying: Bool,
        currentTime: Double,
        duration: Double
    ) {
        guard currentTrack?.id == track.id, track.isRemoteOnly else { return }
        self.isPlaying = isPlaying
        self.duration = max(max(duration, track.duration), 1)
        self.currentTime = min(max(currentTime, 0), self.duration)
        updateNowPlaying()
    }

    private var streamControllerIsActive: Bool {
        guard let currentTrack,
              currentTrack.isRemoteOnly,
              streamPlaybackTrackID == currentTrack.id,
              streamPlaybackController != nil else {
            return false
        }
        return true
    }

    private func remotePlay() {
        guard currentTrack != nil else { return }
        if streamControllerIsActive {
            guard !isPlaying, let trackID = currentTrack?.id else { return }
            let playbackID = UUID()
            pendingPlaybackID = playbackID
            activateAudioSession { [weak self] activated in
                guard let self,
                      self.pendingPlaybackID == playbackID,
                      self.currentTrack?.id == trackID else {
                    return
                }
                self.pendingPlaybackID = nil
                guard activated else { return }
                self.streamPlaybackController?.remotePlay()
                self.isPlaying = true
                self.updateNowPlaying()
            }
        } else if !isPlaying {
            togglePlayPause()
        }
    }

    private func remotePause() {
        guard currentTrack != nil else { return }
        if pendingPlaybackID != nil {
            pendingPlaybackID = nil
            isPlaying = false
            updateNowPlaying()
            return
        }
        if streamControllerIsActive {
            streamPlaybackController?.remotePause()
            isPlaying = false
            updateNowPlaying()
        } else if currentTrack?.isRemoteOnly == true {
            isPlaying = false
            updateNowPlaying()
        } else if isPlaying {
            togglePlayPause()
        }
    }

    private func nextQueueTrack() -> Track? {
        guard !queue.isEmpty else { return nil }
        guard let idx = currentQueueIndex else { return queue.first }
        if idx + 1 < queue.count {
            return queue[idx + 1]
        }
        return (repeatMode == .all) ? queue.first : nil
    }

    private func startLocalFile(_ file: AVAudioFile, on node: AVAudioPlayerNode, startPausedAt savedSeconds: Double?) {
        audioFile = file
        let sampleRate = file.processingFormat.sampleRate
        duration = sampleRate > 0 ? Double(file.length) / sampleRate : 1

        let other = (node === playerA) ? playerB : playerA
        other.stop()
        other.volume = 0.0

        node.stop()
        engine.disconnectNodeOutput(node)
        engine.connect(node, to: trackMixer, format: file.processingFormat)
        node.volume = 1.0

        if !engine.isRunning {
            try? engine.start()
        }

        if let savedSeconds, savedSeconds > 0, sampleRate > 0, file.length > 0 {
            let targetFrame = max(0, min(AVAudioFramePosition(savedSeconds * sampleRate), file.length - 1))
            let remainingFrames = AVAudioFrameCount(file.length - targetFrame)
            seekOffsetFrames = targetFrame
            currentTime = min(max(savedSeconds, 0), duration)
            node.scheduleSegment(file, startingFrame: targetFrame, frameCount: remainingFrames, at: nil, completionHandler: nil)
            isPlaying = false
        } else {
            seekOffsetFrames = 0
            currentTime = 0
            node.scheduleFile(file, at: nil, completionHandler: nil)
            node.play()
            isPlaying = true
            startTimer()
        }
    }

    private func preparePausedTrack(_ track: Track, at savedSeconds: Double) {
        let playableURL = offlineCache?.bestLocalPlayableURL(for: track) ?? (track.isDownloaded ? track.localURL : nil)
        guard let playableURL, let file = try? AVAudioFile(forReading: playableURL) else {
            duration = max(track.duration, 1)
            currentTime = 0
            isPlaying = false
            return
        }
        startLocalFile(file, on: activePlayerNode, startPausedAt: savedSeconds)
        updateNowPlaying()
    }

    // MARK: - Crossfade Transition

    private func beginCrossfadeIfPossible(to nextTrack: Track) {
        guard !isCrossfading,
              crossfadeDuration > 0,
              sleepTimerOption != .endOfTrack,
              repeatMode != .one,
              let nextURL = offlineCache?.bestLocalPlayableURL(for: nextTrack) ?? (nextTrack.isDownloaded ? nextTrack.localURL : nil),
              let nextFile = try? AVAudioFile(forReading: nextURL) else {
            return
        }

        isCrossfading = true
        let outgoingNode = activePlayerNode
        let incomingNode = inactivePlayerNode
        let fadeSeconds = min(crossfadeDuration, max(duration * 0.4, 1.0))

        engine.disconnectNodeOutput(incomingNode)
        engine.connect(incomingNode, to: trackMixer, format: nextFile.processingFormat)
        incomingNode.stop()
        incomingNode.volume = 0.0
        incomingNode.scheduleFile(nextFile, at: nil, completionHandler: nil)
        if !engine.isRunning { try? engine.start() }
        incomingNode.play()

        // Switch published metadata to the incoming track immediately for Spotify-style responsiveness
        toggleSlot()
        audioFile = nextFile
        let sampleRate = nextFile.processingFormat.sampleRate
        duration = sampleRate > 0 ? Double(nextFile.length) / sampleRate : max(nextTrack.duration, 1)
        seekOffsetFrames = 0
        currentTime = 0
        currentTrack = nextTrack
        nextTrack.playCount += 1
        nextTrack.lastPlayed = .now
        updateNowPlaying()
        persistQueue()

        crossfadeTask?.cancel()
        crossfadeTask = Task { @MainActor [weak self] in
            let tickMs: Double = 50
            let totalSteps = max(1, Int((fadeSeconds * 1000) / tickMs))

            for step in 1...totalSteps {
                guard self != nil, !Task.isCancelled else { return }
                let progress = Double(step) / Double(totalSteps)
                // Equal-power crossfade curve avoids mid-transition volume dip
                outgoingNode.volume = Float(cos(progress * .pi / 2))
                incomingNode.volume = Float(sin(progress * .pi / 2))
                try? await Task.sleep(for: .milliseconds(Int(tickMs)))
            }

            guard let self else { return }
            outgoingNode.stop()
            outgoingNode.volume = 0.0
            incomingNode.volume = 1.0
            self.isCrossfading = false
        }
    }

    private func cancelCrossfade() {
        crossfadeTask?.cancel()
        crossfadeTask = nil
        if isCrossfading {
            inactivePlayerNode.stop()
            inactivePlayerNode.volume = 0.0
            activePlayerNode.volume = 1.0
            isCrossfading = false
        }
    }

    // MARK: - Equalizer (5/10-Band, Preamp & Custom Presets)

    func setEQBandMode(_ mode: EQBandMode) {
        eqBandMode = mode
        UserDefaults.standard.set(mode.rawValue, forKey: eqBandModeDefaultsKey)
    }

    func applyEQPreset(_ preset: EQPreset) {
        selectedEQPreset = preset
        activeSavedPresetID = nil
        UserDefaults.standard.set(preset.rawValue, forKey: eqPresetDefaultsKey)
        UserDefaults.standard.removeObject(forKey: eqActiveSavedPresetDefaultsKey)

        if let presetGains = preset.gains {
            applyGainsArray(presetGains)
        } else if let savedCustom = UserDefaults.standard.array(forKey: eqCustomGainsDefaultsKey) as? [Double],
                  savedCustom.count == frequencies.count {
            applyGainsArray(savedCustom.map { Float($0) })
        }
    }

    func setEQGain(band index: Int, gain: Float) {
        guard index >= 0 && index < eqNode.bands.count else { return }
        let clamped = min(max(gain, -12), 12)
        eqGains[index] = clamped
        eqNode.bands[index].gain = clamped

        // In 5-Band mode, blend adjacent intermediate band smoothly for a natural EQ curve
        if eqBandMode == .fiveBand && index > 0 && !EQBandMode.fiveBand.visibleIndices.contains(index - 1) {
            let leftNeighbor = max(0, index - 2)
            let interpolated = index == 1 ? clamped * 0.9 : (eqGains[leftNeighbor] + clamped) / 2
            eqGains[index - 1] = interpolated
            eqNode.bands[index - 1].gain = interpolated
        }
        if eqBandMode == .fiveBand && index + 1 < eqNode.bands.count && !EQBandMode.fiveBand.visibleIndices.contains(index + 1) {
            let rightNeighbor = min(eqNode.bands.count - 1, index + 2)
            let interpolated = (clamped + eqGains[rightNeighbor]) / 2
            eqGains[index + 1] = interpolated
            eqNode.bands[index + 1].gain = interpolated
        }

        selectedEQPreset = .custom
        activeSavedPresetID = nil
        UserDefaults.standard.set(EQPreset.custom.rawValue, forKey: eqPresetDefaultsKey)
        UserDefaults.standard.removeObject(forKey: eqActiveSavedPresetDefaultsKey)
        UserDefaults.standard.set(eqGains.map { Double($0) }, forKey: eqCustomGainsDefaultsKey)
    }

    func setEQPreamp(_ gain: Float) {
        let clamped = min(max(gain, -12), 12)
        eqPreamp = clamped
        eqNode.globalGain = clamped
        UserDefaults.standard.set(Double(clamped), forKey: eqPreampDefaultsKey)
    }

    func saveCustomEQPreset(name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let preset = SavedEQPreset(name: trimmed, gains: eqGains, preamp: eqPreamp)
        savedEQPresets.append(preset)
        persistSavedEQPresets()
        activeSavedPresetID = preset.id
        selectedEQPreset = .custom
        UserDefaults.standard.set(preset.id.uuidString, forKey: eqActiveSavedPresetDefaultsKey)
    }

    func applySavedEQPreset(_ preset: SavedEQPreset) {
        activeSavedPresetID = preset.id
        selectedEQPreset = .custom
        applyGainsArray(preset.gains)
        setEQPreamp(preset.preamp)
        UserDefaults.standard.set(EQPreset.custom.rawValue, forKey: eqPresetDefaultsKey)
        UserDefaults.standard.set(preset.id.uuidString, forKey: eqActiveSavedPresetDefaultsKey)
        UserDefaults.standard.set(eqGains.map { Double($0) }, forKey: eqCustomGainsDefaultsKey)
    }

    func deleteSavedEQPreset(_ preset: SavedEQPreset) {
        savedEQPresets.removeAll { $0.id == preset.id }
        if activeSavedPresetID == preset.id {
            activeSavedPresetID = nil
            UserDefaults.standard.removeObject(forKey: eqActiveSavedPresetDefaultsKey)
        }
        persistSavedEQPresets()
    }

    private func applyGainsArray(_ gains: [Float]) {
        for index in 0..<min(gains.count, eqNode.bands.count) {
            eqGains[index] = gains[index]
            eqNode.bands[index].gain = gains[index]
        }
    }

    private func loadSavedEQ() {
        let defaults = UserDefaults.standard
        if let rawMode = defaults.string(forKey: eqBandModeDefaultsKey),
           let mode = EQBandMode(rawValue: rawMode) {
            eqBandMode = mode
        }

        if let data = defaults.data(forKey: eqSavedPresetsDefaultsKey),
           let decoded = try? JSONDecoder().decode([SavedEQPreset].self, from: data) {
            savedEQPresets = decoded
        }

        let preamp = Float(defaults.double(forKey: eqPreampDefaultsKey))
        eqPreamp = min(max(preamp, -12), 12)
        eqNode.globalGain = eqPreamp

        if let activeIDStr = defaults.string(forKey: eqActiveSavedPresetDefaultsKey),
           let activeID = UUID(uuidString: activeIDStr),
           let saved = savedEQPresets.first(where: { $0.id == activeID }) {
            applySavedEQPreset(saved)
            return
        }

        let raw = defaults.string(forKey: eqPresetDefaultsKey) ?? EQPreset.flat.rawValue
        let preset = EQPreset(rawValue: raw) ?? .flat
        applyEQPreset(preset)
    }

    private func persistSavedEQPresets() {
        if let encoded = try? JSONEncoder().encode(savedEQPresets) {
            UserDefaults.standard.set(encoded, forKey: eqSavedPresetsDefaultsKey)
        }
    }

    private func loadPlaybackPreferences() {
        let defaults = UserDefaults.standard
        isShuffleEnabled = defaults.bool(forKey: shuffleDefaultsKey)

        if let rawRepeat = defaults.string(forKey: repeatDefaultsKey),
           let parsedRepeat = RepeatMode(rawValue: rawRepeat) {
            repeatMode = parsedRepeat
        }

        if defaults.object(forKey: rateDefaultsKey) != nil {
            let savedRate = Float(defaults.double(forKey: rateDefaultsKey))
            playbackRate = min(max(savedRate, 0.5), 2.0)
            timePitchNode.rate = playbackRate
        }

        crossfadeDuration = min(max(defaults.double(forKey: crossfadeDefaultsKey), 0), 12)

        if defaults.object(forKey: gaplessDefaultsKey) != nil {
            gaplessEnabled = defaults.bool(forKey: gaplessDefaultsKey)
        }
    }

    private func persistQueue() {
        let defaults = UserDefaults.standard
        defaults.set(queue.map { $0.id.uuidString }, forKey: savedQueueIDsKey)
        defaults.set(originalQueue.map { $0.id.uuidString }, forKey: savedOriginalQueueIDsKey)
        if let currentTrack {
            defaults.set(currentTrack.id.uuidString, forKey: savedCurrentTrackIDKey)
        } else {
            defaults.removeObject(forKey: savedCurrentTrackIDKey)
        }
        defaults.set(currentTime, forKey: savedCurrentTimeKey)
        lastPersistedTime = currentTime
    }

    // MARK: - Audio Session & Interruptions

    nonisolated private static func activateAudioSession(
        completion: @escaping @MainActor @Sendable (Bool) -> Void
    ) {
        let activationTask = Task.detached(priority: .userInitiated) { () -> String? in
            do {
                let session = AVAudioSession.sharedInstance()
                try session.setCategory(.playback, mode: .default)
                try session.setActive(true)
                return nil
            } catch {
                return error.localizedDescription
            }
        }

        Task { @MainActor in
            if let errorMessage = await activationTask.value {
                print("AudioSession activation error: \(errorMessage)")
                completion(false)
            } else {
                completion(true)
            }
        }
    }

    private func activateAudioSession(
        completion: @escaping @MainActor @Sendable (Bool) -> Void
    ) {
        Self.activateAudioSession(completion: completion)
    }

    private func observeAudioNotifications() {
        interruptionTask = Task { @MainActor [weak self] in
            let stream = NotificationCenter.default.notifications(named: AVAudioSession.interruptionNotification)
                .compactMap { notification -> (typeRaw: UInt, optionsRaw: UInt)? in
                    guard let info = notification.userInfo,
                          let typeRaw = info[AVAudioSessionInterruptionTypeKey] as? UInt else {
                        return nil
                    }
                    let optionsRaw = (info[AVAudioSessionInterruptionOptionKey] as? UInt) ?? 0
                    return (typeRaw, optionsRaw)
                }

            for await event in stream {
                guard let self, let type = AVAudioSession.InterruptionType(rawValue: event.typeRaw) else { continue }
                self.handleInterruption(type: type, optionsRaw: event.optionsRaw)
            }
        }

        routeChangeTask = Task { @MainActor [weak self] in
            let stream = NotificationCenter.default.notifications(named: AVAudioSession.routeChangeNotification)
                .compactMap { notification -> UInt? in
                    notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
                }

            for await reasonRaw in stream {
                guard let self, let reason = AVAudioSession.RouteChangeReason(rawValue: reasonRaw) else { continue }
                self.handleRouteChange(reason: reason)
            }
        }
    }

    private func handleInterruption(type: AVAudioSession.InterruptionType, optionsRaw: UInt) {
        switch type {
        case .began:
            wasPlayingBeforeInterruption = isPlaying
            if isPlaying {
                cancelCrossfade()
                if streamControllerIsActive {
                    streamPlaybackController?.remotePause()
                } else {
                    activePlayerNode.pause()
                }
                isPlaying = false
                updateNowPlaying()
            }
        case .ended:
            let options = AVAudioSession.InterruptionOptions(rawValue: optionsRaw)
            if wasPlayingBeforeInterruption && options.contains(.shouldResume) {
                let trackID = currentTrack?.id
                activateAudioSession { [weak self] activated in
                    guard let self,
                          activated,
                          self.currentTrack?.id == trackID else {
                        return
                    }
                    if self.streamControllerIsActive {
                        self.streamPlaybackController?.remotePlay()
                    } else {
                        if !self.engine.isRunning { try? self.engine.start() }
                        self.activePlayerNode.play()
                        self.startTimer()
                    }
                    self.isPlaying = true
                    self.updateNowPlaying()
                }
            }
            wasPlayingBeforeInterruption = false
        @unknown default:
            break
        }
    }

    private func handleRouteChange(reason: AVAudioSession.RouteChangeReason) {
        // Pause cleanly when headphones or Bluetooth audio disconnect
        if reason == .oldDeviceUnavailable && isPlaying {
            cancelCrossfade()
            if streamControllerIsActive {
                streamPlaybackController?.remotePause()
            } else {
                activePlayerNode.pause()
            }
            isPlaying = false
            updateNowPlaying()
            persistQueue()
        }
    }

    // MARK: - Engine Graph Setup

    private func setupEngine() {
        engine.attach(playerA)
        engine.attach(playerB)
        engine.attach(trackMixer)
        engine.attach(timePitchNode)
        engine.attach(eqNode)

        timePitchNode.rate = playbackRate
        timePitchNode.pitch = 0

        for (index, freq) in frequencies.enumerated() {
            let band = eqNode.bands[index]
            band.filterType = .parametric
            band.frequency = freq
            band.bandwidth = 1.0
            band.gain = 0
            band.bypass = false
        }

        engine.connect(playerA, to: trackMixer, format: nil)
        engine.connect(playerB, to: trackMixer, format: nil)
        engine.connect(trackMixer, to: timePitchNode, format: nil)
        engine.connect(timePitchNode, to: eqNode, format: nil)
        engine.connect(eqNode, to: engine.mainMixerNode, format: nil)
    }

    // MARK: - Progress Timer

    private func startTimer() {
        progressTimer?.invalidate()
        progressTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isPlaying,
                      let file = self.audioFile,
                      let nodeTime = self.activePlayerNode.lastRenderTime,
                      let playerTime = self.activePlayerNode.playerTime(forNodeTime: nodeTime) else { return }
                let sampleRate = file.processingFormat.sampleRate
                guard sampleRate > 0 else { return }

                let played = Double(self.seekOffsetFrames + playerTime.sampleTime) / sampleRate
                self.currentTime = min(max(played, 0), self.duration)

                if abs(self.currentTime - self.lastPersistedTime) >= 5 {
                    self.persistQueue()
                }

                // Trigger smooth crossfade before the end of the track
                if self.crossfadeDuration > 0,
                   !self.isCrossfading,
                   self.sleepTimerOption != .endOfTrack,
                   self.repeatMode != .one,
                   self.duration > self.crossfadeDuration + 2,
                   (self.duration - self.currentTime) <= self.crossfadeDuration,
                   let upcoming = self.nextQueueTrack() {
                    self.beginCrossfadeIfPossible(to: upcoming)
                    return
                }

                if self.currentTime >= self.duration - 0.25 {
                    self.nextTrack(isAutoAdvance: true)
                }
            }
        }
    }

    // MARK: - Lock Screen / Control Center

    private func setupRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.remotePlay() }
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.remotePause() }
            return .success
        }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.togglePlayPause() }
            return .success
        }
        center.stopCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                self?.stopPlayback()
            }
            return .success
        }
        center.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.nextTrack() }
            return .success
        }
        center.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.previousTrack() }
            return .success
        }
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let posEvent = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let targetTime = posEvent.positionTime
            Task { @MainActor in self?.seek(to: targetTime) }
            return .success
        }
    }

    private func updateNowPlaying() {
        guard let track = currentTrack else { return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: track.title,
            MPMediaItemPropertyArtist: track.artist,
            MPMediaItemPropertyAlbumTitle: track.album,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0
        ]

        let image = ArtworkService.image(for: track) ?? makeNowPlayingPlaceholder()
        info[MPMediaItemPropertyArtwork] = Self.makeNowPlayingArtwork(image)

        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        MPNowPlayingInfoCenter.default().playbackState = isPlaying ? .playing : .paused
        setRemoteCommandsEnabled(true)
    }

    private func setRemoteCommandsEnabled(_ enabled: Bool) {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.isEnabled = enabled
        center.pauseCommand.isEnabled = enabled
        center.togglePlayPauseCommand.isEnabled = enabled
        center.nextTrackCommand.isEnabled = enabled
        center.previousTrackCommand.isEnabled = enabled
        center.changePlaybackPositionCommand.isEnabled = enabled
        center.stopCommand.isEnabled = enabled
    }

    nonisolated private static func makeNowPlayingArtwork(_ image: UIImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: image.size) { @Sendable _ in image }
    }

    private func makeNowPlayingPlaceholder() -> UIImage {
        let size = CGSize(width: 512, height: 512)
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { context in
            UIColor(red: 0.12, green: 0.12, blue: 0.17, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))

            if let icon = UIImage(systemName: "music.note")?
                .withTintColor(.white, renderingMode: .alwaysOriginal) {
                let iconSize = CGSize(width: 176, height: 220)
                let iconRect = CGRect(
                    x: (size.width - iconSize.width) / 2,
                    y: (size.height - iconSize.height) / 2,
                    width: iconSize.width,
                    height: iconSize.height
                )
                icon.draw(in: iconRect)
            }
        }
    }
}
