import Foundation
import ImageIO

public enum MetadataSection: String, CaseIterable {
    case general = "General"
    case camera = "Camera"
    case exposure = "Exposure"
    case lens = "Lens"
    case gps = "GPS"
    case iptc = "IPTC"
    case xmp = "XMP"
    case color = "Color Profile"
    case software = "Software"
    case otherExif = "Other EXIF"
}

public struct MetadataEntry: Equatable {
    public let section: MetadataSection
    public let key: String
    public let value: String

    public var line: String { "\(key): \(value)" }
}

/// Turns ImageIO properties and XMP into labelled, readable entries grouped by section.
public enum MetadataReader {
    typealias Field = (key: CFString, label: String)

    static let cameraFields: [Field] = [
        (kCGImagePropertyTIFFMake, "Make"), (kCGImagePropertyTIFFModel, "Model")
    ]
    static let cameraExifFields: [Field] = [(kCGImagePropertyExifBodySerialNumber, "Serial Number")]
    static let exposureFields: [Field] = [
        (kCGImagePropertyExifDateTimeOriginal, "Date Taken"), (kCGImagePropertyExifExposureTime, "Exposure Time"),
        (kCGImagePropertyExifFNumber, "Aperture"), (kCGImagePropertyExifISOSpeedRatings, "ISO"),
        (kCGImagePropertyExifExposureBiasValue, "Exposure Bias"), (kCGImagePropertyExifExposureProgram, "Exposure Program"),
        (kCGImagePropertyExifMeteringMode, "Metering Mode"), (kCGImagePropertyExifFlash, "Flash"),
        (kCGImagePropertyExifWhiteBalance, "White Balance")
    ]
    static let lensFields: [Field] = [
        (kCGImagePropertyExifLensMake, "Lens Make"), (kCGImagePropertyExifLensModel, "Lens Model"),
        (kCGImagePropertyExifFocalLength, "Focal Length"), (kCGImagePropertyExifFocalLenIn35mmFilm, "Focal Length (35 mm)")
    ]
    static let softwareFields: [Field] = [
        (kCGImagePropertyTIFFSoftware, "Software"), (kCGImagePropertyTIFFArtist, "Artist"),
        (kCGImagePropertyTIFFCopyright, "Copyright"), (kCGImagePropertyTIFFDateTime, "Date Modified"),
        (kCGImagePropertyTIFFImageDescription, "Description")
    ]

    /// Every entry for an image, in section order.
    public static func entries(for info: ImageInfo, xmp: [(String, String)] = []) -> [MetadataEntry] {
        let exif = dictionary(info.properties, kCGImagePropertyExifDictionary)
        let tiff = dictionary(info.properties, kCGImagePropertyTIFFDictionary)
        return general(info)
            + fields(.camera, tiff, cameraFields) + fields(.camera, exif, cameraExifFields)
            + fields(.exposure, exif, exposureFields) + fields(.lens, exif, lensFields)
            + gps(dictionary(info.properties, kCGImagePropertyGPSDictionary))
            + raw(.iptc, dictionary(info.properties, kCGImagePropertyIPTCDictionary))
            + xmp.map { MetadataEntry(section: .xmp, key: $0.0, value: $0.1) }
            + color(info) + fields(.software, tiff, softwareFields) + otherExif(exif)
    }

    static func dictionary(_ props: [String: Any], _ key: CFString) -> [String: Any] {
        props[key as String] as? [String: Any] ?? [:]
    }

    static func fields(_ section: MetadataSection, _ dict: [String: Any], _ list: [Field]) -> [MetadataEntry] {
        list.compactMap { field in
            dict[field.key as String].map { MetadataEntry(section: section, key: field.label, value: MetadataFormat.value($0, for: field.key as String)) }
        }
    }

    static func raw(_ section: MetadataSection, _ dict: [String: Any]) -> [MetadataEntry] {
        dict.keys.sorted().map { MetadataEntry(section: section, key: $0, value: MetadataFormat.describe(dict[$0] as Any)) }
    }

    static let knownExifKeys: Set<String> = Set((cameraExifFields + exposureFields + lensFields).map { $0.key as String })

    static func otherExif(_ exif: [String: Any]) -> [MetadataEntry] {
        raw(.otherExif, exif.filter { !knownExifKeys.contains($0.key) })
    }

    static func general(_ info: ImageInfo) -> [MetadataEntry] {
        let pairs: [(String, String)] = [
            ("File Name", info.url.lastPathComponent), ("Folder", info.url.deletingLastPathComponent().path),
            ("Format", info.formatName), ("Dimensions", "\(info.pixelWidth) x \(info.pixelHeight) pixels"),
            ("Megapixels", String(format: "%.2f MP", Double(info.pixelWidth * info.pixelHeight) / 1_000_000)),
            ("Aspect Ratio", MetadataFormat.aspectRatio(info.pixelWidth, info.pixelHeight)),
            ("Bit Depth", "\(info.bitsPerPixel) BPP"), ("Color Model", info.colorModel),
            ("Alpha Channel", info.hasAlpha ? "Yes" : "No"), ("Resolution", "\(Int(info.dpi.rounded())) DPI"),
            ("Print Size", MetadataFormat.printSize(info)), ("EXIF Orientation", "\(info.orientation)"),
            ("Frames / Pages", "\(info.frameCount)"), ("File Size", StatusFormatter.bytes(info.fileSize)),
            ("Memory Size", StatusFormatter.bytes(info.memorySize)),
            ("Created", MetadataFormat.date(info.creationDate)), ("Modified", MetadataFormat.date(info.modificationDate))
        ]
        return pairs.map { MetadataEntry(section: .general, key: $0.0, value: $0.1) }
    }

    static func color(_ info: ImageInfo) -> [MetadataEntry] {
        let name = info.profileName ?? "None (sRGB assumed)"
        return [MetadataEntry(section: .color, key: "ICC Profile", value: name)]
    }

    static func gps(_ gps: [String: Any]) -> [MetadataEntry] {
        guard !gps.isEmpty else { return [] }
        var result: [MetadataEntry] = []
        if let coordinate = GPSCoordinate(gps: gps) {
            result.append(MetadataEntry(section: .gps, key: "Latitude", value: MetadataFormat.degrees(coordinate.latitude, positive: "N", negative: "S")))
            result.append(MetadataEntry(section: .gps, key: "Longitude", value: MetadataFormat.degrees(coordinate.longitude, positive: "E", negative: "W")))
        }
        let rest = gps.filter { ![kCGImagePropertyGPSLatitude, kCGImagePropertyGPSLongitude, kCGImagePropertyGPSLatitudeRef, kCGImagePropertyGPSLongitudeRef].map { $0 as String }.contains($0.key) }
        return result + raw(.gps, rest)
    }

    /// XMP tags as (prefix:name, value) pairs.
    public static func xmp(at url: URL) -> [(String, String)] {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let metadata = CGImageSourceCopyMetadataAtIndex(source, 0, nil) else { return [] }
        var result: [(String, String)] = []
        CGImageMetadataEnumerateTagsUsingBlock(metadata, nil, [kCGImageMetadataEnumerateRecursively: true] as CFDictionary) { path, tag in
            result.append(xmpPair(path as String, tag))
            return true
        }
        return result.filter { !$0.1.isEmpty }
    }

    static func xmpPair(_ path: String, _ tag: CGImageMetadataTag) -> (String, String) {
        (path, MetadataFormat.describe(CGImageMetadataTagCopyValue(tag) as Any))
    }
}

public struct GPSCoordinate: Equatable {
    public var latitude: Double
    public var longitude: Double

    public init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }

    /// Reads signed degrees from an ImageIO GPS dictionary (applying N/S and E/W references).
    public init?(gps: [String: Any]) {
        guard let lat = (gps[kCGImagePropertyGPSLatitude as String] as? NSNumber)?.doubleValue,
              let lon = (gps[kCGImagePropertyGPSLongitude as String] as? NSNumber)?.doubleValue else { return nil }
        latitude = (gps[kCGImagePropertyGPSLatitudeRef as String] as? String) == "S" ? -lat : lat
        longitude = (gps[kCGImagePropertyGPSLongitudeRef as String] as? String) == "W" ? -lon : lon
    }
}

/// Human-readable values for metadata fields.
public enum MetadataFormat {
    static let formatters: [String: (Any) -> String] = [
        kCGImagePropertyExifExposureTime as String: { exposure(($0 as? NSNumber)?.doubleValue ?? 0) },
        kCGImagePropertyExifFNumber as String: { "f/\(trimmed(($0 as? NSNumber)?.doubleValue ?? 0))" },
        kCGImagePropertyExifFocalLength as String: { "\(trimmed(($0 as? NSNumber)?.doubleValue ?? 0)) mm" },
        kCGImagePropertyExifFocalLenIn35mmFilm as String: { "\(describe($0)) mm" },
        kCGImagePropertyExifExposureBiasValue as String: { "\(trimmed(($0 as? NSNumber)?.doubleValue ?? 0)) EV" },
        kCGImagePropertyExifFlash as String: { flash(($0 as? NSNumber)?.intValue ?? 0) }
    ]

    public static func value(_ value: Any, for key: String) -> String {
        formatters[key]?(value) ?? describe(value)
    }

    public static func describe(_ value: Any) -> String {
        if let array = value as? [Any] { return array.map(describe).joined(separator: ", ") }
        if let number = value as? NSNumber { return trimmed(number.doubleValue) }
        return "\(value)"
    }

    static func trimmed(_ value: Double) -> String {
        value == value.rounded() ? String(Int(value)) : String(format: "%.2f", value).replacingOccurrences(of: #"0+$"#, with: "", options: .regularExpression)
    }

    /// 0.004 -> "1/250 s", 2 -> "2 s".
    public static func exposure(_ seconds: Double) -> String {
        guard seconds > 0, seconds < 1 else { return "\(trimmed(seconds)) s" }
        return "1/\(Int((1 / seconds).rounded())) s"
    }

    public static func flash(_ value: Int) -> String {
        value & 1 == 1 ? "Fired" : "Did not fire"
    }

    public static func degrees(_ value: Double, positive: String, negative: String) -> String {
        String(format: "%.6f° %@", abs(value), value < 0 ? negative : positive)
    }

    public static func aspectRatio(_ width: Int, _ height: Int) -> String {
        let divisor = gcd(width, height)
        guard divisor > 0 else { return "-" }
        return String(format: "%d:%d (%.3f)", width / divisor, height / divisor, Double(width) / Double(height))
    }

    static func gcd(_ a: Int, _ b: Int) -> Int {
        b == 0 ? a : gcd(b, a % b)
    }

    public static func printSize(_ info: ImageInfo) -> String {
        let dpi = info.dpi > 0 ? info.dpi : 72
        let w = Double(info.pixelWidth) / dpi * 2.54, h = Double(info.pixelHeight) / dpi * 2.54
        return String(format: "%.2f x %.2f cm at %d DPI", w, h, Int(dpi))
    }

    static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .medium
        return f
    }()

    public static func date(_ date: Date?) -> String {
        date.map { dateFormatter.string(from: $0) } ?? "-"
    }
}

/// One-line camera summary used by the full-screen overlay: "Camera One · f/5.6 · 1/250 s · ISO 200 · 35 mm".
public enum MetadataSummary {
    public static func shortLine(_ properties: [String: Any]) -> String {
        let exif = MetadataReader.dictionary(properties, kCGImagePropertyExifDictionary)
        let tiff = MetadataReader.dictionary(properties, kCGImagePropertyTIFFDictionary)
        let parts: [String?] = [
            tiff[kCGImagePropertyTIFFModel as String].map(MetadataFormat.describe),
            exif[kCGImagePropertyExifFNumber as String].map { MetadataFormat.value($0, for: kCGImagePropertyExifFNumber as String) },
            exif[kCGImagePropertyExifExposureTime as String].map { MetadataFormat.value($0, for: kCGImagePropertyExifExposureTime as String) },
            exif[kCGImagePropertyExifISOSpeedRatings as String].map { "ISO \(MetadataFormat.describe($0))" },
            exif[kCGImagePropertyExifFocalLength as String].map { MetadataFormat.value($0, for: kCGImagePropertyExifFocalLength as String) }
        ]
        return parts.compactMap { $0 }.joined(separator: "  ·  ")
    }
}
