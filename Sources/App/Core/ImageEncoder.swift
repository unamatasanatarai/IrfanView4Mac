import AppKit
import ImageIO

/// Output formats the app can write with the system codecs.
public enum OutputFormat: String, CaseIterable, Codable {
    case jpeg, png, tiff, bmp, gif, heic, jpeg2000, pdf

    static let typeIdentifiers: [OutputFormat: String] = [
        .jpeg: "public.jpeg", .png: "public.png", .tiff: "public.tiff", .bmp: "com.microsoft.bmp",
        .gif: "com.compuserve.gif", .heic: "public.heic", .jpeg2000: "public.jpeg-2000", .pdf: "com.adobe.pdf"
    ]

    public var typeIdentifier: String { OutputFormat.typeIdentifiers[self] ?? "public.data" }

    public var fileExtension: String {
        switch self {
        case .jpeg: return "jpg"
        case .tiff: return "tif"
        case .jpeg2000: return "jp2"
        default: return rawValue
        }
    }

    public var displayName: String { ImageFormatNames.name(for: typeIdentifier) }
    public var supportsQuality: Bool { [.jpeg, .heic, .jpeg2000].contains(self) }
    public var supportsMetadata: Bool { [.jpeg, .tiff, .png, .heic].contains(self) }
    public var supportsAlpha: Bool { ![.jpeg, .bmp].contains(self) }

    /// Formats this Mac's ImageIO can actually encode.
    public static var available: [OutputFormat] {
        let writable = Set((CGImageDestinationCopyTypeIdentifiers() as? [String]) ?? [])
        return allCases.filter { writable.contains($0.typeIdentifier) }
    }

    public static func forExtension(_ ext: String) -> OutputFormat? {
        let lower = ext.lowercased()
        let aliases = ["jpeg": OutputFormat.jpeg, "jpe": .jpeg, "tiff": .tiff, "heif": .heic, "j2k": .jpeg2000]
        return aliases[lower] ?? allCases.first { $0.fileExtension == lower || $0.rawValue == lower }
    }

    public static func forTypeIdentifier(_ id: String) -> OutputFormat? {
        allCases.first { $0.typeIdentifier == id }
    }
}

public struct EncodeOptions: Equatable, Codable {
    /// 0...1 lossy quality.
    public var quality: Double = 0.9
    public var progressive = false
    /// Keep EXIF/IPTC/XMP/GPS from the source.
    public var keepMetadata = true
    public var dpi: Double?

    public init(quality: Double = 0.9, progressive: Bool = false, keepMetadata: Bool = true, dpi: Double? = nil) {
        self.quality = quality
        self.progressive = progressive
        self.keepMetadata = keepMetadata
        self.dpi = dpi
    }
}

public enum ImageEncoder {
    static let metadataKeys: [CFString] = [
        kCGImagePropertyExifDictionary, kCGImagePropertyIPTCDictionary, kCGImagePropertyGPSDictionary,
        kCGImagePropertyTIFFDictionary, kCGImagePropertyExifAuxDictionary
    ]

    public static func pngData(_ image: CGImage) throws -> Data {
        try data(image, format: .png, options: EncodeOptions(keepMetadata: false))
    }

    /// Properties written with the image. Orientation is always reset to 1 because pixels are stored upright.
    static func properties(format: OutputFormat, options: EncodeOptions, source: [String: Any]) -> [CFString: Any] {
        var props: [CFString: Any] = [kCGImagePropertyOrientation: 1]
        if format.supportsQuality { props[kCGImageDestinationLossyCompressionQuality] = options.quality }
        if options.keepMetadata { copyMetadata(from: source, into: &props) }
        if let dpi = options.dpi ?? (source[kCGImagePropertyDPIWidth as String] as? Double) {
            props[kCGImagePropertyDPIWidth] = dpi
            props[kCGImagePropertyDPIHeight] = dpi
        }
        if options.progressive { props[kCGImagePropertyJFIFDictionary] = [kCGImagePropertyJFIFIsProgressive: true] }
        return props
    }

    static func copyMetadata(from source: [String: Any], into props: inout [CFString: Any]) {
        for key in metadataKeys {
            guard var dict = source[key as String] as? [String: Any] else { continue }
            dict[kCGImagePropertyTIFFOrientation as String] = nil
            props[key] = dict
        }
    }

    public static func data(_ image: CGImage, format: OutputFormat, options: EncodeOptions, sourceProperties: [String: Any] = [:]) throws -> Data {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, format.typeIdentifier as CFString, 1, nil) else {
            throw ImageError.unsupportedFormat(format.displayName)
        }
        let props = properties(format: format, options: options, source: sourceProperties)
        CGImageDestinationAddImage(dest, prepared(image, for: format), props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw ImageError.encodeFailed(format.displayName) }
        return data as Data
    }

    /// Formats without alpha get the image flattened onto white so transparent areas do not turn black.
    static func prepared(_ image: CGImage, for format: OutputFormat) -> CGImage {
        guard !format.supportsAlpha, ImageOps.hasAlpha(image) else { return image }
        return ImageOps.flatten(image, background: CGColor(red: 1, green: 1, blue: 1, alpha: 1)) ?? image
    }

    /// Writes atomically: encodes to a temporary file in the destination folder, then moves it into place.
    public static func write(_ image: CGImage, to url: URL, format: OutputFormat, options: EncodeOptions, sourceProperties: [String: Any] = [:]) throws {
        let encoded = try data(image, format: format, options: options, sourceProperties: sourceProperties)
        try encoded.write(to: url, options: .atomic)
    }
}
