import Foundation
import SwiftData
import Network
import WebKit

private enum OfflineCacheError: LocalizedError {
    case fileSizeUnavailable
    case fileTooLarge
    case unableToMakeRoom

    var errorDescription: String? {
        switch self {
        case .fileSizeUnavailable:
            "The downloaded audio file size couldn't be checked."
        case .fileTooLarge:
            "This audio file is larger than the offline cache limit."
        case .unableToMakeRoom:
            "The 512 MB offline storage limit is full. Remove saved songs to make room; existing offline copies were kept."
        }
    }
}

@MainActor
final class OfflineCacheService: ObservableObject {
    @Published private(set) var isOnline = true
    @Published private(set) var cachingTrackIDs: Set<UUID> = []
    @Published private(set) var cachedAudioCount = 0
    @Published private(set) var cachedAudioBytes: Int64 = 0
    @Published private(set) var cacheNotice: String?

    static let maximumAudioCacheBytes: Int64 = 512 * 1024 * 1024
    private let fileManager = FileManager.default
    private nonisolated let monitor = NWPathMonitor()
    private let monitorQueue = DispatchQueue(label: "com.sandesholi.sangeetbox.offlinecache.network")
    private let maximumConcurrentDownloads = 2
    private var activeTasks: [UUID: Task<Void, Never>] = [:]
    private var queuedTracks: [Track] = []
    private var queuedTrackIDs: Set<UUID> = []
    private var queuedTrackIndex = 0
    private let excludedTrackIDsDefaultsKey = "sangeetbox.offlineCache.excludedTrackIDs"
    private var excludedTrackIDs: Set<UUID> = []

    /// App-owned offline audio cache (excluded from iCloud backups and not purged like `Caches/`).
    var cacheDirectory: URL {
        let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return appSupport.appendingPathComponent("SangeetBox/OfflineCache", isDirectory: true)
    }

    init() {
        ensureCacheDirectoryExists()
        excludedTrackIDs = Set(
            (UserDefaults.standard.stringArray(forKey: excludedTrackIDsDefaultsKey) ?? [])
                .compactMap(UUID.init(uuidString:))
        )
        refreshCacheStats()
        if cachedAudioBytes > Self.maximumAudioCacheBytes {
            cacheNotice = "Existing offline audio exceeds the 512 MB limit. Saved copies were kept; new downloads are paused until space is freed."
        }
        startNetworkMonitoring()
    }

    deinit {
        monitor.cancel()
    }

    // MARK: - Network Monitoring

    private func startNetworkMonitoring() {
        monitor.pathUpdateHandler = { [weak self] path in
            let online = (path.status == .satisfied)
            Task { @MainActor in
                guard let self else { return }
                let wasOnline = self.isOnline
                self.isOnline = online
                if online && !wasOnline {
                    self.startQueuedDownloads()
                }
            }
        }
        monitor.start(queue: monitorQueue)
    }

    // MARK: - Cache Paths & Eligibility

    /// Returns the local cached URL for a direct-audio remote track, if already downloaded.
    func cachedAudioURL(for track: Track) -> URL? {
        ensureCacheDirectoryExists()
        for ext in LibraryImporter.supportedExtensions {
            let candidate = cacheDirectory.appendingPathComponent("\(track.id.uuidString).\(ext)")
            if fileManager.fileExists(atPath: candidate.path) {
                return candidate
            }
        }
        return nil
    }

    func isAudioCached(for track: Track) -> Bool {
        cachedAudioURL(for: track) != nil
    }

    func cachedFileSize(for track: Track) -> Int64 {
        let url: URL?
        if track.isDownloaded {
            url = track.localURL
        } else {
            url = cachedAudioURL(for: track)
        }
        guard let url,
              let values = try? url.resourceValues(forKeys: [.fileSizeKey]),
              let size = values.fileSize else {
            return 0
        }
        return Int64(size)
    }

    /// Only direct user-owned audio file URLs (MP3/M4A/FLAC/WAV/AAC/AIFF) may be cached offline.
    /// YouTube Music and Spotify tracks are strictly excluded to comply with ToS and App Store rules.
    static func isCacheableDirectAudioURL(for track: Track) -> Bool {
        guard track.source == .local,
              !track.isDownloaded,
              let url = track.remoteURL,
              let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http" else {
            return false
        }
        let ext = url.pathExtension.lowercased()
        return LibraryImporter.supportedExtensions.contains(ext)
    }

    /// Best playable local URL (imported Documents file first, then offline cache).
    func bestLocalPlayableURL(for track: Track) -> URL? {
        if track.isDownloaded {
            return track.localURL
        }
        guard let url = cachedAudioURL(for: track) else { return nil }
        return url
    }

    // MARK: - Automatic Caching

    /// Automatically caches any eligible direct-audio tracks when online.
    func cacheEligibleTracks(_ tracks: [Track]) {
        guard isOnline else { return }
        for track in tracks {
            enqueueCacheIfEligible(track)
        }
        startQueuedDownloads()
    }

    func cacheTrackIfEligible(_ track: Track) {
        guard isOnline,
              Self.isCacheableDirectAudioURL(for: track),
              !excludedTrackIDs.contains(track.id),
              !isAudioCached(for: track),
              activeTasks[track.id] == nil,
              !queuedTrackIDs.contains(track.id),
              !cachingTrackIDs.contains(track.id) else {
            return
        }

        queuedTracks.append(track)
        queuedTrackIDs.insert(track.id)
        startQueuedDownloads()
    }

    func saveOfflineCopy(for track: Track) {
        excludedTrackIDs.remove(track.id)
        persistExcludedTrackIDs()
        cacheTrackIfEligible(track)
    }

    func removeOfflineCopy(for track: Track) {
        excludedTrackIDs.insert(track.id)
        persistExcludedTrackIDs()
        cancelDownload(for: track.id)
        removeCachedAudio(for: track.id)
    }

    private func enqueueCacheIfEligible(_ track: Track) {
        guard isOnline,
              Self.isCacheableDirectAudioURL(for: track),
              !excludedTrackIDs.contains(track.id),
              !isAudioCached(for: track),
              activeTasks[track.id] == nil,
              !queuedTrackIDs.contains(track.id),
              !cachingTrackIDs.contains(track.id) else {
            return
        }
        queuedTracks.append(track)
        queuedTrackIDs.insert(track.id)
    }

    private func startQueuedDownloads() {
        guard isOnline else { return }
        guard cachedAudioBytes < Self.maximumAudioCacheBytes else {
            cacheNotice = OfflineCacheError.unableToMakeRoom.localizedDescription
            return
        }

        while activeTasks.count < maximumConcurrentDownloads,
              let track = nextQueuedTrack() {
            guard isOnline,
                  Self.isCacheableDirectAudioURL(for: track),
                  let remoteURL = track.remoteURL,
                  !isAudioCached(for: track),
                  activeTasks[track.id] == nil else {
                continue
            }
            startDownload(for: track, from: remoteURL)
        }
    }

    private func nextQueuedTrack() -> Track? {
        while queuedTrackIndex < queuedTracks.count {
            let track = queuedTracks[queuedTrackIndex]
            queuedTrackIndex += 1
            guard queuedTrackIDs.remove(track.id) != nil else { continue }
            return track
        }

        queuedTracks.removeAll(keepingCapacity: true)
        queuedTrackIndex = 0
        return nil
    }

    private func startDownload(for track: Track, from remoteURL: URL) {
        let trackID = track.id
        cachingTrackIDs.insert(trackID)

        let task = Task { [weak self] in
            defer {
                Task { @MainActor in
                    guard let self else { return }
                    self.cachingTrackIDs.remove(trackID)
                    self.activeTasks[trackID] = nil
                    self.refreshCacheStats()
                    self.startQueuedDownloads()
                }
            }

            do {
                let (tempURL, response) = try await URLSession.shared.download(from: remoteURL)
                try Task.checkCancellation()

                guard let http = response as? HTTPURLResponse,
                      (200...299).contains(http.statusCode) else {
                    if let status = (response as? HTTPURLResponse)?.statusCode {
                        await MainActor.run {
                            self?.cacheNotice = "The audio server returned HTTP \(status); the track wasn't cached."
                        }
                    }
                    return
                }

                await MainActor.run {
                    guard let self, !Task.isCancelled else { return }
                    do {
                        try self.storeDownloadedFile(tempURL, for: track, from: remoteURL)
                    } catch {
                        self.cacheNotice = "Couldn't cache \(track.title): \(error.localizedDescription)"
                    }
                }
            } catch is CancellationError {
            } catch let error as URLError where error.code == .cancelled {
            } catch {
                await MainActor.run {
                    self?.cacheNotice = "Offline audio download failed for \(track.title): \(error.localizedDescription)"
                }
            }
        }

        activeTasks[track.id] = task
    }

    // MARK: - Immediate Cleanup on Removal

    /// Immediately removes every local/cached artifact for a track:
    /// active download task, cached offline audio, imported local file (if present),
    /// in-memory artwork cache, HTTP URLCache entry, external artwork blob, and SwiftData record.
    func deleteTrackPermanently(
        _ track: Track,
        remainingTracks: [Track],
        audio: AudioEngineManager,
        context: ModelContext
    ) {
        let deletedSource = track.source
        let deletedRemoteURL = track.remoteURL
        excludedTrackIDs.remove(track.id)
        persistExcludedTrackIDs()

        // 1. Cancel any active download task for this track.
        cancelDownload(for: track.id)

        // 2. Remove from queue and stop if playing.
        audio.removeFromQueue(track: track)

        // 3. Remove cached offline audio file(s).
        removeCachedAudio(for: track.id)

        // 4. Remove imported device file in Documents if it exists.
        if track.isDownloaded {
            try? fileManager.removeItem(at: track.localURL)
        }

        // 5. Clear artwork memory cache and externalStorage blob.
        ArtworkService.invalidate(for: track.id)
        track.artworkData = nil

        // 6. Remove URLCache entry for this track's remote URL if cached.
        if let deletedRemoteURL {
            URLCache.shared.removeCachedResponse(for: URLRequest(url: deletedRemoteURL))
        }

        // 7. Delete from SwiftData and persist immediately.
        context.delete(track)
        try? context.save()

        // 8. If that was the last track from a streaming source, clear WebView disk/memory cache.
        if deletedSource != .local {
            let stillHasSource = remainingTracks.contains { $0.id != track.id && $0.source == deletedSource }
            if !stillHasSource {
                clearWebViewCaches()
            }
        }

        refreshCacheStats()
    }

    func cancelDownload(for trackID: UUID) {
        queuedTrackIDs.remove(trackID)
        if let task = activeTasks[trackID] {
            task.cancel()
        } else {
            cachingTrackIDs.remove(trackID)
        }
    }

    func removeCachedAudio(for trackID: UUID) {
        ensureCacheDirectoryExists()
        var removalError: Error?
        for ext in LibraryImporter.supportedExtensions {
            let fileURL = cacheDirectory.appendingPathComponent("\(trackID.uuidString).\(ext)")
            if fileManager.fileExists(atPath: fileURL.path) {
                do {
                    try fileManager.removeItem(at: fileURL)
                } catch {
                    removalError = removalError ?? error
                }
            }
        }
        refreshCacheStats()
        if let removalError {
            cacheNotice = "Couldn't remove offline audio: \(removalError.localizedDescription)"
        }
    }

    /// Removes offline copies and web caches without deleting imported files in `Documents/`.
    func clearAllOfflineCopies() {
        let cachedTrackIDs = (try? fileManager.contentsOfDirectory(
            at: cacheDirectory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ))?.compactMap { UUID(uuidString: $0.deletingPathExtension().lastPathComponent) } ?? []
        excludedTrackIDs.formUnion(activeTasks.keys)
        excludedTrackIDs.formUnion(queuedTrackIDs)
        excludedTrackIDs.formUnion(cachedTrackIDs)
        persistExcludedTrackIDs()

        for task in activeTasks.values {
            task.cancel()
        }
        queuedTracks.removeAll()
        queuedTrackIDs.removeAll()
        queuedTrackIndex = 0
        cacheNotice = nil

        if fileManager.fileExists(atPath: cacheDirectory.path) {
            do {
                try fileManager.removeItem(at: cacheDirectory)
                cacheNotice = nil
            } catch {
                cacheNotice = "Couldn't clear offline audio: \(error.localizedDescription)"
            }
        }
        ensureCacheDirectoryExists()
        URLCache.shared.removeAllCachedResponses()
        clearWebViewCaches()
        refreshCacheStats()
    }

    func clearWebViewCaches() {
        let types: Set<String> = [
            WKWebsiteDataTypeDiskCache,
            WKWebsiteDataTypeMemoryCache,
            WKWebsiteDataTypeOfflineWebApplicationCache
        ]
        WKWebsiteDataStore.default().fetchDataRecords(ofTypes: types) { records in
            WKWebsiteDataStore.default().removeData(ofTypes: types, for: records) { }
        }
    }

    // MARK: - Stats & Directory Setup

    func refreshCacheStats() {
        ensureCacheDirectoryExists()
        guard let files = try? fileManager.contentsOfDirectory(
            at: cacheDirectory,
            includingPropertiesForKeys: [.fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else {
            cachedAudioCount = 0
            cachedAudioBytes = 0
            return
        }

        var count = 0
        var totalBytes: Int64 = 0
        for file in files {
            guard LibraryImporter.supportedExtensions.contains(file.pathExtension.lowercased()) else { continue }
            count += 1
            if let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                totalBytes += Int64(size)
            }
        }
        cachedAudioCount = count
        cachedAudioBytes = totalBytes
    }

    func formattedBytes(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    func dismissCacheNotice() {
        cacheNotice = nil
    }

    private func persistExcludedTrackIDs() {
        UserDefaults.standard.set(
            excludedTrackIDs.map(\.uuidString).sorted(),
            forKey: excludedTrackIDsDefaultsKey
        )
    }

    private func storeDownloadedFile(_ tempURL: URL, for track: Track, from remoteURL: URL) throws {
        let attributes = try fileManager.attributesOfItem(atPath: tempURL.path)
        guard let size = (attributes[.size] as? NSNumber)?.int64Value else {
            throw OfflineCacheError.fileSizeUnavailable
        }
        guard size <= Self.maximumAudioCacheBytes else {
            throw OfflineCacheError.fileTooLarge
        }

        try ensureCacheCapacity(for: size)
        let destination = cacheDirectory.appendingPathComponent(
            "\(track.id.uuidString).\(remoteURL.pathExtension.lowercased())"
        )
        try fileManager.moveItem(at: tempURL, to: destination)
        var resourceValues = URLResourceValues()
        resourceValues.isExcludedFromBackup = true
        var mutableURL = destination
        try? mutableURL.setResourceValues(resourceValues)

        refreshCacheStats()
    }

    private func ensureCacheCapacity(for incomingSize: Int64) throws {
        guard incomingSize >= 0, incomingSize <= Self.maximumAudioCacheBytes else {
            throw OfflineCacheError.fileTooLarge
        }
        let urls = try fileManager.contentsOfDirectory(
            at: cacheDirectory,
            includingPropertiesForKeys: [.fileSizeKey],
            options: [.skipsHiddenFiles]
        )

        var totalBytes: Int64 = 0
        for url in urls where LibraryImporter.supportedExtensions.contains(url.pathExtension.lowercased()) {
            let values = try url.resourceValues(forKeys: [.fileSizeKey])
            guard let fileSize = values.fileSize else {
                throw OfflineCacheError.fileSizeUnavailable
            }
            totalBytes += Int64(fileSize)
        }

        guard totalBytes <= Self.maximumAudioCacheBytes - incomingSize else {
            throw OfflineCacheError.unableToMakeRoom
        }
    }

    private func ensureCacheDirectoryExists() {
        guard !fileManager.fileExists(atPath: cacheDirectory.path) else { return }
        try? fileManager.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var mutableURL = cacheDirectory
        try? mutableURL.setResourceValues(values)
    }
}
