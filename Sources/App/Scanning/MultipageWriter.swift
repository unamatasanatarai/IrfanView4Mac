import AppKit
import ImageIO

/// Combines images into one multipage PDF or TIFF (e.g. the pages of a batch scan).
public enum MultipageWriter {
    public enum Format: String, CaseIterable {
        case pdf, tiff

        public var fileExtension: String { self == .pdf ? "pdf" : "tif" }
        public var title: String { self == .pdf ? "Multipage PDF" : "Multipage TIFF" }
    }

    public static func write(_ urls: [URL], to output: URL, format: Format) throws {
        guard !urls.isEmpty else { throw ImageError.noImage("No pages") }
        try format == .pdf ? writePDF(urls, to: output) : writeTIFF(urls, to: output)
    }

    /// One PDF page per image, sized to the image's physical size (its DPI).
    static func writePDF(_ urls: [URL], to output: URL) throws {
        guard let consumer = CGDataConsumer(url: output as CFURL), let ctx = CGContext(consumer: consumer, mediaBox: nil, nil) else {
            throw ImageError.encodeFailed("PDF")
        }
        for url in urls {
            let decoded = try ImageDecoder.decode(url)
            var box = CGRect(origin: .zero, size: pageSize(decoded.info))
            ctx.beginPage(mediaBox: &box)
            ctx.draw(decoded.cgImage, in: box)
            ctx.endPage()
        }
        ctx.closePDF()
    }

    static func pageSize(_ info: ImageInfo) -> CGSize {
        let dpi = info.dpi > 0 ? info.dpi : 72
        return CGSize(width: Double(info.pixelWidth) / dpi * 72, height: Double(info.pixelHeight) / dpi * 72)
    }

    /// One TIFF frame per image (LZW compressed), keeping each image's resolution.
    static func writeTIFF(_ urls: [URL], to output: URL) throws {
        guard let dest = CGImageDestinationCreateWithURL(output as CFURL, "public.tiff" as CFString, urls.count, nil) else {
            throw ImageError.encodeFailed("TIFF")
        }
        for url in urls {
            let decoded = try ImageDecoder.decode(url)
            let props: [CFString: Any] = [
                kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFCompression: 5],
                kCGImagePropertyDPIWidth: decoded.info.dpi, kCGImagePropertyDPIHeight: decoded.info.dpi
            ]
            CGImageDestinationAddImage(dest, decoded.cgImage, props as CFDictionary)
        }
        guard CGImageDestinationFinalize(dest) else { throw ImageError.encodeFailed("TIFF") }
    }

    /// Number of pages in a PDF or frames in an image file (for checks and the info panel).
    public static func pageCount(_ url: URL) -> Int {
        if url.pathExtension.lowercased() == "pdf" { return CGPDFDocument(url as CFURL)?.numberOfPages ?? 0 }
        return CGImageSourceCreateWithURL(url as CFURL, nil).map(CGImageSourceGetCount) ?? 0
    }
}

/// Pages scanned in this session, in order, with the folder they are saved to.
public final class ScanSession {
    public private(set) var pages: [URL] = []
    public var folder: URL
    public var onChange: (() -> Void)?

    public init(folder: URL) {
        self.folder = folder
    }

    /// The default scan folder: ~/Pictures/Scans.
    public static func defaultFolder() -> URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Pictures").appendingPathComponent("Scans")
    }

    public func add(_ url: URL) {
        pages.append(url)
        onChange?()
    }

    public func remove(at index: Int) {
        guard pages.indices.contains(index) else { return }
        pages.remove(at: index)
        onChange?()
    }

    public func move(from index: Int, by delta: Int) {
        guard pages.indices.contains(index), pages.indices.contains(index + delta) else { return }
        pages.swapAt(index, index + delta)
        onChange?()
    }

    public func clear() {
        pages = []
        onChange?()
    }

    /// Default name for the combined document: "Scan 2026-11-30 14.05.pdf", made unique in the folder.
    public func documentURL(_ format: MultipageWriter.Format, now: Date = Date()) -> URL {
        let name = "Scan \(StrftimeFormatter.format(now, "%Y-%m-%d %H.%M")).\(format.fileExtension)"
        return FileOperations.uniqueURL(for: name, in: folder)
    }

    /// Writes all pages into one document and returns its URL.
    public func combine(_ format: MultipageWriter.Format, to url: URL? = nil) throws -> URL {
        let output = url ?? documentURL(format)
        try FileManager.default.createDirectory(at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
        try MultipageWriter.write(pages, to: output, format: format)
        return output
    }
}
