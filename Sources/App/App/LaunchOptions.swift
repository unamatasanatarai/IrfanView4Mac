import AppKit

/// Command-line arguments: file/folder paths to open, plus developer options used to take screenshots:
/// `--perform <selector:>` (repeatable) sends an action through the responder chain after launch,
/// `--snapshot <png>` saves the key window as PNG and quits, `--delay <seconds>` waits before doing so.
public struct LaunchOptions: Equatable {
    public var paths: [String] = []
    public var actions: [String] = []
    public var snapshotPath: String?
    /// Title fragment of the window to capture (default: the frontmost one).
    public var snapshotWindow: String?
    /// Folder shown as the only root of the thumbnail browser's tree (keeps screenshots free of personal folders).
    public var treeRoot: String?
    public var delay: Double = 1.5

    public static func parse(_ arguments: [String]) -> LaunchOptions {
        var options = LaunchOptions()
        var iterator = arguments.dropFirst().makeIterator()
        while let arg = iterator.next() {
            options.consume(arg, next: { iterator.next() })
        }
        return options
    }

    /// Options that take a value, and how each value is stored.
    static let valueOptions: [String: (inout LaunchOptions, String) -> Void] = [
        "--perform": { $0.actions.append($1) },
        "--snapshot": { $0.snapshotPath = $1 },
        "--delay": { $0.delay = Double($1) ?? $0.delay },
        "--window": { $0.snapshotWindow = $1 },
        "--tree-root": { $0.treeRoot = $1 }
    ]

    mutating func consume(_ arg: String, next: () -> String?) {
        guard let store = LaunchOptions.valueOptions[arg] else { return addPath(arg) }
        next().map { store(&self, $0) }
    }

    mutating func addPath(_ arg: String) {
        guard !arg.hasPrefix("-") else { return }
        paths.append(arg)
    }

    public var urls: [URL] { paths.map { URL(fileURLWithPath: $0) } }

    /// Browser tree roots: the given folder only, or the normal favorites and volumes.
    public var browserRoots: [FolderNode] {
        guard let root = treeRoot else { return FolderNode.roots() }
        let url = URL(fileURLWithPath: root)
        return [FolderNode(title: "Folders", url: nil, children: [FolderNode(title: url.lastPathComponent, url: url)])]
    }
}

/// Renders one of the app's own windows (title bar and toolbar included, never the rest of the screen) to a PNG file.
public enum WindowSnapshot {
    /// Window-server capture of exactly one window (true rendering, including translucent title bars),
    /// falling back to drawing the window's views.
    public static func captureWindow(_ window: NSWindow?, to url: URL) throws {
        if let window = window, screencapture(window.windowNumber, to: url) { return }
        try capture(window, to: url)
    }

    static func screencapture(_ windowNumber: Int, to url: URL) -> Bool {
        try? FileManager.default.removeItem(at: url)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        process.arguments = ["-x", "-o", "-l\(windowNumber)", url.path]
        try? process.run()
        process.waitUntilExit()
        return FileManager.default.fileExists(atPath: url.path)
    }

    public static func capture(_ window: NSWindow?, to url: URL) throws {
        let frameView = window?.contentView?.superview ?? window?.contentView
        guard let view = frameView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
            throw CocoaError(.fileWriteUnknown)
        }
        view.cacheDisplay(in: view.bounds, to: rep)
        try rep.representation(using: .png, properties: [:]).orThrow().write(to: url)
    }
}
