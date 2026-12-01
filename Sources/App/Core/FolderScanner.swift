import Foundation

public enum FileSortOrder: String, CaseIterable, Codable {
    case name, nameDescending, modified, modifiedDescending, size, sizeDescending, type, created

    static let names: [FileSortOrder: String] = [
        .name: "Name", .nameDescending: "Name (descending)", .modified: "Date Modified",
        .modifiedDescending: "Date Modified (newest first)", .size: "Size", .sizeDescending: "Size (largest first)",
        .type: "Type", .created: "Date Created"
    ]

    public var displayName: String { FileSortOrder.names[self] ?? rawValue }
}

/// A file with the attributes needed for sorting and filtering.
public struct FileEntry: Equatable {
    public var url: URL
    public var size: Int64
    public var modified: Date
    public var created: Date

    public init(url: URL, size: Int64 = 0, modified: Date = .distantPast, created: Date = .distantPast) {
        self.url = url
        self.size = size
        self.modified = modified
        self.created = created
    }

    static let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey, .creationDateKey, .isRegularFileKey, .isHiddenKey]

    init(url: URL, values: URLResourceValues?) {
        self.init(url: url, size: Int64(values?.fileSize ?? 0), modified: values?.contentModificationDate ?? .distantPast,
                  created: values?.creationDate ?? .distantPast)
    }
}

public enum FolderScanner {
    /// Image files in `folder` (optionally recursive), sorted. Hidden files and symlinked folders are skipped.
    public static func images(in folder: URL, recursive: Bool = false, sort: FileSortOrder = .name,
                              filter: (URL) -> Bool = ImageDecoder.isReadableExtension) -> [URL] {
        entries(in: folder, recursive: recursive, filter: filter).sorted(by: sort).map(\.url)
    }

    public static func entries(in folder: URL, recursive: Bool, filter: (URL) -> Bool) -> [FileEntry] {
        var options: FileManager.DirectoryEnumerationOptions = [.skipsHiddenFiles, .skipsPackageDescendants]
        if !recursive { options.insert(.skipsSubdirectoryDescendants) }
        guard let enumerator = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: FileEntry.keys, options: options) else { return [] }
        var result: [FileEntry] = []
        for case let url as URL in enumerator where filter(url) {
            let values = try? url.resourceValues(forKeys: Set(FileEntry.keys))
            if values?.isRegularFile == true { result.append(FileEntry(url: url, values: values)) }
        }
        return result
    }

    /// The folder to scan for a given opened URL: the URL itself if it is a folder, else its parent.
    public static func folder(for url: URL) -> URL {
        isDirectory(url) ? url : url.deletingLastPathComponent()
    }

    public static func isDirectory(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
    }
}

public extension Array where Element == FileEntry {
    func sorted(by order: FileSortOrder) -> [FileEntry] {
        sorted { FileEntry.areInOrder($0, $1, order) }
    }
}

extension FileEntry {
    /// Natural ("Finder") name order: img2 before img10.
    static func nameLess(_ a: FileEntry, _ b: FileEntry) -> Bool {
        a.url.lastPathComponent.localizedStandardCompare(b.url.lastPathComponent) == .orderedAscending
    }

    static let comparators: [FileSortOrder: (FileEntry, FileEntry) -> Bool] = [
        .name: { nameLess($0, $1) },
        .nameDescending: { nameLess($1, $0) },
        .modified: { tie($0.modified, $1.modified, $0, $1) },
        .modifiedDescending: { tie($1.modified, $0.modified, $0, $1) },
        .size: { tie($0.size, $1.size, $0, $1) },
        .sizeDescending: { tie($1.size, $0.size, $0, $1) },
        .created: { tie($0.created, $1.created, $0, $1) },
        .type: { tie($0.url.pathExtension.lowercased(), $1.url.pathExtension.lowercased(), $0, $1) }
    ]

    static func areInOrder(_ a: FileEntry, _ b: FileEntry, _ order: FileSortOrder) -> Bool {
        (comparators[order] ?? nameLess)(a, b)
    }

    /// Compares by a key, falling back to natural name order on ties so the order is stable.
    static func tie<T: Comparable>(_ x: T, _ y: T, _ a: FileEntry, _ b: FileEntry) -> Bool {
        x == y ? nameLess(a, b) : x < y
    }
}
