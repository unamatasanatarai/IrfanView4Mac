import AppKit
import ImageIO
import UniformTypeIdentifiers

public enum ImageError: Error, Equatable, LocalizedError {
    case unreadable(String)
    case noImage(String)
    case tooLarge(Int, Int)
    case encodeFailed(String)
    case unsupportedFormat(String)

    public var errorDescription: String? {
        switch self {
        case .unreadable(let name): return "\(name) could not be read. The file may be damaged or in an unsupported format."
        case .noImage(let name): return "\(name) does not contain an image."
        case .tooLarge(let w, let h): return "The image is too large to open (\(w) × \(h) pixels)."
        case .encodeFailed(let format): return "The image could not be saved as \(format)."
        case .unsupportedFormat(let format): return "\(format) is not supported for saving on this Mac."
        }
    }
}

/// Facts about an image file, read without decoding pixels.
public struct ImageInfo {
    public var url: URL
    public var typeIdentifier: String
    /// Pixel size after EXIF orientation is applied.
    public var pixelWidth: Int
    public var pixelHeight: Int
    public var bitsPerPixel: Int
    public var hasAlpha: Bool
    public var colorModel: String
    public var dpi: Double
    public var orientation: Int
    public var frameCount: Int
    public var fileSize: Int64
    public var modificationDate: Date?
    public var creationDate: Date?
    public var profileName: String?
    public var properties: [String: Any]

    public var formatName: String { ImageFormatNames.name(for: typeIdentifier) }
    public var pixelSize: CGSize { CGSize(width: pixelWidth, height: pixelHeight) }
    /// Uncompressed size of the decoded bitmap, as IrfanView reports it next to the file size.
    public var memorySize: Int64 { Int64(pixelWidth) * Int64(pixelHeight) * Int64(max(bitsPerPixel, 8) / 8) }
}

public struct DecodedImage {
    public let info: ImageInfo
    public let cgImage: CGImage
}

public enum ImageFormatNames {
    static let names: [String: String] = [
        "public.jpeg": "JPEG", "public.png": "PNG", "public.tiff": "TIFF", "com.microsoft.bmp": "BMP",
        "com.compuserve.gif": "GIF", "public.heic": "HEIC", "public.heif": "HEIF", "org.webmproject.webp": "WebP",
        "com.adobe.pdf": "PDF", "com.microsoft.ico": "ICO", "com.apple.icns": "ICNS", "com.truevision.tga-image": "TGA",
        "public.jpeg-2000": "JPEG 2000", "com.ilm.openexr-image": "OpenEXR", "com.adobe.photoshop-image": "PSD",
        "public.avif": "AVIF", "com.adobe.raw-image": "DNG", "public.pbm": "PBM", "public.radiance": "HDR"
    ]

    public static func name(for typeIdentifier: String) -> String {
        if let known = names[typeIdentifier] { return known }
        let ext = UTType(typeIdentifier)?.preferredFilenameExtension
        return ext?.uppercased() ?? typeIdentifier
    }
}

public enum ImageDecoder {
    /// Images above this many pixels are refused before any allocation.
    public static let maxPixels = 600_000_000

    public static func source(for url: URL) throws -> CGImageSource {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, options),
              CGImageSourceGetType(source) != nil else { throw ImageError.unreadable(url.lastPathComponent) }
        guard CGImageSourceGetCount(source) > 0 else { throw ImageError.noImage(url.lastPathComponent) }
        return source
    }

    public static func info(for url: URL) throws -> ImageInfo {
        try info(for: url, source: source(for: url))
    }

    static func info(for url: URL, source: CGImageSource) throws -> ImageInfo {
        let reader = PropertyReader(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any] ?? [:])
        let size = orientedSize(reader.pixelWidth, reader.pixelHeight, reader.orientation)
        guard size.width * size.height <= maxPixels else { throw ImageError.tooLarge(size.width, size.height) }
        let file = FileAttributes(url: url)
        return ImageInfo(
            url: url, typeIdentifier: typeIdentifier(of: source),
            pixelWidth: size.width, pixelHeight: size.height,
            bitsPerPixel: reader.bitsPerPixel, hasAlpha: reader.bool(kCGImagePropertyHasAlpha),
            colorModel: reader.colorModel, dpi: reader.dpi,
            orientation: reader.orientation, frameCount: CGImageSourceGetCount(source),
            fileSize: file.size, modificationDate: file.modified, creationDate: file.created,
            profileName: reader.string(kCGImagePropertyProfileName), properties: reader.props)
    }

    static func typeIdentifier(of source: CGImageSource) -> String {
        CGImageSourceGetType(source).map { $0 as String } ?? "public.image"
    }

    /// EXIF orientations 5–8 swap width and height.
    public static func orientedSize(_ width: Int, _ height: Int, _ orientation: Int) -> (width: Int, height: Int) {
        orientation >= 5 ? (height, width) : (width, height)
    }

    /// Decodes the first frame with EXIF orientation applied, optionally downsampled to `maxPixelSize` on the long side.
    public static func decode(_ url: URL, maxPixelSize: Int? = nil) throws -> DecodedImage {
        let src = try source(for: url)
        let info = try info(for: url, source: src)
        let longSide = max(info.pixelWidth, info.pixelHeight)
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: max(1, min(maxPixelSize ?? longSide, longSide))
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(src, 0, options as CFDictionary) else {
            throw ImageError.unreadable(url.lastPathComponent)
        }
        return DecodedImage(info: info, cgImage: image)
    }

    /// Every type identifier ImageIO can read on this Mac.
    public static let readableTypes: [String] = (CGImageSourceCopyTypeIdentifiers() as? [String]) ?? []

    public static let readableExtensions: Set<String> = {
        var result = Set<String>()
        for id in readableTypes {
            let tags = UTType(id)?.tags[.filenameExtension] ?? []
            result.formUnion(tags.map { $0.lowercased() })
        }
        return result
    }()

    public static func isReadableExtension(_ url: URL) -> Bool {
        readableExtensions.contains(url.pathExtension.lowercased())
    }
}

public extension URL {
    /// Path form used for comparing files: symlinks resolved (so /var and /private/var agree) and standardized.
    var canonical: URL { resolvingSymlinksInPath().standardizedFileURL }
}

/// Size and dates of a file on disk.
struct FileAttributes {
    let size: Int64
    let modified: Date?
    let created: Date?

    init(url: URL) {
        var fresh = url
        fresh.removeAllCachedResourceValues()
        let values = try? fresh.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey, .creationDateKey])
        size = Int64(values?.fileSize ?? 0)
        modified = values?.contentModificationDate
        created = values?.creationDate
    }
}

/// Typed reads from an ImageIO property dictionary.
struct PropertyReader {
    let props: [String: Any]

    init(_ props: [String: Any]) {
        self.props = props
    }

    func value(_ key: CFString) -> Any? { props[key as String] }
    func int(_ key: CFString) -> Int? { (value(key) as? NSNumber)?.intValue }
    func double(_ key: CFString) -> Double? { (value(key) as? NSNumber)?.doubleValue }
    func string(_ key: CFString) -> String? { value(key) as? String }
    func bool(_ key: CFString) -> Bool { (value(key) as? NSNumber)?.boolValue ?? false }

    var orientation: Int { int(kCGImagePropertyOrientation) ?? 1 }
    var pixelWidth: Int { int(kCGImagePropertyPixelWidth) ?? 0 }
    var pixelHeight: Int { int(kCGImagePropertyPixelHeight) ?? 0 }
    var colorModel: String { string(kCGImagePropertyColorModel) ?? "RGB" }
    var dpi: Double { double(kCGImagePropertyDPIWidth) ?? 72 }

    var bitsPerPixel: Int {
        let depth = int(kCGImagePropertyDepth) ?? 8
        return depth * channelCount
    }

    var channelCount: Int {
        let base = string(kCGImagePropertyColorModel) == (kCGImagePropertyColorModelGray as String) ? 1 : 3
        return base + (bool(kCGImagePropertyHasAlpha) ? 1 : 0)
    }
}
