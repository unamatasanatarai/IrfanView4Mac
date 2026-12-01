import Foundation

/// Thread-safe least-recently-used cache bounded by total cost (bytes).
public final class LRUCache<Key: Hashable, Value> {
    private struct Entry {
        var value: Value
        var cost: Int
    }

    public let capacity: Int
    private var entries: [Key: Entry] = [:]
    private var order: [Key] = []
    private let lock = NSLock()
    public private(set) var totalCost = 0

    public init(capacity: Int) {
        self.capacity = capacity
    }

    public var count: Int { lock.lock(); defer { lock.unlock() }; return entries.count }

    public func value(for key: Key) -> Value? {
        lock.lock(); defer { lock.unlock() }
        guard let entry = entries[key] else { return nil }
        touch(key)
        return entry.value
    }

    public func insert(_ value: Value, for key: Key, cost: Int) {
        lock.lock(); defer { lock.unlock() }
        removeLocked(key)
        entries[key] = Entry(value: value, cost: cost)
        order.append(key)
        totalCost += cost
        evict()
    }

    public func remove(_ key: Key) {
        lock.lock(); defer { lock.unlock() }
        removeLocked(key)
    }

    public func removeAll() {
        lock.lock(); defer { lock.unlock() }
        entries = [:]
        order = []
        totalCost = 0
    }

    private func touch(_ key: Key) {
        order.removeAll { $0 == key }
        order.append(key)
    }

    private func removeLocked(_ key: Key) {
        guard let old = entries.removeValue(forKey: key) else { return }
        totalCost -= old.cost
        order.removeAll { $0 == key }
    }

    /// Drops the oldest entries until under capacity, always keeping the newest one.
    private func evict() {
        while totalCost > capacity, order.count > 1 {
            removeLocked(order[0])
        }
    }
}

/// Decodes images off the main thread, caches them and coalesces duplicate requests.
/// Completions always run on the main thread.
public final class ImageLoader {
    public typealias Completion = (Result<DecodedImage, Error>) -> Void

    public static let shared = ImageLoader(capacityBytes: automaticCapacity(physicalMemory: ProcessInfo.processInfo.physicalMemory))

    /// Cache size for decoded images: 1/8 of the Mac's memory, between 256 MB and 1 GB.
    public static func automaticCapacity(physicalMemory: UInt64) -> Int {
        let mb = 1 << 20
        return min(1024 * mb, max(256 * mb, Int(physicalMemory / 8)))
    }

    public let cache: LRUCache<URL, DecodedImage>
    private let queue = DispatchQueue(label: "image-decode", qos: .userInitiated, attributes: .concurrent)
    private var waiting: [URL: [Completion]] = [:]

    public init(capacityBytes: Int) {
        cache = LRUCache(capacity: capacityBytes)
    }

    public func cached(_ url: URL) -> DecodedImage? {
        cache.value(for: url)
    }

    public func load(_ url: URL, completion: @escaping Completion) {
        if let hit = cache.value(for: url) { return completion(.success(hit)) }
        let alreadyLoading = waiting[url] != nil
        waiting[url, default: []].append(completion)
        if !alreadyLoading { decode(url) }
    }

    public func preload(_ urls: [URL]) {
        for url in urls where cache.value(for: url) == nil && waiting[url] == nil {
            load(url) { _ in }
        }
    }

    public func invalidate(_ url: URL) {
        cache.remove(url)
    }

    private func decode(_ url: URL) {
        queue.async { [weak self] in
            let result = Result { try ImageDecoder.decode(url) }
            DispatchQueue.main.async { self?.finish(url, result) }
        }
    }

    func finish(_ url: URL, _ result: Result<DecodedImage, Error>) {
        if case .success(let image) = result {
            cache.insert(image, for: url, cost: image.cgImage.bytesPerRow * image.cgImage.height)
        }
        let completions = waiting.removeValue(forKey: url) ?? []
        completions.forEach { $0(result) }
    }
}
