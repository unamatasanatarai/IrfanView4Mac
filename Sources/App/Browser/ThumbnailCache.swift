import AppKit
import CryptoKit
import ImageIO

/// Thumbnails in memory and on disk. Disk entries are keyed by path, size, modification date and
/// thumbnail size, so a changed source file never shows a stale thumbnail.
/// Generation runs concurrently off the main thread; requests for items scrolled away can be cancelled.
public final class ThumbnailCache {
    public static let shared = ThumbnailCache(directory: ThumbnailCache.defaultDirectory())

    public let memory = LRUCache<String, CGImage>(capacity: 256 * 1_048_576)
    public let directory: URL?
    let queue: OperationQueue
    private var pending: [String: Operation] = [:]

    public init(directory: URL?) {
        self.directory = directory
        queue = OperationQueue()
        queue.maxConcurrentOperationCount = max(2, ProcessInfo.processInfo.activeProcessorCount)
        queue.qualityOfService = .userInitiated
        directory.map { try? FileManager.default.createDirectory(at: $0, withIntermediateDirectories: true) }
    }

    /// ~/Library/Application Support/<bundle id>/Thumbnails
    public static func defaultDirectory() -> URL? {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        return base?.appendingPathComponent(AppConfig.bundleIdentifier).appendingPathComponent("Thumbnails")
    }

    public static func key(for url: URL, maxPixel: Int) -> String {
        let attributes = FileAttributes(url: url)
        let stamp = attributes.modified?.timeIntervalSince1970 ?? 0
        let raw = "\(url.standardizedFileURL.path)|\(attributes.size)|\(stamp)|\(maxPixel)"
        return SHA256.hash(data: Data(raw.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    public func cached(_ url: URL, maxPixel: Int) -> CGImage? {
        memory.value(for: ThumbnailCache.key(for: url, maxPixel: maxPixel))
    }

    /// Delivers a thumbnail on the main thread (immediately when it is in memory).
    public func thumbnail(for url: URL, maxPixel: Int, completion: @escaping (CGImage?) -> Void) {
        let key = ThumbnailCache.key(for: url, maxPixel: maxPixel)
        if let hit = memory.value(for: key) { return completion(hit) }
        pending[key]?.cancel()
        let operation = BlockOperation()
        operation.addExecutionBlock { [weak self, weak operation] in
            guard let self = self, operation?.isCancelled == false else { return }
            let image = self.load(url, key: key, maxPixel: maxPixel)
            DispatchQueue.main.async { self.finish(key, image, operation: operation, completion: completion) }
        }
        pending[key] = operation
        queue.addOperation(operation)
    }

    func finish(_ key: String, _ image: CGImage?, operation: Operation?, completion: (CGImage?) -> Void) {
        if pending[key] === operation { pending[key] = nil }
        guard operation?.isCancelled != true else { return }
        completion(image)
    }

    public func cancel(_ url: URL, maxPixel: Int) {
        let key = ThumbnailCache.key(for: url, maxPixel: maxPixel)
        pending.removeValue(forKey: key)?.cancel()
    }

    /// Disk hit, or a freshly generated thumbnail (written back to disk).
    func load(_ url: URL, key: String, maxPixel: Int) -> CGImage? {
        let image = readDisk(key) ?? ThumbnailCache.generate(url, maxPixel: maxPixel).map { writeDisk($0, key: key) }
        image.map { memory.insert($0, for: key, cost: $0.bytesPerRow * $0.height) }
        return image
    }

    func diskURL(_ key: String) -> URL? {
        directory?.appendingPathComponent(key).appendingPathExtension("jpg")
    }

    func readDisk(_ key: String) -> CGImage? {
        guard let url = diskURL(key), let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    func writeDisk(_ image: CGImage, key: String) -> CGImage {
        guard Preferences.shared.value(PrefKeys.diskThumbnailCache), let url = diskURL(key) else { return image }
        try? ImageEncoder.write(image, to: url, format: .jpeg, options: EncodeOptions(quality: 0.8, keepMetadata: false))
        return image
    }

    /// Downsampled, EXIF-oriented thumbnail; small sizes may use the embedded EXIF thumbnail.
    public static func generate(_ url: URL, maxPixel: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageIfAbsent: true,
            kCGImageSourceCreateThumbnailFromImageAlways: maxPixel > 160,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// Drops the cached thumbnails (memory and disk) of these files so they are generated again.
    public func invalidate(_ urls: [URL], maxPixel: Int) {
        for url in urls {
            let key = ThumbnailCache.key(for: url, maxPixel: maxPixel)
            memory.remove(key)
            diskURL(key).map { try? FileManager.default.removeItem(at: $0) }
        }
    }

    /// Deletes every cached thumbnail.
    public func clear() {
        memory.removeAll()
        directory.map { dir in
            let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
            files.forEach { try? FileManager.default.removeItem(at: $0) }
        }
    }
}
