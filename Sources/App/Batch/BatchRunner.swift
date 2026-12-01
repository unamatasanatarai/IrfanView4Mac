import Foundation

public struct BatchResult: Equatable {
    public let source: URL
    public let destination: URL
    public let error: String?
    public let skipped: Bool

    public var succeeded: Bool { error == nil && !skipped }
}

public enum BatchError: Error, LocalizedError, Equatable {
    case wouldOverwriteSource(String)
    case processingFailed(String)

    public var errorDescription: String? {
        switch self {
        case .wouldOverwriteSource(let name): return "\(name): the output would replace the original file, so it was not written."
        case .processingFailed(let name): return "\(name): a processing step failed."
        }
    }
}

/// Executes a planned batch job on a background queue with progress, pause and cancel.
/// One bad file never stops the job; finished outputs are kept when the job is cancelled.
public final class BatchRunner {
    public var onProgress: ((Int, Int, BatchResult) -> Void)?
    public var onFinish: (([BatchResult], Bool) -> Void)?
    public private(set) var results: [BatchResult] = []
    public private(set) var isCancelled = false
    let queue = OperationQueue()
    private var total = 0

    public init() {}

    public var isPaused: Bool { queue.isSuspended }

    public func pause() { queue.isSuspended = true }
    public func resume() { queue.isSuspended = false }

    public func cancel() {
        isCancelled = true
        queue.cancelAllOperations()
        queue.isSuspended = false
    }

    /// Starts the job. Renaming files in place runs sequentially in two phases (so swapped names cannot clash);
    /// everything else runs on `threads` workers (0 = one per CPU core).
    public func start(_ plan: [BatchPlanItem], settings: BatchSettings, threads: Int = 0) {
        results = []
        isCancelled = false
        total = plan.count
        let inPlaceRename = settings.mode == .rename && settings.outputFolder == nil
        queue.maxConcurrentOperationCount = inPlaceRename ? 1 : (threads > 0 ? threads : ProcessInfo.processInfo.activeProcessorCount)
        inPlaceRename ? enqueueRename(plan) : plan.forEach { item in enqueue(item) { try BatchRunner.process(item, settings: settings) } }
        queue.addBarrierBlock { [weak self] in DispatchQueue.main.async { self?.finish() } }
    }

    func enqueue(_ item: BatchPlanItem, _ work: @escaping () throws -> Void) {
        queue.addOperation { [weak self] in
            let result = BatchRunner.run(item, work)
            DispatchQueue.main.async { self?.record(result) }
        }
    }

    static func run(_ item: BatchPlanItem, _ work: () throws -> Void) -> BatchResult {
        guard !item.skip else { return BatchResult(source: item.source, destination: item.destination, error: nil, skipped: true) }
        do {
            try work()
            return BatchResult(source: item.source, destination: item.destination, error: nil, skipped: false)
        } catch {
            return BatchResult(source: item.source, destination: item.destination, error: error.localizedDescription, skipped: false)
        }
    }

    func enqueueRename(_ plan: [BatchPlanItem]) {
        let moving = plan.filter { !$0.skip && $0.source.canonical != $0.destination.canonical }
        var temporary: [URL: URL] = [:]
        queue.addOperation {
            for item in moving { temporary[item.source] = try? BatchRunner.moveToTemporary(item.source) }
        }
        plan.forEach { item in
            enqueue(item) { try BatchRunner.finishRename(item, from: temporary[item.source]) }
        }
    }

    static func moveToTemporary(_ url: URL) throws -> URL {
        let temp = url.deletingLastPathComponent().appendingPathComponent(".iv-rename-\(UUID().uuidString)")
        try FileManager.default.moveItem(at: url, to: temp)
        return temp
    }

    static func finishRename(_ item: BatchPlanItem, from temp: URL?) throws {
        guard let temp = temp else { return }
        do {
            try FileManager.default.moveItem(at: temp, to: item.destination)
        } catch {
            try? FileManager.default.moveItem(at: temp, to: item.source)
            throw error
        }
    }

    func record(_ result: BatchResult) {
        results.append(result)
        onProgress?(results.count, total, result)
    }

    func finish() {
        onFinish?(results, isCancelled)
    }

    // MARK: Processing one file

    public static func process(_ item: BatchPlanItem, settings: BatchSettings) throws {
        try FileManager.default.createDirectory(at: item.destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try settings.mode.converts ? convert(item, settings: settings) : copyRenamed(item, overwrite: settings.conflict == .overwrite)
    }

    static func convert(_ item: BatchPlanItem, settings: BatchSettings) throws {
        guard item.destination.canonical != item.source.canonical else { throw BatchError.wouldOverwriteSource(item.source.lastPathComponent) }
        let decoded = try ImageDecoder.decode(item.source)
        let steps = settings.useSteps ? settings.steps : []
        let image = try steps.reduce(decoded.cgImage) { image, step in
            try step.apply(to: image).orThrow(BatchError.processingFailed(item.source.lastPathComponent))
        }
        try ImageEncoder.write(image, to: item.destination, format: settings.format, options: settings.encode, sourceProperties: decoded.info.properties)
    }

    /// Rename into another folder: copy with the new name, leaving the original untouched.
    static func copyRenamed(_ item: BatchPlanItem, overwrite: Bool) throws {
        let exists = FileManager.default.fileExists(atPath: item.destination.path)
        if exists && overwrite { try FileManager.default.removeItem(at: item.destination) }
        try FileManager.default.copyItem(at: item.source, to: item.destination)
    }
}

public extension Optional {
    func orThrow(_ error: Error) throws -> Wrapped {
        guard let value = self else { throw error }
        return value
    }
}

/// Batch presets saved as JSON files in Application Support/<bundle id>/Presets.
public final class PresetStore {
    public static let shared = PresetStore(directory: PresetStore.defaultDirectory())
    public let directory: URL

    public init(directory: URL) {
        self.directory = directory
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    static func defaultDirectory() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent(AppConfig.bundleIdentifier).appendingPathComponent("Presets")
    }

    public var names: [String] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }.map { $0.deletingPathExtension().lastPathComponent }.sorted()
    }

    func url(_ name: String) -> URL {
        directory.appendingPathComponent(RenamePattern.safe(name)).appendingPathExtension("json")
    }

    public func save(_ settings: BatchSettings, as name: String) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(settings).write(to: url(name), options: .atomic)
    }

    public func load(_ name: String) throws -> BatchSettings {
        try JSONDecoder().decode(BatchSettings.self, from: Data(contentsOf: url(name)))
    }

    public func delete(_ name: String) throws {
        try FileManager.default.removeItem(at: url(name))
    }
}
