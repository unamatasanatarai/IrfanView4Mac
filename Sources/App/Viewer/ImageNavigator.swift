import Foundation

public enum NavigationStep: Equatable {
    case next, previous, first, last, random, index(Int), offset(Int)
}

/// The list of files in the current folder and the position within it. Pure value type.
public struct ImageNavigator: Equatable {
    public private(set) var files: [URL]
    public private(set) var index: Int?

    public init(files: [URL] = [], current: URL? = nil) {
        self.files = files
        self.index = current.flatMap { ImageNavigator.position(of: $0, in: files) }
    }

    static func position(of url: URL, in files: [URL]) -> Int? {
        let target = url.canonical
        return files.firstIndex { $0.canonical == target }
    }

    public var current: URL? { index.map { files[$0] } }
    public var count: Int { files.count }
    public var isEmpty: Bool { files.isEmpty }

    /// IrfanView-style "3/45" position text.
    public var positionText: String {
        guard let index = index else { return count > 0 ? "0/\(count)" : "" }
        return "\(index + 1)/\(count)"
    }

    /// Target index for a step; nil when the step would leave the list and wrapping is off.
    public func target(_ step: NavigationStep, wrap: Bool, randomSource: () -> Int = { Int.random(in: 0..<Int.max) }) -> Int? {
        guard !files.isEmpty else { return nil }
        if case .random = step { return randomTarget(randomSource()) }
        if let delta = ImageNavigator.delta(of: step) { return offsetTarget(delta, wrap: wrap) }
        return absoluteTarget(step)
    }

    static func delta(of step: NavigationStep) -> Int? {
        switch step {
        case .next: return 1
        case .previous: return -1
        case .offset(let n): return n
        default: return nil
        }
    }

    func absoluteTarget(_ step: NavigationStep) -> Int? {
        switch step {
        case .first: return 0
        case .last: return count - 1
        case .index(let i): return (0..<count).contains(i) ? i : nil
        default: return nil
        }
    }

    func offsetTarget(_ delta: Int, wrap: Bool) -> Int? {
        guard count > 0 else { return nil }
        let start = index ?? (delta > 0 ? -1 : count)
        let raw = start + delta
        if (0..<count).contains(raw) { return raw }
        return wrap ? ((raw % count) + count) % count : nil
    }

    /// A random index different from the current one when possible.
    func randomTarget(_ value: Int) -> Int {
        guard count > 1, let index = index else { return value % count }
        return (index + 1 + value % (count - 1)) % count
    }

    @discardableResult
    public mutating func move(_ step: NavigationStep, wrap: Bool) -> URL? {
        guard let target = target(step, wrap: wrap) else { return nil }
        index = target
        return files[target]
    }

    public mutating func select(_ url: URL) {
        index = ImageNavigator.position(of: url, in: files)
    }

    /// Replaces the file list (e.g. after a refresh), keeping the current file if it still exists.
    public mutating func reload(_ newFiles: [URL]) {
        let currentURL = current
        files = newFiles
        index = currentURL.flatMap { ImageNavigator.position(of: $0, in: newFiles) }
    }

    /// Removes a file and returns the file that should be shown next (the one after it, or the new last one).
    public mutating func remove(_ url: URL) -> URL? {
        guard let removed = ImageNavigator.position(of: url, in: files) else { return current }
        files.remove(at: removed)
        index = files.isEmpty ? nil : min(removed, files.count - 1)
        return current
    }

    public mutating func rename(_ old: URL, to new: URL) {
        guard let i = ImageNavigator.position(of: old, in: files) else { return }
        files[i] = new
    }

    /// URLs around the current one, nearest first, for preloading.
    public func neighbors(radius: Int = 1, wrap: Bool) -> [URL] {
        var result: [URL] = []
        for distance in 1...max(1, radius) {
            for delta in [distance, -distance] {
                if let i = offsetTarget(delta, wrap: wrap), i != index { result.append(files[i]) }
            }
        }
        return result
    }
}
