import Foundation
import CryptoKit

public struct DuplicateGroup: Equatable {
    public enum Kind: String {
        case exact, similar
    }

    public let kind: Kind
    public var files: [FileEntry]
}

/// Finds exact duplicates (same bytes) and visually similar images (perceptual hash).
public enum DuplicateFinder {
    // MARK: Exact

    /// Groups files with identical content: same size first, then SHA-256.
    public static func exact(_ entries: [FileEntry], cancelled: () -> Bool = { false }) -> [DuplicateGroup] {
        let bySize = Dictionary(grouping: entries, by: \.size).values.filter { $0.count > 1 }
        var groups: [DuplicateGroup] = []
        for candidates in bySize where !cancelled() {
            let byHash = Dictionary(grouping: candidates) { sha256($0.url) ?? UUID().uuidString }
            groups += byHash.values.filter { $0.count > 1 }.map { DuplicateGroup(kind: .exact, files: $0.sorted(by: .name)) }
        }
        return sortGroups(groups)
    }

    /// SHA-256 of a file, read in chunks so large files do not need to fit in memory.
    public static func sha256(_ url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try? handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    // MARK: Similar

    /// 64-bit difference hash: each bit says whether a pixel is brighter than its right neighbour on a 9×8 grayscale thumbnail.
    public static func dHash(_ url: URL) -> UInt64? {
        guard let thumb = ThumbnailCache.generate(url, maxPixel: 64) else { return nil }
        let bytes = ImageOps.rgba(thumb, width: 9, height: 8)
        var hash: UInt64 = 0
        for y in 0..<8 {
            for x in 0..<8 {
                hash = (hash << 1) | (luma(bytes, x, y) > luma(bytes, x + 1, y) ? 1 : 0)
            }
        }
        return hash
    }

    static func luma(_ bytes: [UInt8], _ x: Int, _ y: Int) -> Int {
        let i = (y * 9 + x) * 4
        return (Int(bytes[i]) * 299 + Int(bytes[i + 1]) * 587 + Int(bytes[i + 2]) * 114) / 1000
    }

    public static func distance(_ a: UInt64, _ b: UInt64) -> Int {
        (a ^ b).nonzeroBitCount
    }

    /// Groups images whose hashes differ by at most `threshold` bits (0 = identical pictures, ~10 = loosely similar).
    public static func similar(_ entries: [FileEntry], threshold: Int, progress: (Int) -> Void = { _ in }, cancelled: () -> Bool = { false }) -> [DuplicateGroup] {
        var hashes: [(FileEntry, UInt64)] = []
        for (i, entry) in entries.enumerated() where !cancelled() {
            dHash(entry.url).map { hashes.append((entry, $0)) }
            progress(i + 1)
        }
        let clusters = cluster(hashes.map(\.1), threshold: threshold)
        let groups = clusters.map { DuplicateGroup(kind: .similar, files: $0.map { hashes[$0].0 }.sorted(by: .name)) }
        return sortGroups(groups)
    }

    /// Connected components of "within threshold" pairs (union-find).
    static func cluster(_ hashes: [UInt64], threshold: Int) -> [[Int]] {
        var parent = Array(hashes.indices)
        func root(_ i: Int) -> Int {
            var i = i
            while parent[i] != i { i = parent[i] }
            return i
        }
        for a in hashes.indices {
            for b in hashes.indices where b > a && distance(hashes[a], hashes[b]) <= threshold {
                parent[root(b)] = root(a)
            }
        }
        return Dictionary(grouping: hashes.indices, by: root).values.filter { $0.count > 1 }.map { $0.sorted() }
    }

    static func sortGroups(_ groups: [DuplicateGroup]) -> [DuplicateGroup] {
        groups.sorted { $0.files[0].url.lastPathComponent.localizedStandardCompare($1.files[0].url.lastPathComponent) == .orderedAscending }
    }
}

/// Results of a duplicate search with the files the user marked for removal.
public struct DuplicateResults {
    public enum Row: Equatable {
        case group(Int, DuplicateGroup)
        case file(FileEntry, group: Int)
    }

    public private(set) var groups: [DuplicateGroup]
    public private(set) var marked: Set<URL> = []

    public init(groups: [DuplicateGroup]) {
        self.groups = groups
    }

    public var rows: [Row] {
        groups.enumerated().flatMap { index, group in [Row.group(index, group)] + group.files.map { Row.file($0, group: index) } }
    }

    public func isMarked(_ url: URL) -> Bool { marked.contains(url.canonical) }

    public mutating func toggle(_ url: URL) {
        if marked.remove(url.canonical) == nil { marked.insert(url.canonical) }
    }

    /// Marks every file except the best one of each group (largest image, then oldest, then shortest name).
    public mutating func markAllButBest() {
        marked = Set(groups.flatMap { group in group.files.filter { $0 != DuplicateResults.best(group.files) }.map(\.url.canonical) })
    }

    public mutating func clearMarks() {
        marked = []
    }

    static func best(_ files: [FileEntry]) -> FileEntry? {
        files.max { DuplicateResults.score($0) < DuplicateResults.score($1) }
    }

    /// Higher is better: pixel count, then older modification date, then shorter name.
    static func score(_ entry: FileEntry) -> (Int, Double, Int) {
        let info = try? ImageDecoder.info(for: entry.url)
        let pixels = (info?.pixelWidth ?? 0) * (info?.pixelHeight ?? 0)
        return (pixels, -entry.modified.timeIntervalSince1970, -entry.url.lastPathComponent.count)
    }

    /// Drops files that no longer exist (after moving marked files to the Trash) and groups left with one file.
    public mutating func removeMissing() {
        groups = groups.map { group in
            DuplicateGroup(kind: group.kind, files: group.files.filter { FileManager.default.fileExists(atPath: $0.url.path) })
        }.filter { $0.files.count > 1 }
        marked = marked.filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    public var summary: String {
        let files = groups.reduce(0) { $0 + $1.files.count }
        return "\(groups.count) group(s), \(files) files, \(marked.count) marked"
    }
}
