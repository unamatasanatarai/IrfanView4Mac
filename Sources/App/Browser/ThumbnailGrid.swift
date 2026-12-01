import AppKit

/// One cell of the grid: thumbnail, file name and a tag mark.
public final class ThumbnailItem: NSCollectionViewItem {
    public static let identifier = NSUserInterfaceItemIdentifier("ThumbnailItem")
    let thumbnail = NSImageView()
    let label = NSTextField(labelWithString: "")
    let tagMark = NSTextField(labelWithString: "✓")
    public private(set) var url: URL?

    public override func loadView() {
        let root = ThumbnailCellView()
        thumbnail.imageScaling = .scaleProportionallyDown
        label.alignment = .center
        label.font = .systemFont(ofSize: 11)
        label.lineBreakMode = .byTruncatingMiddle
        tagMark.textColor = .systemGreen
        tagMark.font = .boldSystemFont(ofSize: 14)
        [thumbnail, label, tagMark].forEach(root.addSubview)
        view = root
        imageView = thumbnail
        textField = label
    }

    public override func viewDidLayout() {
        super.viewDidLayout()
        let b = view.bounds
        let labelHeight: CGFloat = label.isHidden ? 0 : 18
        thumbnail.frame = NSRect(x: 4, y: labelHeight + 4, width: b.width - 8, height: b.height - labelHeight - 8)
        label.frame = NSRect(x: 2, y: 2, width: b.width - 4, height: 16)
        tagMark.frame = NSRect(x: b.width - 20, y: b.height - 22, width: 18, height: 18)
    }

    public override var isSelected: Bool {
        didSet { updateHighlight() }
    }

    func updateHighlight() {
        (view as? ThumbnailCellView)?.isHighlighted = isSelected
    }

    public func configure(url: URL, tagged: Bool, showLabel: Bool) {
        self.url = url
        label.stringValue = url.lastPathComponent
        label.isHidden = !showLabel
        tagMark.isHidden = !tagged
        thumbnail.image = nil
        view.toolTip = url.path
        view.needsLayout = true
    }

    public func setThumbnail(_ image: CGImage?, for url: URL) {
        guard url == self.url, let image = image else { return }
        thumbnail.image = NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
    }
}

/// Cell background that draws the selection with system colours, so it follows light and dark mode.
final class ThumbnailCellView: NSView {
    var isHighlighted = false {
        didSet { needsDisplay = true }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard isHighlighted else { return }
        NSColor.selectedContentBackgroundColor.withAlphaComponent(0.55).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill()
    }
}

/// Grid that reports double-clicks, Return and context-menu requests.
public final class ThumbnailCollectionView: NSCollectionView {
    public var onOpen: (() -> Void)?
    public var menuProvider: (() -> NSMenu?)?

    public override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
        if event.clickCount == 2 { onOpen?() }
    }

    public override func keyDown(with event: NSEvent) {
        guard event.charactersIgnoringModifiers == "\r" else { return super.keyDown(with: event) }
        onOpen?()
    }

    public override func menu(for event: NSEvent) -> NSMenu? {
        selectItemUnder(event)
        return menuProvider?()
    }

    /// Right-clicking an unselected item selects it first (Finder behaviour).
    func selectItemUnder(_ event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let path = indexPathForItem(at: point), !selectionIndexPaths.contains(path) else { return }
        selectionIndexPaths = [path]
    }
}
