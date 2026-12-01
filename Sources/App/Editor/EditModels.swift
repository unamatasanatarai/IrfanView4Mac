import AppKit

/// Resize/Resample dialog state: width/height in pixels or percent, optional aspect lock.
public struct ResizeModel: Equatable {
    public enum Unit: String, CaseIterable {
        case pixels, percent
    }

    public struct Preset: Equatable {
        public let title: String
        public let size: CGSize?
        public let factor: Double?
    }

    public static let presets: [Preset] = [
        Preset(title: "Half size", size: nil, factor: 0.5), Preset(title: "Double size", size: nil, factor: 2),
        Preset(title: "640 x 480", size: CGSize(width: 640, height: 480), factor: nil),
        Preset(title: "800 x 600", size: CGSize(width: 800, height: 600), factor: nil),
        Preset(title: "1024 x 768", size: CGSize(width: 1024, height: 768), factor: nil),
        Preset(title: "1280 x 720 (HD)", size: CGSize(width: 1280, height: 720), factor: nil),
        Preset(title: "1920 x 1080 (Full HD)", size: CGSize(width: 1920, height: 1080), factor: nil),
        Preset(title: "3840 x 2160 (4K)", size: CGSize(width: 3840, height: 2160), factor: nil)
    ]

    public let original: CGSize
    public private(set) var width: Double
    public private(set) var height: Double
    public private(set) var unit: Unit = .pixels
    public var keepAspect = true
    public var filter: ResampleFilter

    public init(original: CGSize, filter: ResampleFilter = .lanczos) {
        self.original = original
        width = Double(original.width)
        height = Double(original.height)
        self.filter = filter
    }

    var ratio: Double { original.width > 0 ? Double(original.height / original.width) : 1 }

    public mutating func setWidth(_ value: Double) {
        width = max(0, value)
        guard keepAspect else { return }
        height = unit == .percent ? width : (width * ratio).rounded()
    }

    public mutating func setHeight(_ value: Double) {
        height = max(0, value)
        guard keepAspect else { return }
        width = unit == .percent ? height : (height / ratio).rounded()
    }

    public mutating func setUnit(_ newUnit: Unit) {
        guard newUnit != unit else { return }
        let target = targetSize
        unit = newUnit
        width = newUnit == .percent ? Double(target.width) / Double(original.width) * 100 : Double(target.width)
        height = newUnit == .percent ? Double(target.height) / Double(original.height) * 100 : Double(target.height)
    }

    /// Fixed presets fit inside the preset box (keeping the aspect when locked); factor presets scale.
    public mutating func apply(_ preset: Preset) {
        setUnit(.pixels)
        let size = keepAspect ? fitted(in: box(for: preset)) : box(for: preset)
        width = Double(size.width).rounded()
        height = Double(size.height).rounded()
    }

    func box(for preset: Preset) -> CGSize {
        let factor = CGFloat(preset.factor ?? 1)
        return preset.size ?? CGSize(width: original.width * factor, height: original.height * factor)
    }

    func fitted(in box: CGSize) -> CGSize {
        let fit = min(box.width / original.width, box.height / original.height)
        return CGSize(width: original.width * fit, height: original.height * fit)
    }

    /// Output size in pixels (at least 1 × 1).
    public var targetSize: (width: Int, height: Int) {
        let scaleW = unit == .percent ? Double(original.width) / 100 : 1
        let scaleH = unit == .percent ? Double(original.height) / 100 : 1
        return (max(1, Int((width * scaleW).rounded())), max(1, Int((height * scaleH).rounded())))
    }

    public var summary: String {
        let t = targetSize
        return "New size: \(t.width) x \(t.height) pixels (\(StatusFormatter.bytes(Int64(t.width * t.height * 4))) in memory)"
    }
}

/// Canvas Size dialog state.
public struct CanvasModel: Equatable {
    public let original: CGSize
    public var width: Int
    public var height: Int
    public var anchor: Anchor = .center
    public var transparent = false
    public var fillHex = "#FFFFFF"

    public init(original: CGSize) {
        self.original = original
        width = Int(original.width)
        height = Int(original.height)
    }

    /// Adds the same margin on every side (negative values shrink the canvas).
    public mutating func addMargin(_ pixels: Int) {
        width = Int(original.width) + 2 * pixels
        height = Int(original.height) + 2 * pixels
    }

    public var isValid: Bool { width > 0 && height > 0 }

    public var fill: CGColor? {
        transparent ? nil : (NSColor(hexString: fillHex) ?? .white).cgColor
    }
}

/// Crop dialog state: a rectangle in image pixels with an optional fixed aspect ratio.
public struct CropModel: Equatable {
    public struct AspectPreset: Equatable {
        public let title: String
        public let ratio: CGFloat?
    }

    public static let aspectPresets: [AspectPreset] = [
        AspectPreset(title: "Free", ratio: nil), AspectPreset(title: "1:1", ratio: 1), AspectPreset(title: "4:3", ratio: 4.0 / 3),
        AspectPreset(title: "3:2", ratio: 1.5), AspectPreset(title: "16:9", ratio: 16.0 / 9), AspectPreset(title: "9:16", ratio: 9.0 / 16),
        AspectPreset(title: "Original", ratio: 0)
    ]

    public let imageSize: CGSize
    public private(set) var rect: CGRect
    public private(set) var ratio: CGFloat?

    public init(imageSize: CGSize, rect: CGRect? = nil) {
        self.imageSize = imageSize
        self.rect = rect ?? CGRect(origin: .zero, size: imageSize)
    }

    var bounds: CGRect { CGRect(origin: .zero, size: imageSize) }

    /// Ratio 0 means "the image's own aspect".
    public mutating func setAspect(_ newRatio: CGFloat?) {
        ratio = newRatio == 0 ? imageSize.width / max(1, imageSize.height) : newRatio
        guard let r = ratio else { return }
        let h = min(rect.width / r, bounds.maxY - rect.minY)
        rect = CGRect(x: rect.minX, y: rect.minY, width: (h * r).rounded(), height: h.rounded())
    }

    public mutating func set(x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat) {
        rect = SelectionGeometry.clamp(CGRect(x: x, y: y, width: max(1, width), height: max(1, height)), to: bounds).integral
    }

    public mutating func maximize() {
        rect = ratio.map { SelectionGeometry.maximized(aspect: $0, in: bounds) } ?? bounds
    }

    public mutating func center() {
        rect = SelectionGeometry.centered(rect, in: bounds)
    }
}

/// Custom Rotation / Straighten dialog state.
public struct RotateModel: Equatable {
    public enum Mode: Int {
        case expand, straighten
    }

    public var degrees: CGFloat = 0
    public var mode: Mode = .expand
    public var backgroundHex: String? = "#FFFFFF"

    public init() {}

    public func apply(to image: CGImage) -> CGImage? {
        guard mode == .expand else { return ImageOps.straighten(image, degrees: degrees) }
        return ImageOps.rotate(image, degrees: degrees, background: backgroundHex.flatMap(NSColor.init(hexString:))?.cgColor)
    }

    public var actionName: String { mode == .expand ? "Rotate \(MetadataFormat.trimmed(Double(degrees)))°" : "Straighten" }
}

/// Save As options.
public struct SaveOptions: Equatable {
    public var format: OutputFormat
    public var encode: EncodeOptions

    public init(format: OutputFormat, encode: EncodeOptions) {
        self.format = format
        self.encode = encode
    }

    /// Default format for saving a file of `typeIdentifier`: the same format when writable, else PNG.
    public static func defaultFormat(for typeIdentifier: String) -> OutputFormat {
        OutputFormat.forTypeIdentifier(typeIdentifier).flatMap { OutputFormat.available.contains($0) ? $0 : nil } ?? .png
    }

    /// File name with the format's extension.
    /// Where plain Save may write: the original file, if it exists and is written back in its own format.
    public static func inPlaceTarget(_ doc: ImageDocument, format: OutputFormat) -> URL? {
        let sameFormat = OutputFormat.forTypeIdentifier(doc.info.typeIdentifier) == format
        return sameFormat && !doc.isUntitled ? doc.url : nil
    }

    public static func fileName(for url: URL?, format: OutputFormat) -> String {
        let base = url?.deletingPathExtension().lastPathComponent ?? "Untitled"
        return "\(base).\(format.fileExtension)"
    }
}
