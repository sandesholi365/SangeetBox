import CryptoKit
import Foundation

struct DuplicateScanResult: Sendable {
    let hashesByTrackID: [UUID: String]
    let duplicateGroups: [[UUID]]
    let scannedFileCount: Int
    let failureMessages: [String]
}

private struct DuplicateScanCandidate: Sendable {
    let trackID: UUID
    let fileName: String
    let fileURL: URL
}

enum DuplicateReviewService {
    @MainActor
    static func scan(tracks: [Track]) async throws -> DuplicateScanResult {
        let candidates = tracks.compactMap { track -> DuplicateScanCandidate? in
            guard !track.fileName.isEmpty, !track.fileName.hasPrefix("remote:") else {
                return nil
            }
            return DuplicateScanCandidate(
                trackID: track.id,
                fileName: track.fileName,
                fileURL: track.localURL
            )
        }

        let worker = Task.detached(priority: .utility) {
            () throws -> DuplicateScanResult in
            var hashesByTrackID: [UUID: String] = [:]
            var trackIDsByHash: [String: [UUID]] = [:]
            var scannedFileCount = 0
            var failureMessages: [String] = []

            for candidate in candidates {
                try Task.checkCancellation()
                guard FileManager.default.fileExists(atPath: candidate.fileURL.path) else {
                    continue
                }

                scannedFileCount += 1
                do {
                    let hash = try await Self.sha256(for: candidate.fileURL)
                    hashesByTrackID[candidate.trackID] = hash
                    trackIDsByHash[hash, default: []].append(candidate.trackID)
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    failureMessages.append("\(candidate.fileName): \(error.localizedDescription)")
                }
            }

            return DuplicateScanResult(
                hashesByTrackID: hashesByTrackID,
                duplicateGroups: trackIDsByHash.values.filter { $0.count > 1 },
                scannedFileCount: scannedFileCount,
                failureMessages: failureMessages
            )
        }

        return try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: {
            worker.cancel()
        }
    }

    private nonisolated static func sha256(for url: URL) async throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }

        var hasher = SHA256()
        while let data = try handle.read(upToCount: 1024 * 1024), !data.isEmpty {
            try Task.checkCancellation()
            hasher.update(data: data)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
