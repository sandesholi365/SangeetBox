import Foundation
import AVFoundation
import CryptoKit
import SwiftData

struct LocalAudioImportSummary: Sendable {
    var importedCount = 0
    var duplicateCount = 0
    var failureMessages: [String] = []

    var message: String {
        var lines = [
            "\(importedCount) song\(importedCount == 1 ? "" : "s") added.",
            "\(duplicateCount) exact duplicate\(duplicateCount == 1 ? "" : "s") skipped."
        ]

        if !failureMessages.isEmpty {
            lines.append(contentsOf: failureMessages.prefix(3))
            if failureMessages.count > 3 {
                lines.append("\(failureMessages.count - 3) additional issue\(failureMessages.count == 4 ? "" : "s").")
            }
        }

        return lines.joined(separator: "\n")
    }
}

@MainActor
enum LibraryImporter {
    static let supportedExtensions: Set<String> = ["mp3", "m4a", "flac", "wav", "aac", "aiff"]

    static func importFiles(from urls: [URL], context: ModelContext) async -> LocalAudioImportSummary {
        var summary = LocalAudioImportSummary()
        let existingTracks: [Track]
        do {
            existingTracks = try context.fetch(FetchDescriptor<Track>())
        } catch {
            summary.failureMessages.append("Couldn't check the existing library: \(error.localizedDescription)")
            return summary
        }

        var knownHashes = Set(existingTracks.filter(\.isDownloaded).compactMap(\.contentSHA256))
        var legacyTracksBySize: [Int64: [Track]] = [:]
        for track in existingTracks where track.contentSHA256 == nil && track.isDownloaded {
            if let size = fileSize(of: track.localURL) {
                legacyTracksBySize[size, default: []].append(track)
            }
        }

        var hashesImportedThisBatch = Set<String>()
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]

        for url in urls {
            let needsStop = url.startAccessingSecurityScopedResource()
            defer { if needsStop { url.stopAccessingSecurityScopedResource() } }

            let ext = url.pathExtension.lowercased()
            guard supportedExtensions.contains(ext) else {
                summary.failureMessages.append("\(url.lastPathComponent): Unsupported audio format.")
                continue
            }

            do {
                let contentHash = try await sha256(for: url)
                if knownHashes.contains(contentHash) || hashesImportedThisBatch.contains(contentHash) {
                    summary.duplicateCount += 1
                    continue
                }

                if let size = fileSize(of: url), let legacyCandidates = legacyTracksBySize[size] {
                    var isDuplicate = false
                    for candidate in legacyCandidates where candidate.contentSHA256 == nil {
                        do {
                            let candidateHash = try await sha256(for: candidate.localURL)
                            candidate.contentSHA256 = candidateHash
                            knownHashes.insert(candidateHash)
                            if candidateHash == contentHash {
                                isDuplicate = true
                            }
                        } catch {
                            summary.failureMessages.append(
                                "Couldn't compare \(candidate.fileName): \(error.localizedDescription)"
                            )
                        }
                    }
                    if isDuplicate {
                        summary.duplicateCount += 1
                        continue
                    }
                }

                var destination = docs.appendingPathComponent(url.lastPathComponent)
                if FileManager.default.fileExists(atPath: destination.path) {
                    let existingHash = try await sha256(for: destination)
                    if existingHash != contentHash {
                        destination = uniqueDestination(for: url, in: docs)
                        try FileManager.default.copyItem(at: url, to: destination)
                    }
                } else {
                    try FileManager.default.copyItem(at: url, to: destination)
                }

                let wasImported = try await addTrackIfNeeded(
                    at: destination,
                    fallbackFileName: url.lastPathComponent,
                    contentSHA256: contentHash,
                    context: context
                )
                if wasImported {
                    summary.importedCount += 1
                    knownHashes.insert(contentHash)
                    hashesImportedThisBatch.insert(contentHash)
                } else {
                    summary.duplicateCount += 1
                }
            } catch {
                summary.failureMessages.append("\(url.lastPathComponent): \(error.localizedDescription)")
            }
        }

        do {
            try context.save()
        } catch {
            summary.failureMessages.append("Couldn't save the imported songs: \(error.localizedDescription)")
        }
        return summary
    }

    static func scanDocumentsFolder(context: ModelContext) async {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        for file in filesRecursively(in: docs) {
            guard supportedExtensions.contains(file.pathExtension.lowercased()),
                  (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else {
                continue
            }
            _ = try? await addTrackIfNeeded(at: file, context: context)
        }
        await backfillMissingArtwork(context: context)
        try? context.save()
    }

    private nonisolated static func filesRecursively(in directory: URL) -> [URL] {
        guard let enumerator = FileManager.default.enumerator(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }

        var files: [URL] = []
        while let file = enumerator.nextObject() as? URL {
            files.append(file)
        }
        return files
    }

    private static func addTrackIfNeeded(
        at url: URL,
        fallbackFileName: String? = nil,
        contentSHA256: String? = nil,
        context: ModelContext
    ) async throws -> Bool {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let fileName = relativePath(of: url, in: docs)
        let descriptor = FetchDescriptor<Track>(predicate: #Predicate { $0.fileName == fileName })
        let existingTracks = try context.fetch(descriptor)
        if let existing = existingTracks.first {
            if existing.contentSHA256 == nil {
                existing.contentSHA256 = contentSHA256
            }
            return false
        }

        let asset = AVURLAsset(url: url)
        var title = (fallbackFileName.map { URL(fileURLWithPath: $0).deletingPathExtension().lastPathComponent })
            ?? url.deletingPathExtension().lastPathComponent
        var artist = "Unknown Artist"
        var album = "Unknown Album"
        var genre: String?
        let durationSeconds = (try? await asset.load(.duration).seconds) ?? 0

        if let metadata = try? await asset.load(.commonMetadata) {
            for item in metadata {
                guard let key = item.commonKey else { continue }
                if let value = try? await item.load(.stringValue), !value.isEmpty {
                    switch key {
                    case .commonKeyTitle: title = value
                    case .commonKeyArtist: artist = value
                    case .commonKeyAlbumName: album = value
                    case .commonKeyType: genre = value
                    default: break
                    }
                }
            }
        }

        let artworkData = await ArtworkService.extractArtworkData(from: asset)

        let track = Track(
            title: title,
            artist: artist,
            album: album,
            fileName: fileName,
            duration: durationSeconds.isFinite ? durationSeconds : 0,
            artworkData: artworkData,
            genre: genre,
            contentSHA256: contentSHA256
        )
        context.insert(track)
        return true
    }

    private static func relativePath(of fileURL: URL, in directory: URL) -> String {
        let directoryPath = directory.standardizedFileURL.path
        let filePath = fileURL.standardizedFileURL.path
        let prefix = directoryPath.hasSuffix("/") ? directoryPath : directoryPath + "/"
        guard filePath.hasPrefix(prefix) else { return fileURL.lastPathComponent }
        return String(filePath.dropFirst(prefix.count))
    }

    private static func fileSize(of url: URL) -> Int64? {
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize else { return nil }
        return Int64(size)
    }

    private static func uniqueDestination(for sourceURL: URL, in directory: URL) -> URL {
        let baseName = sourceURL.deletingPathExtension().lastPathComponent
        let fileExtension = sourceURL.pathExtension
        var suffix = 2
        var destination: URL

        repeat {
            let filename = fileExtension.isEmpty
                ? "\(baseName) \(suffix)"
                : "\(baseName) \(suffix).\(fileExtension)"
            destination = directory.appendingPathComponent(filename)
            suffix += 1
        } while FileManager.default.fileExists(atPath: destination.path)

        return destination
    }

    private nonisolated static func sha256(for url: URL) async throws -> String {
        try await Task.detached(priority: .utility) {
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }

            var hasher = SHA256()
            while let data = try handle.read(upToCount: 1024 * 1024), !data.isEmpty {
                hasher.update(data: data)
            }
            return hasher.finalize().map { String(format: "%02x", $0) }.joined()
        }.value
    }

    private static func backfillMissingArtwork(context: ModelContext) async {
        let descriptor = FetchDescriptor<Track>(predicate: #Predicate { $0.artworkData == nil })
        guard let tracks = try? context.fetch(descriptor), !tracks.isEmpty else { return }

        for track in tracks where track.isDownloaded {
            let asset = AVURLAsset(url: track.localURL)
            if let data = await ArtworkService.extractArtworkData(from: asset) {
                ArtworkService.updateCache(for: track, data: data)
            }
        }
    }
}
