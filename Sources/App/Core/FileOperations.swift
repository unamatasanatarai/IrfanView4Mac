import AppKit

public enum FileOperationError: Error, Equatable, LocalizedError {
    case invalidName(String)
    case alreadyExists(String)

    public var errorDescription: String? {
        switch self {
        case .invalidName(let name): return "“\(name)” is not a valid file name."
        case .alreadyExists(let name): return "An item named “\(name)” already exists in this folder."
        }
    }
}

/// One completed file operation, kept so it can be undone: each pair moves `to` back to `from`.
public struct FileMove: Equatable {
    public let from: URL
    public let to: URL
}

/// File-system operations used by the viewer and the browser. They never overwrite existing files.
public enum FileOperations {
    static var fm: FileManager { .default }

    /// "name.jpg" → "name (2).jpg" … until the name is free in `folder`.
    public static func uniqueURL(for name: String, in folder: URL) -> URL {
        let candidate = folder.appendingPathComponent(name)
        guard fm.fileExists(atPath: candidate.path) else { return candidate }
        let base = (name as NSString).deletingPathExtension, ext = (name as NSString).pathExtension
        for n in 2... {
            let next = folder.appendingPathComponent(numbered(base, n, ext))
            if !fm.fileExists(atPath: next.path) { return next }
        }
        return candidate
    }

    static func numbered(_ base: String, _ n: Int, _ ext: String) -> String {
        ext.isEmpty ? "\(base) (\(n))" : "\(base) (\(n)).\(ext)"
    }

    public static func validate(name: String) throws {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        let bad = trimmed.isEmpty || trimmed.contains("/") || trimmed.contains(":") || trimmed.hasPrefix(".")
        if bad { throw FileOperationError.invalidName(name) }
    }

    public static func rename(_ url: URL, to newName: String) throws -> FileMove {
        try validate(name: newName)
        let target = url.deletingLastPathComponent().appendingPathComponent(newName)
        let caseOnly = target.path.lowercased() == url.path.lowercased()
        guard caseOnly || !fm.fileExists(atPath: target.path) else { throw FileOperationError.alreadyExists(newName) }
        try fm.moveItem(at: url, to: target)
        return FileMove(from: url, to: target)
    }

    /// Moves files into `folder`, auto-renaming on conflicts.
    public static func move(_ urls: [URL], to folder: URL) throws -> [FileMove] {
        try urls.map { url in
            let target = uniqueURL(for: url.lastPathComponent, in: folder)
            try fm.moveItem(at: url, to: target)
            return FileMove(from: url, to: target)
        }
    }

    /// Copies files into `folder`, auto-renaming on conflicts. Returns the new files.
    public static func copy(_ urls: [URL], to folder: URL) throws -> [URL] {
        try urls.map { url in
            let target = uniqueURL(for: url.lastPathComponent, in: folder)
            try fm.copyItem(at: url, to: target)
            return target
        }
    }

    /// Moves files to the Trash; the returned moves can put them back.
    public static func trash(_ urls: [URL]) throws -> [FileMove] {
        try urls.map { FileMove(from: $0, to: try trashHandler($0)) }
    }

    /// Moves one file to the Trash and returns where it went. Replaceable so tests never touch the real Trash.
    public static var trashHandler: (URL) throws -> URL = { url in
        var result: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &result)
        return (result as URL?) ?? url
    }

    /// Reverses moves (rename, move, trash) by moving each file back.
    public static func undo(_ moves: [FileMove]) throws {
        for move in moves.reversed() {
            try fm.moveItem(at: move.to, to: move.from)
        }
    }

    public static func newFolder(in parent: URL, name: String = "untitled folder") throws -> URL {
        let url = uniqueURL(for: name, in: parent)
        try fm.createDirectory(at: url, withIntermediateDirectories: false)
        return url
    }

    /// Shows files in Finder. Tests replace it so no Finder windows open.
    public static var revealHandler: ([URL]) -> Void = { NSWorkspace.shared.activateFileViewerSelecting($0) }
    /// Opens a file or folder with its default app (a folder opens in Finder). Tests replace it.
    public static var openHandler: (URL) -> Void = { NSWorkspace.shared.open($0) }

    public static func reveal(_ urls: [URL]) {
        revealHandler(urls)
    }

    public static func openInDefaultApp(_ url: URL) {
        openHandler(url)
    }

    public static func copyPaths(_ urls: [URL]) {
        Clipboard.setString(urls.map(\.path).joined(separator: "\n"))
    }
}

/// Tagged files (IrfanView's "X" mark), persisted across launches.
public final class TagStore {
    public static let didChange = Notification.Name("TagStoreDidChange")
    public static let shared = TagStore(defaults: .standard)

    private let defaults: UserDefaults
    private let key = "taggedFiles"
    public private(set) var paths: Set<String>

    public init(defaults: UserDefaults) {
        self.defaults = defaults
        paths = Set(defaults.stringArray(forKey: key) ?? [])
    }

    public func isTagged(_ url: URL) -> Bool {
        paths.contains(url.canonical.path)
    }

    /// Tags all when any is untagged, otherwise untags all.
    public func toggle(_ urls: [URL]) {
        let tagAll = urls.contains { !isTagged($0) }
        let set = Set(urls.map { $0.canonical.path })
        paths = tagAll ? paths.union(set) : paths.subtracting(set)
        defaults.set(Array(paths).sorted(), forKey: key)
        NotificationCenter.default.post(name: TagStore.didChange, object: self)
    }

    public func clear() {
        paths = []
        defaults.removeObject(forKey: key)
        NotificationCenter.default.post(name: TagStore.didChange, object: self)
    }
}
