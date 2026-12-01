import AppKit

/// What gets printed: an image (decoded on demand) and its name.
public struct PrintItem {
    public let name: String
    public let pixelSize: CGSize
    let load: (Int) -> CGImage?

    public init(name: String, pixelSize: CGSize, load: @escaping (Int) -> CGImage?) {
        self.name = name
        self.pixelSize = pixelSize
        self.load = load
    }

    /// An image already in memory (the viewer's edited image or its selection).
    public static func image(_ image: CGImage, name: String) -> PrintItem {
        PrintItem(name: name, pixelSize: CGSize(width: image.width, height: image.height)) { _ in image }
    }

    /// A file, decoded at print time no larger than the page needs.
    public static func file(_ url: URL) -> PrintItem? {
        guard let info = try? ImageDecoder.info(for: url) else { return nil }
        return PrintItem(name: url.lastPathComponent, pixelSize: info.pixelSize) { maxPixel in
            try? ImageDecoder.decode(url, maxPixelSize: maxPixel).cgImage
        }
    }
}

/// One image per page, scaled to fit the printable area and centred. Paper, orientation, scaling,
/// copies and preview are all left to the system print panel.
public final class ImagePrintView: NSView {
    let items: [PrintItem]
    var pageSize: CGSize

    public init(items: [PrintItem], printInfo: NSPrintInfo) {
        self.items = items
        pageSize = ImagePrintView.printableSize(printInfo)
        super.init(frame: NSRect(origin: .zero, size: pageSize))
    }

    required init?(coder: NSCoder) { nil }

    public override var isFlipped: Bool { true }

    /// Paper minus margins.
    static func printableSize(_ info: NSPrintInfo) -> CGSize {
        CGSize(width: max(1, info.paperSize.width - info.leftMargin - info.rightMargin),
               height: max(1, info.paperSize.height - info.topMargin - info.bottomMargin))
    }

    /// Re-measures for the paper chosen in the print panel, then reports one page per image.
    public override func knowsPageRange(_ range: NSRangePointer) -> Bool {
        if let info = NSPrintOperation.current?.printInfo { pageSize = ImagePrintView.printableSize(info) }
        setFrameSize(NSSize(width: pageSize.width, height: pageSize.height * CGFloat(max(1, items.count))))
        range.pointee = NSRange(location: 1, length: max(1, items.count))
        return true
    }

    public override func rectForPage(_ page: Int) -> NSRect {
        NSRect(x: 0, y: CGFloat(page - 1) * pageSize.height, width: pageSize.width, height: pageSize.height)
    }

    public override func draw(_ dirtyRect: NSRect) {
        for (index, item) in items.enumerated() where rectForPage(index + 1).intersects(dirtyRect) {
            draw(item, in: rectForPage(index + 1))
        }
    }

    func draw(_ item: PrintItem, in page: CGRect) {
        let rect = ImagePrintView.fit(item.pixelSize, in: page)
        guard let ctx = NSGraphicsContext.current?.cgContext,
              let image = item.load(ImagePrintView.printPixels(rect)) else { return }
        CanvasDrawing.draw(image, in: rect, context: ctx, quality: .high)
    }

    /// Pixels needed along the longer side to print `rect` (in points) at 300 dpi.
    static func printPixels(_ rect: CGRect) -> Int {
        let longest: CGFloat = max(rect.width, rect.height)
        return Int(longest / 72 * 300)
    }

    /// The largest rectangle of the image's aspect that fits in `box`, centred.
    static func fit(_ size: CGSize, in box: CGRect) -> CGRect {
        let sx: CGFloat = box.width / max(1, size.width)
        let sy: CGFloat = box.height / max(1, size.height)
        let scale: CGFloat = min(sx, sy)
        let w = size.width * scale, h = size.height * scale
        return CGRect(x: box.midX - w / 2, y: box.midY - h / 2, width: w, height: h)
    }
}

/// File > Print: hands the images to the standard macOS print panel.
public enum ImagePrinter {
    /// A print operation with the system panel; orientation starts from the first image's shape.
    public static func operation(_ items: [PrintItem]) -> NSPrintOperation {
        let info = NSPrintInfo.shared.copy() as! NSPrintInfo
        info.orientation = (items.first.map { $0.pixelSize.width > $0.pixelSize.height } ?? false) ? .landscape : .portrait
        info.horizontalPagination = .clip
        info.verticalPagination = .clip
        let operation = NSPrintOperation(view: ImagePrintView(items: items, printInfo: info), printInfo: info)
        operation.jobTitle = items.count == 1 ? items[0].name : "\(items.count) images"
        operation.printPanel.options.formUnion([.showsPaperSize, .showsOrientation, .showsScaling, .showsPreview])
        return operation
    }

    /// Shows the print panel as a sheet on `window`.
    public static func run(_ items: [PrintItem], in window: NSWindow?) {
        guard let window = window, !items.isEmpty else { return }
        operation(items).runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
    }
}
