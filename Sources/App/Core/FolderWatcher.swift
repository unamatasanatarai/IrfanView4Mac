import Foundation
import CoreServices

/// Watches one folder for any file change (added, removed, renamed, rewritten in place) using FSEvents.
/// Bursts of events are coalesced; `onChange` runs on the main queue.
public final class FolderWatcher {
    public let folder: URL
    let delay: TimeInterval
    let onChange: () -> Void
    private var stream: FSEventStreamRef?
    private var pending: DispatchWorkItem?

    public init(folder: URL, delay: TimeInterval = 0.3, onChange: @escaping () -> Void) {
        self.folder = folder
        self.delay = delay
        self.onChange = onChange
        start()
    }

    deinit {
        stop()
    }

    public var isRunning: Bool { stream != nil }

    func start() {
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer | kFSEventStreamCreateFlagUseCFTypes)
        stream = FSEventStreamCreate(nil, FolderWatcher.callback, &context, [folder.canonical.path] as CFArray,
                                     FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.1, flags)
        stream.map { s in
            FSEventStreamSetDispatchQueue(s, DispatchQueue.main)
            FSEventStreamStart(s)
        }
    }

    public func stop() {
        pending?.cancel()
        stream.map { s in
            FSEventStreamStop(s)
            FSEventStreamInvalidate(s)
            FSEventStreamRelease(s)
        }
        stream = nil
    }

    static let callback: FSEventStreamCallback = { _, info, count, paths, _, _ in
        guard let info = info else { return }
        let watcher = Unmanaged<FolderWatcher>.fromOpaque(info).takeUnretainedValue()
        let changed = (unsafeBitCast(paths, to: NSArray.self) as? [String]) ?? []
        watcher.received(changed.prefix(count).map { URL(fileURLWithPath: $0) })
    }

    /// Only changes directly inside the folder count (not deep subfolders); hidden temp files are ignored.
    func received(_ urls: [URL]) {
        let relevant = urls.contains { FolderWatcher.isDirectChild($0, of: folder) }
        guard relevant else { return }
        scheduleChange()
    }

    static func isDirectChild(_ url: URL, of folder: URL) -> Bool {
        let parent = url.deletingLastPathComponent().canonical.path
        return parent == folder.canonical.path && !url.lastPathComponent.hasPrefix(".")
    }

    func scheduleChange() {
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.onChange() }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }
}
