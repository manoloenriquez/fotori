import Foundation
import ImageIO
import SwiftUI
import UIKit

/// Downsampled image loading with an in-memory cache. Never decodes a full-resolution
/// photo: every request states the largest pixel size it needs, and ImageIO produces an
/// EXIF-rotated thumbnail at that size. SwiftUI cancels a cell's task when it scrolls away,
/// and the decode checks for cancellation before doing work, so the grid stays bounded.
final class ImageLoader {
    static let thumbnailPixelSize = PhotoFileStore.thumbnailMaxPixelSize

    private let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 96 * 1024 * 1024
        return cache
    }()
    private var inFlight: [String: Task<UIImage?, Never>] = [:]

    init() {
        NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { [cache] _ in
            cache.removeAllObjects()
        }
    }

    func cachedImage(for url: URL, maxPixelSize: Int) -> UIImage? {
        cache.object(forKey: Self.key(url, maxPixelSize))
    }

    func image(for url: URL, maxPixelSize: Int) async -> UIImage? {
        let key = Self.key(url, maxPixelSize)
        if let cached = cache.object(forKey: key) { return cached }
        if let task = inFlight[key.description] { return await task.value }
        let task = Task { await Self.decode(url: url, maxPixelSize: maxPixelSize) }
        inFlight[key.description] = task
        let image = await task.value
        inFlight[key.description] = nil
        if let image {
            cache.setObject(image, forKey: key, cost: Int(image.size.width * image.size.height * image.scale * image.scale * 4))
        }
        return image
    }

    func prefetch(_ url: URL, maxPixelSize: Int) {
        Task { _ = await image(for: url, maxPixelSize: maxPixelSize) }
    }

    func removeCached(for url: URL) {
        for size in [Self.thumbnailPixelSize, 1600, 2400] {
            cache.removeObject(forKey: Self.key(url, size))
        }
    }

    private static func key(_ url: URL, _ size: Int) -> NSString {
        "\(url.path(percentEncoded: false))#\(size)" as NSString
    }

    @concurrent
    nonisolated private static func decode(url: URL, maxPixelSize: Int) async -> UIImage? {
        guard !Task.isCancelled else { return nil }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: cgImage)
    }
}

/// A cell-sized image that loads lazily and cancels when it scrolls away.
struct LoadedImage: View {
    @Environment(AppEnvironment.self) private var environment
    let url: URL
    let maxPixelSize: Int
    var contentMode: ContentMode = .fill

    @State private var image: UIImage?

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
            } else {
                Color(white: 0.15)
            }
        }
        .task(id: url) {
            if let cached = environment.imageLoader.cachedImage(for: url, maxPixelSize: maxPixelSize) {
                image = cached
                return
            }
            image = await environment.imageLoader.image(for: url, maxPixelSize: maxPixelSize)
        }
    }
}
