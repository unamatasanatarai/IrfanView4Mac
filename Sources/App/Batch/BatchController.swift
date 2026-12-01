import AppKit

/// State and logic of the batch dialog, independent of its views.
public final class BatchController {
    public var settings: BatchSettings
    public private(set) var inputs: [URL] = []
    /// Common folder of the inputs, used to recreate the folder structure.
    public private(set) var root: URL?
    public private(set) var plan: [BatchPlanItem] = []
    public let runner = BatchRunner()
    public private(set) var isRunning = false
    public var onChange: (() -> Void)?

    public init(settings: BatchSettings = BatchSettings()) {
        self.settings = settings
    }

    /// Adds files, expanding folders (recursively when asked). Duplicates are ignored.
    public func add(_ urls: [URL], recursive: Bool = false) {
        let expanded = urls.flatMap { FolderScanner.isDirectory($0) ? FolderScanner.images(in: $0, recursive: recursive) : [$0] }
        var known = Set(inputs.map(\.canonical))
        inputs += expanded.filter { known.insert($0.canonical).inserted }
        root = BatchController.commonFolder(inputs)
        refreshPlan()
    }

    public func remove(at indices: IndexSet) {
        inputs = inputs.enumerated().filter { !indices.contains($0.offset) }.map(\.element)
        root = BatchController.commonFolder(inputs)
        refreshPlan()
    }

    public func removeAll() {
        inputs = []
        root = nil
        refreshPlan()
    }

    public func sortByName() {
        inputs.sort { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        refreshPlan()
    }

    /// Dry run: recomputes every destination name and conflict note.
    public func refreshPlan() {
        plan = BatchPlanner.plan(inputs, settings: settings, root: root)
        onChange?()
    }

    public func update(_ change: (inout BatchSettings) -> Void) {
        change(&settings)
        refreshPlan()
    }

    public static func commonFolder(_ urls: [URL]) -> URL? {
        let paths = urls.map { $0.deletingLastPathComponent().canonical.pathComponents }
        guard var common = paths.first else { return nil }
        for path in paths.dropFirst() {
            common = Array(zip(common, path).prefix { $0 == $1 }.map(\.0))
        }
        return common.isEmpty ? nil : URL(fileURLWithPath: NSString.path(withComponents: common))
    }

    public var willOverwrite: Bool {
        plan.contains { !$0.skip && FileManager.default.fileExists(atPath: $0.destination.path) && $0.destination.canonical != $0.source.canonical }
    }

    public func start(threads: Int, progress: @escaping (Int, Int) -> Void, finish: @escaping ([BatchResult], Bool) -> Void) {
        refreshPlan()
        isRunning = true
        runner.onProgress = { done, total, _ in progress(done, total) }
        runner.onFinish = { [weak self] results, cancelled in
            self?.isRunning = false
            finish(results, cancelled)
        }
        runner.start(plan, settings: settings, threads: threads)
    }

    /// Text summary of a finished job, including each failure.
    public static func report(_ results: [BatchResult], cancelled: Bool) -> String {
        let ok = results.filter(\.succeeded).count, skipped = results.filter(\.skipped).count
        let failures = results.compactMap(\.error)
        let head = "\(cancelled ? "Stopped" : "Finished"): \(ok) processed, \(skipped) skipped, \(failures.count) failed."
        return ([head] + failures).joined(separator: "\n")
    }

    /// Folder to open when the job is done.
    public var outputFolder: URL? {
        settings.outputFolder.map { URL(fileURLWithPath: $0) } ?? root
    }
}

/// Field descriptions for editing a processing step.
public enum StepField {
    case number(String, String)
    case choice(String, String, [String])
    case checkbox(String, String)
    case text(String)
    case color(String)

    static let anchors = ["Top left", "Top", "Top right", "Left", "Center", "Right", "Bottom left", "Bottom", "Bottom right"]

    public static let fields: [ProcessingStep.Kind: [StepField]] = [
        .resize: [.choice("Resize by:", "mode", StepCatalog.ResizeMode.allCases.map(\.title)), .number("Width:", "width"), .number("Height:", "height"),
                  .number("Side / percent:", "value"), .checkbox("Only shrink larger images", "onlyShrink"),
                  .choice("Filter:", "filter", ResampleFilter.allCases.map(\.displayName))],
        .crop: [.choice("Start corner:", "anchor", anchors), .number("X:", "x"), .number("Y:", "y"), .number("Width (≤0 = rest minus):", "width"),
                .number("Height (≤0 = rest minus):", "height")],
        .canvas: [.number("Margin (px):", "margin"), .color("Colour:")],
        .rotate: [.number("Degrees (clockwise):", "degrees")],
        .sharpen: [.number("Amount (0–2):", "amount")],
        .blur: [.number("Radius (px):", "radius")],
        .color: [.number("Brightness (−1…1):", "brightness"), .number("Contrast (1 = same):", "contrast"),
                 .number("Saturation (1 = same):", "saturation"), .number("Gamma (1 = same):", "gamma")],
        .watermark: [.text("Text:"), .number("Font size:", "size"), .choice("Position:", "anchor", anchors), .number("Opacity (0–1):", "opacity"), .color("Colour:")],
        .border: [.number("Width (px):", "width"), .color("Colour:")]
    ]
}

/// Form that edits one processing step.
public final class StepEditor {
    public private(set) var step: ProcessingStep
    public let form: FormDialog

    public init(step: ProcessingStep, apply: @escaping (ProcessingStep) -> Void) {
        self.step = step
        var this: StepEditor?
        let rows = (StepField.fields[step.kind] ?? []).map { StepEditor.row($0, step) { change in this?.step = change(this!.step) } }
        form = FormDialog(title: step.title, rows: rows.isEmpty ? [("", NSTextField(labelWithString: "This step has no settings."))] : rows)
        this = self
        form.onOK = { this.map { apply($0.step) } }
    }

    typealias Mutation = ((ProcessingStep) -> ProcessingStep) -> Void

    static func row(_ field: StepField, _ step: ProcessingStep, _ mutate: @escaping Mutation) -> (String, NSView) {
        switch field {
        case .number(let label, let key):
            return (label, Controls.number(step[key]) { v in mutate { var s = $0; s[key] = v; return s } })
        case .choice(let label, let key, let titles):
            return (label, Controls.popup(titles, selected: Int(step[key])) { i in mutate { var s = $0; s[key] = Double(i); return s } })
        case .checkbox(let label, let key):
            return ("", Controls.checkbox(label, on: step[key] != 0) { on in mutate { var s = $0; s[key] = on ? 1 : 0; return s } })
        case .text(let label):
            return (label, FileSearchDialog.text { t in mutate { var s = $0; s.text = t; return s } }.withValue(step.text))
        case .color(let label):
            return (label, Controls.colorWell(step.colorHex) { hex in mutate { var s = $0; s.colorHex = hex; return s } })
        }
    }
}

extension NSTextField {
    func withValue(_ text: String) -> NSTextField {
        stringValue = text
        return self
    }
}
