import Foundation
import AVFoundation
import UIKit

@MainActor
enum ArtworkService {
    private static let cache: NSCache<NSUUID, UIImage> = {
        let cache = NSCache<NSUUID, UIImage>()
        cache.totalCostLimit = 32 * 1024 * 1024
        cache.countLimit = 64
        return cache
    }()
    private static let maxPixelDimension: CGFloat = 1024

    static func image(for track: Track) -> UIImage? {
        guard let data = track.artworkData else {
            cache.removeObject(forKey: track.id as NSUUID)
            return nil
        }
        let key = track.id as NSUUID
        if let cached = cache.object(forKey: key) {
            return cached
        }
        guard let image = UIImage(data: data) else { return nil }
        cache.setObject(image, forKey: key, cost: memoryCost(of: image))
        return image
    }

    static func updateCache(for track: Track, data: Data?) {
        let key = track.id as NSUUID
        if let data, let compressed = normalizeArtworkData(data), let image = UIImage(data: compressed) {
            track.artworkData = compressed
            cache.setObject(image, forKey: key, cost: memoryCost(of: image))
        } else {
            track.artworkData = nil
            cache.removeObject(forKey: key)
        }
    }

    static func invalidate(for trackID: UUID) {
        cache.removeObject(forKey: trackID as NSUUID)
    }

    static func extractArtworkData(from asset: AVURLAsset) async -> Data? {
        if let common = try? await asset.load(.commonMetadata) {
            for item in common where item.commonKey == .commonKeyArtwork {
                if let data = try? await item.load(.dataValue),
                   let normalized = normalizeArtworkData(data) {
                    return normalized
                }
            }
        }

        // Fallback across format-specific metadata (e.g. ID3 APIC, iTunes covr)
        if let formats = try? await asset.load(.availableMetadataFormats) {
            for format in formats {
                guard let items = try? await asset.loadMetadata(for: format) else { continue }
                for item in items {
                    if item.commonKey == .commonKeyArtwork {
                        if let data = try? await item.load(.dataValue),
                           let normalized = normalizeArtworkData(data) {
                            return normalized
                        }
                    }
                }
            }
        }

        return nil
    }

    static func normalizeArtworkData(_ rawData: Data) -> Data? {
        guard let source = UIImage(data: rawData) else { return nil }
        let resized = downscaleIfNeeded(source, maxDimension: maxPixelDimension)
        return resized.jpegData(compressionQuality: 0.82)
    }

    private static func memoryCost(of image: UIImage) -> Int {
        guard let cgImage = image.cgImage else { return 1 }
        return cgImage.bytesPerRow * cgImage.height
    }

    private static func downscaleIfNeeded(_ image: UIImage, maxDimension: CGFloat) -> UIImage {
        let size = image.size
        let longest = max(size.width, size.height)
        guard longest > maxDimension, longest > 0 else { return image }

        let scale = maxDimension / longest
        let targetSize = CGSize(width: size.width * scale, height: size.height * scale)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: targetSize, format: format)
        return renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: targetSize))
        }
    }
}
