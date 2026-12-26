import AVKit
import MediaPlayer
import Network
import SwiftData
import SwiftUI
import WebKit

struct StreamPlayerView: View {
    let track: Track

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var audio: AudioEngineManager
    @EnvironmentObject private var theme: AppThemeManager
    @StateObject private var network = NetworkStatusMonitor()
    @ObservedObject var youtubePlayer: YouTubePlayerController

    @State private var showQueue = false
    @State private var showEqualizer = false
    @State private var showTagEditor = false
    @State private var showAddToPlaylist = false
    @State private var isVideoFullscreen = false
    @State private var isSeeking = false
    @State private var seekValue = 0.0
    @State private var playbackSpeedIndex = 0

    private let playbackSpeeds: [Double] = [1.0, 1.25, 1.5, 2.0]

    private var playerForeground: Color {
        theme.isLightAppearance ? .primary : .white
    }

    private var playerSecondaryForeground: Color {
        theme.isLightAppearance ? .secondary : .white.opacity(0.7)
    }

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                AmbientArtworkBackground(
                    track: track,
                    isLightAppearance: theme.isLightAppearance
                )

                ScrollView {
                    VStack(spacing: 0) {
                        topBar
                            .frame(height: isVideoFullscreen ? 0 : 58)
                            .opacity(isVideoFullscreen ? 0 : 1)
                            .clipped()

                        videoRegion(
                            height: isVideoFullscreen
                                ? geometry.size.height
                                : geometry.size.width * 9 / 16)

                        playerControls
                            .opacity(isVideoFullscreen ? 0 : 1)
                            .frame(height: isVideoFullscreen ? 0 : nil)
                            .clipped()
                    }
                    .padding(.bottom, isVideoFullscreen ? 0 : 24)
                }
                .scrollIndicators(.hidden)
                .scrollDismissesKeyboard(.interactively)
            }
        }
        .background(theme.baseBackground)
        .tint(theme.accentColor)
        .preferredColorScheme(theme.preferredColorScheme)
        .onChange(of: track.id) { _, _ in
            if track.source == .youtube {
                audio.attachStreamPlaybackController(youtubePlayer, for: track)
                synchronizeStreamPlaybackState()
            }
        }
        .onAppear {
            if track.source == .youtube {
                audio.attachStreamPlaybackController(youtubePlayer, for: track)
                synchronizeStreamPlaybackState()
            }
        }
        .sheet(isPresented: $showQueue) {
            QueueView()
                .preferredColorScheme(theme.preferredColorScheme)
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
        .sheet(isPresented: $showAddToPlaylist) {
            AddToPlaylistSheet(track: track)
                .preferredColorScheme(theme.preferredColorScheme)
        }
        .sheet(isPresented: $showTagEditor) {
            TagEditorView(track: track)
                .preferredColorScheme(theme.preferredColorScheme)
        }
    }

    private var currentTime: Double {
        guard track.source == .youtube else { return audio.currentTime }
        return isSeeking ? seekValue : youtubePlayer.currentTime
    }

    private var knownDuration: Double {
        track.source == .youtube
            ? max(youtubePlayer.duration, track.duration)
            : max(audio.duration, track.duration)
    }

    private var totalDuration: Double {
        max(knownDuration, 1)
    }

    private var isPlaying: Bool {
        track.source == .youtube ? youtubePlayer.isPlaying : audio.isPlaying
    }

    private var sourceName: String {
        switch track.source {
        case .local: "My Library"
        case .youtube: "YouTube"
        case .spotify: "Spotify"
        }
    }

    private var topBar: some View {
        HStack {
            Button {
                dismiss()
            } label: {
                Image(systemName: "chevron.down")
                    .font(.headline.weight(.semibold))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Dismiss Now Playing")

            Spacer()

            VStack(spacing: 1) {
                Text("NOW PLAYING")
                    .font(.caption2.weight(.semibold))
                    .tracking(1.2)
                    .foregroundStyle(playerSecondaryForeground)
                Text(sourceName)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(playerForeground)
            }

            Spacer()

            Button {
                showQueue = true
            } label: {
                Image(systemName: "list.bullet")
                    .font(.headline.weight(.medium))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Queue")
        }
        .foregroundStyle(playerForeground)
        .padding(.horizontal, 12)
    }

    private func videoRegion(height: CGFloat) -> some View {
        ZStack(alignment: .top) {
            Group {
                if track.source == .youtube, let videoID = track.youtubeVideoID {
                    YouTubeIframePlayer(videoID: videoID, controller: youtubePlayer)
                } else if track.source == .spotify,
                    let entity = track.spotifyEntity,
                    let embedURL = entity.embedURL
                {
                    SpotifyEmbedWebView(embedURL: embedURL)
                } else {
                    fallbackArtworkCard
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .background(.black)

            if !network.isConnected {
                Label("Offline - playback may continue from buffer", systemImage: "wifi.slash")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(.black.opacity(0.72), in: Capsule())
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                    .padding(12)
                    .allowsHitTesting(false)
            }

            HStack {
                Button(action: cyclePlaybackSpeed) {
                    Text(speedLabel)
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .frame(minWidth: 42, minHeight: 30)
                        .background(.black.opacity(0.34), in: Capsule())
                }
                .accessibilityLabel("Playback speed \(speedLabel)")

                Spacer()

                Button {
                    withAnimation(.easeInOut(duration: 0.25)) {
                        isVideoFullscreen.toggle()
                    }
                } label: {
                    Image(
                        systemName: isVideoFullscreen
                            ? "arrow.down.right.and.arrow.up.left"
                            : "arrow.up.left.and.arrow.down.right"
                    )
                    .font(.caption.weight(.semibold))
                    .frame(width: 36, height: 30)
                    .background(.black.opacity(0.34), in: Capsule())
                }
                .accessibilityLabel(isVideoFullscreen ? "Exit full screen" : "Enter full screen")
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .padding(.top, 10)
        }
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .background(.black)
    }

    private var speedLabel: String {
        let speed = playbackSpeeds[playbackSpeedIndex]
        return speed == 1 ? "1x" : "\(speed.formatted())x"
    }

    private func cyclePlaybackSpeed() {
        playbackSpeedIndex = (playbackSpeedIndex + 1) % playbackSpeeds.count
        let speed = playbackSpeeds[playbackSpeedIndex]
        if track.source == .youtube {
            youtubePlayer.setPlaybackRate(speed)
        } else {
            audio.setPlaybackRate(Float(speed))
        }
    }

    private var playerControls: some View {
        VStack(spacing: 22) {
            VStack(spacing: 7) {
                customScrubber

                HStack {
                    Text(formatTime(currentTime))
                    Spacer()
                    Text("-\(formatTime(max(0, knownDuration - currentTime)))")
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(playerSecondaryForeground)
            }
            .padding(.top, 16)

            VStack(alignment: .leading, spacing: 4) {
                Text(track.title)
                    .font(.title2.bold())
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .foregroundStyle(playerForeground)
                    .frame(maxWidth: .infinity, alignment: .leading)

                Text(track.artist)
                    .font(.subheadline)
                    .lineLimit(1)
                    .foregroundStyle(playerSecondaryForeground)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            HStack(spacing: 0) {
                TrackFavoriteButton(track: track)
                    .foregroundStyle(playerForeground)
                    .frame(maxWidth: .infinity)

                Button(action: playPrevious) {
                    Image(systemName: "backward.end.fill")
                        .font(.title3)
                        .frame(maxWidth: .infinity, minHeight: 52)
                }
                .accessibilityLabel("Previous")

                Button(action: togglePlayback) {
                    Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 28, weight: .semibold))
                        .foregroundStyle(.black)
                        .frame(width: 64, height: 64)
                        .background(playerForeground, in: Circle())
                }
                .accessibilityLabel(isPlaying ? "Pause" : "Play")
                .disabled(track.source == .youtube && !youtubePlayer.isReady)

                Button {
                    audio.nextTrack()
                } label: {
                    Image(systemName: "forward.end.fill")
                        .font(.title3)
                        .frame(maxWidth: .infinity, minHeight: 52)
                }
                .accessibilityLabel("Next")

                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        audio.cycleRepeatMode()
                    }
                } label: {
                    Image(systemName: audio.repeatMode.systemImage)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(
                            audio.repeatMode == .off
                                ? playerSecondaryForeground
                                : playerForeground
                        )
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .overlay(alignment: .bottom) {
                            if audio.repeatMode != .off {
                                Circle().fill(playerForeground).frame(width: 4, height: 4).offset(y: -2)
                            }
                        }
                }
                .accessibilityLabel("Repeat \(audio.repeatMode.rawValue)")
            }
            .foregroundStyle(playerForeground)
            .buttonStyle(.plain)
            .padding(.vertical, 2)

            audioControlsRow

            if let error = youtubePlayer.errorMessage {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(playerSecondaryForeground)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
            }

            if track.source == .youtube,
                youtubePlayer.shouldOfferYouTubeFallback,
                let url = track.remoteURL
            {
                Link(destination: url) {
                    Label("Open in YouTube Music", systemImage: "arrow.up.right.square")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(playerForeground)
                }
            }

            bottomActionStrip
        }
        .padding(.horizontal, 22)
        .foregroundStyle(playerForeground)
        .buttonStyle(.plain)
    }

    private var customScrubber: some View {
        GeometryReader { geometry in
            let progress = min(max(currentTime / totalDuration, 0), 1)
            let thumbX = geometry.size.width * progress

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(playerForeground.opacity(0.28))
                    .frame(height: 3)

                Capsule()
                    .fill(playerForeground)
                    .frame(width: thumbX, height: 3)

                Circle()
                    .fill(playerForeground)
                    .frame(width: 11, height: 11)
                    .offset(x: min(max(thumbX - 5.5, 0), geometry.size.width - 11))
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        isSeeking = true
                        let fraction = min(
                            max(value.location.x / max(geometry.size.width, 1), 0), 1)
                        seekValue = totalDuration * fraction
                    }
                    .onEnded { value in
                        let fraction = min(
                            max(value.location.x / max(geometry.size.width, 1), 0), 1)
                        let target = totalDuration * fraction
                        isSeeking = false
                        seekValue = target
                        if track.source == .youtube {
                            youtubePlayer.seek(to: target)
                        } else {
                            audio.seek(to: target)
                        }
                    }
            )
            .accessibilityElement()
            .accessibilityLabel("Playback position")
            .accessibilityValue("\(formatTime(currentTime)) of \(formatTime(totalDuration))")
        }
        .frame(height: 22)
    }

    private var audioControlsRow: some View {
        HStack(spacing: 16) {
            Button {
                showEqualizer = true
            } label: {
                Image(systemName: "slider.vertical.3")
                    .font(.body.weight(.medium))
                    .frame(width: 38, height: 36)
            }
            .accessibilityLabel("Equalizer")

            SystemVolumeSlider(
                tintColor: theme.isLightAppearance ? .label : .white
            )
            .frame(maxWidth: .infinity)
            .frame(height: 30)

            StreamAirPlayRouteButton(
                tintColor: theme.isLightAppearance ? .label : .white
            )
                .frame(width: 38, height: 36)
                .accessibilityLabel("AirPlay")
        }
        .foregroundStyle(playerForeground)
    }

    private var bottomActionStrip: some View {
        HStack(spacing: 10) {
            Button {
                showAddToPlaylist = true
            } label: {
                Label("Add", systemImage: "plus")
                    .frame(maxWidth: .infinity, minHeight: 42)
            }
            .accessibilityLabel("Add to Playlist")

            Button {
                showTagEditor = true
            } label: {
                Label("Edit Tags", systemImage: "square.and.pencil")
                    .frame(maxWidth: .infinity, minHeight: 42)
            }

            ShareLink(
                item: track.shareText,
                subject: Text(track.title),
                preview: SharePreview(track.title)
            ) {
                Label("Share", systemImage: "square.and.arrow.up")
                    .frame(maxWidth: .infinity, minHeight: 42)
            }
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(playerForeground)
        .buttonStyle(.plain)
        .padding(.top, 2)
    }

    private var fallbackArtworkCard: some View {
        ArtworkView(track: track, size: 220, cornerRadius: 0)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.black)
    }

    private func togglePlayback() {
        if track.source == .youtube {
            youtubePlayer.isPlaying ? youtubePlayer.pause() : youtubePlayer.play()
        } else {
            audio.togglePlayPause()
        }
    }

    private func playPrevious() {
        let previousTrackID = audio.currentTrack?.id
        audio.previousTrack()
        if audio.currentTrack?.id == previousTrackID, track.source == .youtube {
            youtubePlayer.seek(to: 0)
        }
    }

    private func synchronizeStreamPlaybackState() {
        guard track.source == .youtube else { return }
        audio.updateStreamPlaybackState(
            for: track,
            isPlaying: youtubePlayer.isPlaying,
            currentTime: youtubePlayer.currentTime,
            duration: youtubePlayer.duration
        )
    }

    private func formatTime(_ seconds: Double) -> String {
        let total = Int(max(0, seconds))
        return total >= 3600
            ? String(format: "%d:%02d:%02d", total / 3600, (total % 3600) / 60, total % 60)
            : String(format: "%d:%02d", total / 60, total % 60)
    }
}

private struct SystemVolumeSlider: UIViewRepresentable {
    let tintColor: UIColor

    func makeUIView(context: Context) -> MPVolumeView {
        let volumeView = MPVolumeView()
        volumeView.showsRouteButton = false
        volumeView.showsVolumeSlider = true
        volumeView.tintColor = tintColor
        return volumeView
    }

    func updateUIView(_ uiView: MPVolumeView, context: Context) {
        uiView.tintColor = tintColor
    }
}

private struct StreamAirPlayRouteButton: UIViewRepresentable {
    let tintColor: UIColor

    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.tintColor = tintColor
        picker.activeTintColor = tintColor
        picker.prioritizesVideoDevices = false
        return picker
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {
        uiView.tintColor = tintColor
        uiView.activeTintColor = tintColor
    }
}

private struct YouTubeIframePlayer: UIViewRepresentable {
    private static let youtubeOrigin = "https://com.sandesholi.sangeetbox"
    private static let youtubeReferer = "\(youtubeOrigin)/"

    let videoID: String
    @ObservedObject var controller: YouTubePlayerController

    final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        var loadedVideoID: String?
        weak var webView: WKWebView?
        var didAttemptDirectFallback = false
        weak var controller: YouTubePlayerController?

        init(controller: YouTubePlayerController) {
            self.controller = controller
        }

        func userContentController(
            _ userContentController: WKUserContentController, didReceive message: WKScriptMessage
        ) {
            if let payload = message.body as? [String: Any],
                payload["type"] as? String == "loadFailure",
                let webView
            {
                loadDirectEmbedFallback(
                    in: webView,
                    error: NSError(
                        domain: "YouTubeIFrame", code: 1,
                        userInfo: [
                            NSLocalizedDescriptionKey: "The YouTube IFrame API failed to load."
                        ])
                )
                return
            }
            controller?.receive(message.body, videoID: loadedVideoID)
        }

        func webView(
            _ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
            withError error: Error
        ) {
            loadDirectEmbedFallback(in: webView, error: error)
        }

        func webView(
            _ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error
        ) {
            loadDirectEmbedFallback(in: webView, error: error)
        }

        private func loadDirectEmbedFallback(in webView: WKWebView, error: Error) {
            guard !didAttemptDirectFallback,
                let loadedVideoID,
                let request = YouTubeIframePlayer.directEmbedRequest(videoID: loadedVideoID)
            else {
                return
            }
            didAttemptDirectFallback = true
            print(
                "[YouTube IFrame] HTML load failed; trying direct embed for videoId=\(loadedVideoID): \(error.localizedDescription)"
            )
            webView.load(request)
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(controller: controller)
    }

    func makeUIView(context: Context) -> WKWebView {
        if let webView = controller.existingWebView(for: videoID) {
            let userContentController = webView.configuration.userContentController
            userContentController.removeScriptMessageHandler(forName: "youtubePlayer")
            userContentController.add(context.coordinator, name: "youtubePlayer")
            webView.navigationDelegate = context.coordinator
            context.coordinator.webView = webView
            context.coordinator.loadedVideoID = videoID
            return webView
        }

        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        let backgroundPlaybackScript = WKUserScript(
            source: """
                (function() {
                  Object.defineProperty(document, 'hidden', {
                    configurable: true,
                    get: function() { return false; }
                  });
                  Object.defineProperty(document, 'visibilityState', {
                    configurable: true,
                    get: function() { return 'visible'; }
                  });

                  var lifecycleEvents = [
                    'visibilitychange',
                    'webkitvisibilitychange',
                    'pagehide'
                  ];
                  var suppressLifecycleEvent = function(event) {
                    event.stopImmediatePropagation();
                    event.stopPropagation();
                  };

                  lifecycleEvents.forEach(function(eventName) {
                    document.addEventListener(eventName, suppressLifecycleEvent, true);
                    window.addEventListener(eventName, suppressLifecycleEvent, true);
                  });
                })();
                """,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false
        )
        config.userContentController.addUserScript(backgroundPlaybackScript)
        config.userContentController.add(context.coordinator, name: "youtubePlayer")

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.backgroundColor = .black
        webView.isOpaque = false
        webView.scrollView.isScrollEnabled = false
        webView.navigationDelegate = context.coordinator
        context.coordinator.webView = webView
        controller.attach(webView, videoID: videoID)
        context.coordinator.loadedVideoID = videoID
        webView.loadHTMLString(
            makeHTML(videoID: videoID),
            baseURL: URL(string: Self.youtubeReferer)
        )
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        guard context.coordinator.loadedVideoID != videoID else { return }
        context.coordinator.loadedVideoID = videoID
        if context.coordinator.didAttemptDirectFallback {
            guard let request = Self.directEmbedRequest(videoID: videoID) else { return }
            webView.load(request)
        } else {
            controller.load(videoID: videoID)
        }
    }

    private func makeHTML(videoID: String) -> String {
        let safeID = videoID.filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
        return """
            <!DOCTYPE html>
            <html>
            <head>
            <meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=1.0, user-scalable=no">
            <meta name="referrer" content="strict-origin-when-cross-origin">
            <style>
              html, body, #player { margin: 0; padding: 0; background: #000; width: 100%; height: 100%; overflow: hidden; }
            </style>
            <script src="https://www.youtube.com/iframe_api" onerror="window.webkit.messageHandlers.youtubePlayer.postMessage({type:'loadFailure'})"></script>
            </head>
            <body>
              <div id="player"></div>
              <script>
                var player;
                var playerReady = false;
                function sendMessage(message) {
                  window.webkit.messageHandlers.youtubePlayer.postMessage(message);
                }
                function onYouTubeIframeAPIReady() {
                  player = new YT.Player('player', {
                    width: '100%',
                    height: '100%',
                    videoId: '\(safeID)',
                    host: 'https://www.youtube-nocookie.com',
                    playerVars: {
                      autoplay: 1,
                      playsinline: 1,
                      controls: 0,
                      modestbranding: 1,
                      rel: 0,
                      enablejsapi: 1,
                      origin: '\(Self.youtubeOrigin)'
                    },
                    events: {
                      onReady: function() {
                        playerReady = true;
                        sendMessage({ type: 'ready', duration: player.getDuration() || 0 });
                        player.playVideo();
                      },
                      onStateChange: function(event) {
                        sendMessage({
                          type: 'state',
                          state: event.data,
                          currentTime: player.getCurrentTime() || 0,
                          duration: player.getDuration() || 0
                        });
                      },
                      onError: function(event) {
                        sendMessage({
                          type: 'error',
                          code: event.data,
                          videoId: player.getVideoData().video_id || '\(safeID)'
                        });
                      }
                    }
                  });
                }
                function playVideo() { if (playerReady) player.playVideo(); }
                function pauseVideo() { if (playerReady) player.pauseVideo(); }
                function stopVideo() { if (playerReady) player.stopVideo(); }
                function seekTo(seconds) { if (playerReady) player.seekTo(seconds, true); }
                function setPlaybackRate(rate) { if (playerReady) player.setPlaybackRate(rate); }
                function loadVideo(videoID) {
                  if (!playerReady) return;
                  player.loadVideoById(videoID);
                }
                setInterval(function() {
                  if (playerReady && player.getPlayerState() === 1) {
                    sendMessage({
                      type: 'time',
                      state: player.getPlayerState(),
                      currentTime: player.getCurrentTime() || 0,
                      duration: player.getDuration() || 0
                    });
                  }
                }, 1000);
              </script>
            </body>
            </html>
            """
    }

    private static func directEmbedRequest(videoID: String) -> URLRequest? {
        let safeID = videoID.filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
        guard !safeID.isEmpty else { return nil }

        var components = URLComponents()
        components.scheme = "https"
        components.host = "www.youtube-nocookie.com"
        components.path = "/embed/\(safeID)"
        components.queryItems = [
            URLQueryItem(name: "playsinline", value: "1"),
            URLQueryItem(name: "controls", value: "0"),
            URLQueryItem(name: "enablejsapi", value: "1"),
            URLQueryItem(name: "rel", value: "0"),
            URLQueryItem(name: "origin", value: youtubeOrigin),
        ]
        guard let url = components.url else { return nil }

        var request = URLRequest(url: url)
        request.setValue(youtubeReferer, forHTTPHeaderField: "Referer")
        return request
    }
}

@MainActor
final class YouTubePlayerController: ObservableObject, ActiveStreamPlaybackControlling {
    @Published private(set) var isReady = false
    @Published private(set) var isPlaying = false
    @Published private(set) var currentTime = 0.0
    @Published private(set) var duration = 0.0
    @Published private(set) var errorMessage: String?
    @Published private(set) var embedErrorCode: Int?
    @Published private(set) var endedPlaybackCount = 0

    private var webView: WKWebView?
    private var currentVideoID: String?

    var shouldOfferYouTubeFallback: Bool {
        guard let embedErrorCode else { return false }
        return [101, 150, 152].contains(embedErrorCode)
    }

    func attach(_ webView: WKWebView, videoID: String) {
        self.webView = webView
        currentVideoID = videoID
    }

    func existingWebView(for videoID: String) -> WKWebView? {
        guard currentVideoID == videoID else { return nil }
        return webView
    }

    func receive(_ body: Any, videoID: String?) {
        guard let message = body as? [String: Any],
            let type = message["type"] as? String
        else {
            return
        }

        if let value = message["currentTime"] as? NSNumber {
            currentTime = max(0, value.doubleValue)
        }
        if let value = message["duration"] as? NSNumber {
            duration = max(0, value.doubleValue)
        }

        switch type {
        case "ready":
            isReady = true
            embedErrorCode = nil
            errorMessage = nil
        case "state", "time":
            guard let state = (message["state"] as? NSNumber)?.intValue else { return }
            let wasPlaying = isPlaying
            switch state {
            case 1:
                isPlaying = true
            case 2, 0:
                isPlaying = false
            case 3:
                break
            default:
                isPlaying = false
            }
            if state == 0 && wasPlaying {
                endedPlaybackCount += 1
            }
        case "error":
            let rawCode = message["code"]
            let code = (rawCode as? NSNumber)?.intValue
            let failedVideoID =
                message["videoId"] as? String ?? videoID ?? currentVideoID ?? "unknown"
            print(
                "[YouTube IFrame] onError code=\(String(describing: rawCode ?? "unknown")), videoId=\(failedVideoID)"
            )
            embedErrorCode = code
            errorMessage =
                shouldOfferYouTubeFallback
                ? "This video can't be played in the embedded player."
                : "YouTube couldn't play this video\(code.map { " (error \($0))" } ?? "")."
            isPlaying = false
        default:
            break
        }
    }

    func play() {
        evaluate("playVideo()")
    }

    func remotePlay() {
        play()
    }

    func pause() {
        evaluate("pauseVideo()")
    }

    func remotePause() {
        pause()
    }

    func remoteStop() {
        if let webView {
            webView.evaluateJavaScript("window.stopVideo()")
            webView.stopLoading()
            webView.configuration.userContentController.removeScriptMessageHandler(forName: "youtubePlayer")
            webView.navigationDelegate = nil
            webView.loadHTMLString("", baseURL: nil)
        }
        self.webView = nil
        currentVideoID = nil
        isReady = false
        isPlaying = false
        currentTime = 0
        duration = 0
        errorMessage = nil
        embedErrorCode = nil
    }

    func seek(to seconds: Double) {
        evaluate("seekTo(\(max(0, seconds)))")
    }

    func remoteSeek(to seconds: Double) {
        seek(to: seconds)
    }

    func setPlaybackRate(_ rate: Double) {
        evaluate("setPlaybackRate(\(rate))")
    }

    func load(videoID: String) {
        guard
            videoID.unicodeScalars.allSatisfy({
                CharacterSet.alphanumerics.contains($0) || $0 == "-" || $0 == "_"
            })
        else {
            errorMessage = "This YouTube video link is invalid."
            return
        }
        isReady = false
        isPlaying = false
        currentTime = 0
        duration = 0
        embedErrorCode = nil
        errorMessage = nil
        currentVideoID = videoID
        evaluate("loadVideo('\(videoID)')")
    }

    private func evaluate(_ expression: String) {
        webView?.evaluateJavaScript("window.\(expression)")
    }
}

private struct SpotifyEmbedWebView: UIViewRepresentable {
    let embedURL: URL

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.backgroundColor = .clear
        webView.isOpaque = false
        webView.scrollView.isScrollEnabled = false
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        if webView.url != embedURL {
            webView.load(URLRequest(url: embedURL))
        }
    }
}

@MainActor
private final class NetworkStatusMonitor: ObservableObject {
    @Published var isConnected = true

    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "com.sandesholi.sangeetbox.network")

    init() {
        monitor.pathUpdateHandler = { [weak self] path in
            let connected = (path.status == .satisfied)
            Task { @MainActor in
                self?.isConnected = connected
            }
        }
        monitor.start(queue: queue)
    }

    deinit {
        monitor.cancel()
    }
}
