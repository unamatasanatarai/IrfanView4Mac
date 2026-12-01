import Foundation
import ImageIO

/// Changes to apply to image metadata. nil fields are left as they are.
public struct MetadataEdit: Equatable {
    public var artist: String?
    public var copyright: String?
    public var description: String?
    public var keywords: [String]?
    public var comment: String?
    public var dateTaken: Date?
    /// Moves every date (taken, digitized, modified) by this many seconds — e.g. to fix a camera clock.
    public var shiftSeconds: TimeInterval?
    public var gps: GPSCoordinate?
    public var removeGPS = false
    public var removeAll = false

    public init() {}

    public var isEmpty: Bool { self == MetadataEdit() }
}

public enum MetadataWriteError: Error, LocalizedError, Equatable {
    case unsupported(String)

    public var errorDescription: String? {
        switch self {
        case .unsupported(let name): return "\(name): metadata cannot be written to this file format without re-encoding."
        }
    }
}

/// Rewrites metadata without re-compressing the pixels (JPEG, PNG, TIFF, HEIC), replacing the file atomically.
public enum MetadataWriter {
    typealias Property = (dictionary: CFString, key: CFString)

    static let artist: [Property] = [(kCGImagePropertyTIFFDictionary, kCGImagePropertyTIFFArtist)]
    static let copyright: [Property] = [(kCGImagePropertyTIFFDictionary, kCGImagePropertyTIFFCopyright),
                                        (kCGImagePropertyIPTCDictionary, kCGImagePropertyIPTCCopyrightNotice)]
    static let description: [Property] = [(kCGImagePropertyTIFFDictionary, kCGImagePropertyTIFFImageDescription),
                                          (kCGImagePropertyIPTCDictionary, kCGImagePropertyIPTCCaptionAbstract)]
    static let comment: [Property] = [(kCGImagePropertyExifDictionary, kCGImagePropertyExifUserComment)]
    static let keywords: [Property] = [(kCGImagePropertyIPTCDictionary, kCGImagePropertyIPTCKeywords)]
    static let dates: [Property] = [(kCGImagePropertyExifDictionary, kCGImagePropertyExifDateTimeOriginal),
                                    (kCGImagePropertyExifDictionary, kCGImagePropertyExifDateTimeDigitized),
                                    (kCGImagePropertyTIFFDictionary, kCGImagePropertyTIFFDateTime)]

    public static func apply(_ edit: MetadataEdit, to url: URL) throws {
        let source = try ImageDecoder.source(for: url)
        let temp = url.deletingLastPathComponent().appendingPathComponent(".iv-meta-\(UUID().uuidString).\(url.pathExtension)")
        defer { try? FileManager.default.removeItem(at: temp) }
        try write(source, edit: edit, to: temp, name: url.lastPathComponent)
        _ = try FileManager.default.replaceItemAt(url, withItemAt: temp)
    }

    static func write(_ source: CGImageSource, edit: MetadataEdit, to url: URL, name: String) throws {
        let type = ImageDecoder.typeIdentifier(of: source)
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, type as CFString, 1, nil) else { throw MetadataWriteError.unsupported(name) }
        let metadata = makeMetadata(source, edit)
        let options: [CFString: Any] = [
            kCGImageDestinationMetadata: metadata, kCGImageDestinationMergeMetadata: !edit.removeAll,
            kCGImageMetadataShouldExcludeGPS: edit.removeGPS || edit.removeAll
        ]
        guard CGImageDestinationCopyImageSource(dest, source, options as CFDictionary, nil) else { throw MetadataWriteError.unsupported(name) }
    }

    static func makeMetadata(_ source: CGImageSource, _ edit: MetadataEdit) -> CGMutableImageMetadata {
        let existing = CGImageSourceCopyMetadataAtIndex(source, 0, nil)
        let metadata = existing.flatMap(CGImageMetadataCreateMutableCopy) ?? CGImageMetadataCreateMutable()
        guard !edit.removeAll else { return CGImageMetadataCreateMutable() }
        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any] ?? [:]
        texts(edit).forEach { set(metadata, $0.0, $0.1) }
        // The author is shared by TIFF Artist and IPTC By-line (XMP dc:creator, a list).
        edit.artist.map { set(metadata, [(kCGImagePropertyIPTCDictionary, kCGImagePropertyIPTCByline)], [$0] as CFArray) }
        edit.keywords.map { set(metadata, keywords, $0 as CFArray) }
        dateValues(edit, props).forEach { set(metadata, [$0.0], $0.1 as CFString) }
        edit.gps.map { setGPS(metadata, $0) }
        return metadata
    }

    static func texts(_ edit: MetadataEdit) -> [([Property], CFTypeRef)] {
        let pairs: [([Property], String?)] = [(artist, edit.artist), (copyright, edit.copyright), (description, edit.description), (comment, edit.comment)]
        return pairs.compactMap { pair in pair.1.map { (pair.0, $0 as CFString) } }
    }

    static func set(_ metadata: CGMutableImageMetadata, _ properties: [Property], _ value: CFTypeRef) {
        properties.forEach { CGImageMetadataSetValueMatchingImageProperty(metadata, $0.dictionary, $0.key, value) }
    }

    /// New values for the date fields: an exact date taken, and/or every existing date shifted.
    static func dateValues(_ edit: MetadataEdit, _ props: [String: Any]) -> [(Property, String)] {
        let exact = edit.dateTaken.map { [(dates[0], exifString($0))] } ?? []
        let shifted = edit.shiftSeconds.map { shift in dates.compactMap { shiftedValue($0, by: shift, props) } } ?? []
        return exact + shifted.filter { pair in !exact.contains { $0.0.key == pair.0.key } }
    }

    static func shiftedValue(_ property: Property, by seconds: TimeInterval, _ props: [String: Any]) -> (Property, String)? {
        let dict = MetadataReader.dictionary(props, property.dictionary)
        let date = (dict[property.key as String] as? String).flatMap(ExifTags.date)
        return date.map { (property, exifString($0.addingTimeInterval(seconds))) }
    }

    static func exifString(_ date: Date) -> String {
        StrftimeFormatter.format(date, "%Y:%m:%d %H:%M:%S")
    }

    static func setGPS(_ metadata: CGMutableImageMetadata, _ gps: GPSCoordinate) {
        let values: [(CFString, CFTypeRef)] = [
            (kCGImagePropertyGPSLatitude, abs(gps.latitude) as CFNumber), (kCGImagePropertyGPSLatitudeRef, (gps.latitude < 0 ? "S" : "N") as CFString),
            (kCGImagePropertyGPSLongitude, abs(gps.longitude) as CFNumber), (kCGImagePropertyGPSLongitudeRef, (gps.longitude < 0 ? "W" : "E") as CFString)
        ]
        values.forEach { CGImageMetadataSetValueMatchingImageProperty(metadata, kCGImagePropertyGPSDictionary, $0.0, $0.1) }
    }

    /// Applies an edit to many files; returns an error message per failed file.
    public static func apply(_ edit: MetadataEdit, to urls: [URL]) -> [String] {
        urls.compactMap { url in
            do {
                try apply(edit, to: url)
                return nil
            } catch {
                return error.localizedDescription
            }
        }
    }
}

/// Current values shown when the editor opens.
public struct MetadataSnapshot: Equatable {
    public var artist = ""
    public var copyright = ""
    public var description = ""
    public var keywords = ""
    public var comment = ""
    public var dateTaken = ""

    public init(properties: [String: Any]) {
        let tiff = MetadataReader.dictionary(properties, kCGImagePropertyTIFFDictionary)
        let exif = MetadataReader.dictionary(properties, kCGImagePropertyExifDictionary)
        let iptc = MetadataReader.dictionary(properties, kCGImagePropertyIPTCDictionary)
        artist = MetadataSnapshot.text(tiff[kCGImagePropertyTIFFArtist as String])
        copyright = MetadataSnapshot.text(tiff[kCGImagePropertyTIFFCopyright as String])
        description = MetadataSnapshot.text(tiff[kCGImagePropertyTIFFImageDescription as String])
        keywords = MetadataSnapshot.text(iptc[kCGImagePropertyIPTCKeywords as String])
        comment = MetadataSnapshot.text(exif[kCGImagePropertyExifUserComment as String])
        dateTaken = MetadataSnapshot.text(exif[kCGImagePropertyExifDateTimeOriginal as String])
    }

    static func text(_ value: Any?) -> String {
        value.map(MetadataFormat.describe) ?? ""
    }
}
