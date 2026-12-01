import AppKit

/// One operation of the batch processing pipeline ("advanced options"). Parameters live in a small
/// dictionary so steps are trivially Codable and new kinds need only a table entry.
public struct ProcessingStep: Codable, Equatable {
    public enum Kind: String, Codable, CaseIterable {
        case resize, crop, canvas, rotate, flipHorizontal, flipVertical, grayscale, negative, sharpen, blur, color, watermark, border
    }

    public var kind: Kind
    public var values: [String: Double]
    public var text: String
    public var colorHex: String

    public init(_ kind: Kind, _ values: [String: Double] = [:], text: String = "", colorHex: String = "#FFFFFF") {
        self.kind = kind
        self.values = StepCatalog.defaults[kind, default: [:]].merging(values) { $1 }
        self.text = text
        self.colorHex = colorHex
    }

    public subscript(key: String) -> Double {
        get { values[key] ?? 0 }
        set { values[key] = newValue }
    }

    public var title: String { StepCatalog.titles[kind] ?? kind.rawValue }

    public func apply(to image: CGImage) -> CGImage? {
        StepCatalog.operations[kind]?(self, image) ?? image
    }
}

/// Titles, default parameters and implementations of the processing steps.
public enum StepCatalog {
    public enum ResizeMode: Int, CaseIterable {
        case exact, longSide, shortSide, percent, fitInside
        public var title: String { ["Exact size", "Long side", "Short side", "Percent", "Fit inside box"][rawValue] }
    }

    public static let titles: [ProcessingStep.Kind: String] = [
        .resize: "Resize", .crop: "Crop", .canvas: "Add canvas margin", .rotate: "Rotate", .flipHorizontal: "Flip horizontal",
        .flipVertical: "Flip vertical", .grayscale: "Convert to grayscale", .negative: "Negative", .sharpen: "Sharpen",
        .blur: "Blur", .color: "Brightness / contrast / saturation / gamma", .watermark: "Text watermark", .border: "Border"
    ]

    public static let defaults: [ProcessingStep.Kind: [String: Double]] = [
        .resize: ["mode": 4, "width": 1920, "height": 1920, "value": 50, "onlyShrink": 1, "filter": 4],
        .crop: ["x": 0, "y": 0, "width": -0, "height": -0, "anchor": 0],
        .canvas: ["margin": 20],
        .rotate: ["degrees": 90],
        .sharpen: ["amount": 0.5],
        .blur: ["radius": 2],
        .color: ["brightness": 0, "contrast": 1, "saturation": 1, "gamma": 1],
        .watermark: ["size": 36, "anchor": 8, "opacity": 0.8],
        .border: ["width": 10]
    ]

    static let operations: [ProcessingStep.Kind: (ProcessingStep, CGImage) -> CGImage?] = [
        .resize: { step, image in resize(image, step) },
        .crop: { step, image in ImageOps.crop(image, to: cropRect(step, image)) },
        .canvas: { step, image in Filters.border(image, width: Int(step["margin"]), colorHex: step.colorHex) },
        .rotate: { step, image in rotate(image, degrees: Int(step["degrees"])) },
        .flipHorizontal: { _, image in ImageOps.flip(image, horizontal: true) },
        .flipVertical: { _, image in ImageOps.flip(image, horizontal: false) },
        .grayscale: { _, image in Filters.grayscale(image) },
        .negative: { _, image in Filters.negative(image) },
        .sharpen: { step, image in Filters.sharpen(image, amount: step["amount"]) },
        .blur: { step, image in Filters.blur(image, radius: step["radius"]) },
        .color: { step, image in color(image, step) },
        .watermark: { step, image in
            Filters.watermark(image, text: step.text, fontSize: CGFloat(step["size"]), anchor: Anchor(rawValue: Int(step["anchor"])) ?? .bottomRight,
                              opacity: CGFloat(step["opacity"]), colorHex: step.colorHex)
        },
        .border: { step, image in Filters.border(image, width: Int(step["width"]), colorHex: step.colorHex) }
    ]

    static func rotate(_ image: CGImage, degrees: Int) -> CGImage? {
        let normalized = ((degrees % 360) + 360) % 360
        let table: [Int: (CGImage) -> CGImage?] = [
            90: { ImageOps.rotate90($0, clockwise: true) }, 180: { ImageOps.rotate180($0) }, 270: { ImageOps.rotate90($0, clockwise: false) }
        ]
        return table[normalized]?(image) ?? ImageOps.rotate(image, degrees: CGFloat(normalized), background: nil)
    }

    static func color(_ image: CGImage, _ step: ProcessingStep) -> CGImage? {
        let adjusted = Filters.colorControls(image, brightness: step["brightness"], contrast: step["contrast"], saturation: step["saturation"])
        return step["gamma"] == 1 ? adjusted : adjusted.flatMap { Filters.gamma($0, step["gamma"]) }
    }

    static func resize(_ image: CGImage, _ step: ProcessingStep) -> CGImage? {
        let target = resizeTarget(width: image.width, height: image.height, step: step)
        let shrinkOnly = step["onlyShrink"] != 0 && target.width * target.height > image.width * image.height
        guard !shrinkOnly, target != (image.width, image.height) else { return image }
        let filter = ResampleFilter.allCases[max(0, min(ResampleFilter.allCases.count - 1, Int(step["filter"])))]
        return ImageOps.resize(image, width: target.width, height: target.height, filter: filter)
    }

    /// Output size for a resize step (aspect kept except in "exact" mode).
    public static func resizeTarget(width: Int, height: Int, step: ProcessingStep) -> (width: Int, height: Int) {
        let w = Double(width), h = Double(height)
        let scale = resizeScale(w, h, step)
        guard let s = scale else { return (max(1, Int(step["width"])), max(1, Int(step["height"]))) }
        return (max(1, Int((w * s).rounded())), max(1, Int((h * s).rounded())))
    }

    static func resizeScale(_ w: Double, _ h: Double, _ step: ProcessingStep) -> Double? {
        let mode = ResizeMode(rawValue: Int(step["mode"])) ?? .fitInside
        let scales: [ResizeMode: Double] = [
            .longSide: step["value"] / max(w, h), .shortSide: step["value"] / min(w, h),
            .percent: step["value"] / 100, .fitInside: min(step["width"] / w, step["height"] / h)
        ]
        return scales[mode]
    }

    /// IrfanView crop semantics: X/Y from the chosen corner; a width/height of 0 or less means "image size minus that".
    public static func cropRect(_ step: ProcessingStep, _ image: CGImage) -> CGRect {
        let iw = CGFloat(image.width), ih = CGFloat(image.height)
        let x = CGFloat(step["x"]), y = CGFloat(step["y"])
        let w = step["width"] > 0 ? CGFloat(step["width"]) : iw - x + CGFloat(step["width"])
        let h = step["height"] > 0 ? CGFloat(step["height"]) : ih - y + CGFloat(step["height"])
        let anchor = Anchor(rawValue: Int(step["anchor"])) ?? .topLeft
        let origin = ImageOps.canvasOrigin(imageSize: CGSize(width: w + 2 * x, height: h + 2 * y), canvas: CGSize(width: iw, height: ih), anchor: anchor)
        return CGRect(x: origin.x + x, y: origin.y + y, width: w, height: h)
    }
}

public enum BatchMode: Int, Codable, CaseIterable {
    case convert, rename, convertAndRename

    public var title: String { ["Batch conversion", "Batch rename", "Batch conversion - Rename result files"][rawValue] }
    public var converts: Bool { self != .rename }
    public var renames: Bool { self != .convert }
}

public enum ConflictPolicy: Int, Codable, CaseIterable {
    case rename, skip, overwrite

    public var title: String { ["Add a number (name (2).jpg)", "Skip the file", "Overwrite existing files"][rawValue] }
}

public enum TextCase: Int, Codable, CaseIterable {
    case unchanged, lower, upper

    public var title: String { ["Unchanged", "lowercase", "UPPERCASE"][rawValue] }

    public func apply(_ text: String) -> String {
        [text, text.lowercased(), text.uppercased()][rawValue]
    }
}

public struct Replacement: Codable, Equatable {
    public var find: String
    public var replace: String
    public var isRegex: Bool

    public init(find: String, replace: String, isRegex: Bool = false) {
        self.find = find
        self.replace = replace
        self.isRegex = isRegex
    }

    public func apply(_ text: String) -> String {
        guard !find.isEmpty else { return text }
        return text.replacingOccurrences(of: find, with: replace, options: isRegex ? .regularExpression : .caseInsensitive)
    }
}

/// Everything the Batch Conversion/Rename dialog configures; saved as presets.
public struct BatchSettings: Codable, Equatable {
    public var mode: BatchMode = .convert
    public var format: OutputFormat = .jpeg
    public var encode = EncodeOptions()
    public var useSteps = false
    public var steps: [ProcessingStep] = []
    public var pattern = "image_###"
    public var counterStart = 1
    public var counterStep = 1
    public var padding = 3
    public var replacements: [Replacement] = []
    public var nameCase: TextCase = .unchanged
    public var extensionCase: TextCase = .lower
    /// nil writes next to each source file.
    public var outputFolder: String?
    public var preserveStructure = false
    public var conflict: ConflictPolicy = .rename

    public init() {}
}

/// One file of the job after planning (dry run).
public struct BatchPlanItem: Equatable {
    public let source: URL
    public let destination: URL
    public var note: String?
    public var skip: Bool
}

/// Which existing files count as conflicts for a job.
struct ConflictRules {
    let policy: ConflictPolicy
    /// Converting may never write onto its own source; renaming a file to its own name is a no-op.
    let sourceIsConflict: Bool
    /// Files renamed in place free their names, so another input may take them.
    let freed: Set<String>

    init(settings: BatchSettings, inputs: [URL]) {
        policy = settings.conflict
        sourceIsConflict = settings.mode.converts
        let inPlace = settings.mode == .rename && settings.outputFolder == nil
        freed = inPlace ? Set(inputs.map { $0.canonical.path.lowercased() }) : []
    }

    func blocks(_ wanted: URL, for source: URL) -> Bool {
        let path = wanted.canonical.path.lowercased()
        let isSource = path == source.canonical.path.lowercased()
        guard !isSource else { return sourceIsConflict }
        return !freed.contains(path) && FileManager.default.fileExists(atPath: wanted.path)
    }
}

/// Computes destination names for a job without touching any file.
public enum BatchPlanner {
    public static func plan(_ inputs: [URL], settings: BatchSettings, root: URL? = nil) -> [BatchPlanItem] {
        var taken = Set<String>()
        let rules = ConflictRules(settings: settings, inputs: inputs)
        return inputs.enumerated().map { index, source in
            let wanted = destination(source, index: index, settings: settings, root: root)
            return resolve(source, wanted, rules, &taken)
        }
    }

    static func destination(_ source: URL, index: Int, settings: BatchSettings, root: URL?) -> URL {
        let name = baseName(source, index: index, settings: settings)
        let ext = settings.extensionCase.apply(settings.mode.converts ? settings.format.fileExtension : source.pathExtension)
        return folder(for: source, settings: settings, root: root).appendingPathComponent(ext.isEmpty ? name : "\(name).\(ext)")
    }

    static func baseName(_ source: URL, index: Int, settings: BatchSettings) -> String {
        let original = source.deletingPathExtension().lastPathComponent
        guard settings.mode.renames else { return original }
        let counter = settings.counterStart + index * settings.counterStep
        let rendered = RenamePattern(settings.pattern, padding: settings.padding)
            .render(RenameSource(url: source, counter: counter) { try? ImageDecoder.info(for: source) })
        let replaced = settings.replacements.reduce(rendered) { $1.apply($0) }
        return settings.nameCase.apply(RenamePattern.safe(replaced))
    }

    /// Output folder; with "preserve structure", sub-paths below `root` are recreated.
    static func folder(for source: URL, settings: BatchSettings, root: URL?) -> URL {
        let parent = source.deletingLastPathComponent()
        guard let output = settings.outputFolder.map({ URL(fileURLWithPath: $0) }) else { return parent }
        guard settings.preserveStructure, let root = root else { return output }
        let relative = parent.canonical.pathComponents.dropFirst(root.canonical.pathComponents.count)
        return relative.reduce(output) { $0.appendingPathComponent($1) }
    }

    /// Applies the conflict policy against existing files and names already used in this job.
    static func resolve(_ source: URL, _ wanted: URL, _ rules: ConflictRules, _ taken: inout Set<String>) -> BatchPlanItem {
        let clash = taken.contains(wanted.path.lowercased()) || rules.blocks(wanted, for: source)
        let item = clash ? handleClash(source, wanted, rules.policy, taken) : BatchPlanItem(source: source, destination: wanted, note: nil, skip: false)
        if !item.skip { taken.insert(item.destination.path.lowercased()) }
        return item
    }

    static func handleClash(_ source: URL, _ wanted: URL, _ policy: ConflictPolicy, _ taken: Set<String>) -> BatchPlanItem {
        let notes: [ConflictPolicy: (URL, String, Bool)] = [
            .rename: (uniqueName(wanted, taken), "renamed to avoid a name conflict", false),
            .skip: (wanted, "skipped: a file with this name exists", true),
            .overwrite: (wanted, "will overwrite the existing file", taken.contains(wanted.path.lowercased()))
        ]
        let (url, note, skip) = notes[policy] ?? (wanted, "", true)
        return BatchPlanItem(source: source, destination: url, note: note, skip: skip)
    }

    static func uniqueName(_ wanted: URL, _ taken: Set<String>) -> URL {
        let folder = wanted.deletingLastPathComponent()
        let base = wanted.deletingPathExtension().lastPathComponent, ext = wanted.pathExtension
        for n in 2... {
            let candidate = folder.appendingPathComponent(FileOperations.numbered(base, n, ext))
            if !taken.contains(candidate.path.lowercased()) && !FileManager.default.fileExists(atPath: candidate.path) { return candidate }
        }
        return wanted
    }
}
