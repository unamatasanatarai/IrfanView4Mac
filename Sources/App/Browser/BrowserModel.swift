import Foundation

/// Search criteria for File > Search Files. Every set criterion must match.
public struct FileSearchCriteria: Equatable {
    public var nameContains = ""
    public var extensions: [String] = []
    public var minBytes: Int64?
    public var maxBytes: Int64?
    public var modifiedAfter: Date?
    public var modifiedBefore: Date?
    public var minWidth: Int?
    public var minHeight: Int?
    public var recursive = true

    public init() {}

    /// Parses "jpg, png .tif" into ["jpg", "png", "tif"].
    public static func parseExtensions(_ text: String) -> [String] {
        text.lowercased().components(separatedBy: CharacterSet(charactersIn: ", ;")).map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ".* ")) }.filter { !$0.isEmpty }
    }

    var needsDimensions: Bool { minWidth != nil || minHeight != nil }

    public func matchesFile(_ entry: FileEntry) -> Bool {
        let checks = [matchesName(entry.url), matchesExtension(entry.url), matchesSize(entry.size), matchesDate(entry.modified)]
        return !checks.contains(false)
    }

    func matchesName(_ url: URL) -> Bool {
        nameContains.isEmpty || url.lastPathComponent.localizedCaseInsensitiveContains(nameContains)
    }

    func matchesExtension(_ url: URL) -> Bool {
        extensions.isEmpty || extensions.contains(url.pathExtension.lowercased())
    }

    func matchesSize(_ size: Int64) -> Bool {
        size >= (minBytes ?? 0) && size <= (maxBytes ?? .max)
    }

    func matchesDate(_ date: Date) -> Bool {
        date >= (modifiedAfter ?? .distantPast) && date <= (modifiedBefore ?? .distantFuture)
    }

    /// Dimension check (reads the image header only when a dimension criterion is set).
    public func matchesDimensions(_ url: URL) -> Bool {
        guard needsDimensions else { return true }
        return (try? ImageDecoder.info(for: url)).map(isLargeEnough) ?? false
    }

    func isLargeEnough(_ info: ImageInfo) -> Bool {
        info.pixelWidth >= (minWidth ?? 0) && info.pixelHeight >= (minHeight ?? 0)
    }

    /// Runs the search below `folder` (synchronously; call off the main thread for big trees).
    public func run(in folder: URL) -> [FileEntry] {
        FolderScanner.entries(in: folder, recursive: recursive, filter: ImageDecoder.isReadableExtension)
            .filter { matchesFile($0) && matchesDimensions($0.url) }
    }
}

/// What the thumbnail grid shows: a folder (or search results), filtered and sorted.
public struct BrowserModel {
    public var folder: URL?
    public var title: String = ""
    public var entries: [FileEntry] = []
    public var sort: FileSortOrder = .name
    public var filter = ""
    public var taggedOnly = false

    public init() {}

    public mutating func load(folder: URL, recursive: Bool = false) {
        self.folder = folder
        title = folder.path
        entries = FolderScanner.entries(in: folder, recursive: recursive, filter: ImageDecoder.isReadableExtension)
    }

    public mutating func showResults(_ results: [FileEntry], title: String) {
        folder = nil
        self.title = title
        entries = results
    }

    /// Visible items: filtered by name/wildcard and tags, then sorted.
    public func items(tags: TagStore) -> [FileEntry] {
        entries.filter { BrowserModel.matches($0.url.lastPathComponent, filter) && (!taggedOnly || tags.isTagged($0.url)) }.sorted(by: sort)
    }

    /// Case-insensitive "contains", or a wildcard pattern when the filter has * or ?.
    public static func matches(_ name: String, _ filter: String) -> Bool {
        let f = filter.trimmingCharacters(in: .whitespaces)
        guard !f.isEmpty else { return true }
        let wildcard = f.contains("*") || f.contains("?")
        return wildcard ? NSPredicate(format: "SELF LIKE[cd] %@", f).evaluate(with: name) : name.localizedCaseInsensitiveContains(f)
    }

    /// "12 images · 3 selected (4.20 MB)"
    public static func summary(items: [FileEntry], selected: [FileEntry]) -> String {
        let base = "\(items.count) image\(items.count == 1 ? "" : "s")"
        guard !selected.isEmpty else { return base }
        let bytes = selected.reduce(Int64(0)) { $0 + $1.size }
        return "\(base)  ·  \(selected.count) selected (\(StatusFormatter.bytes(bytes)))"
    }
}
