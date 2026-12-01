import AppKit

public enum ScrollAction: Equatable {
    case pan(CGFloat, CGFloat)
    case zoom(up: Bool)
    case navigate(next: Bool)
    case none
}

/// Decides what a scroll event does: ⌘+scroll zooms; trackpads pan; a mouse wheel zooms (if preferred),
/// pans a large image, or else moves to the next/previous file like IrfanView.
public enum ScrollPolicy {
    public static func action(dx: CGFloat, dy: CGFloat, precise: Bool, command: Bool, wheelZooms: Bool, canPan: Bool) -> ScrollAction {
        if command || (wheelZooms && !precise) { return vertical(dy) { .zoom(up: $0 > 0) } }
        if precise || canPan { return .pan(dx, dy) }
        return vertical(dy) { .navigate(next: $0 < 0) }
    }

    static func vertical(_ dy: CGFloat, _ make: (CGFloat) -> ScrollAction) -> ScrollAction {
        dy == 0 ? .none : make(dy)
    }
}

public protocol ImageCanvasDelegate: AnyObject {
    func canvasZoomDidChange(_ canvas: ImageCanvasView)
    func canvas(_ canvas: ImageCanvasView, navigate next: Bool)
    func canvas(_ canvas: ImageCanvasView, didReceiveDroppedURLs urls: [URL])
    func canvasSelectionDidChange(_ canvas: ImageCanvasView)
}

/// Draws the image with zoom, pan, checkerboard for transparency, and the crop selection overlay.
public final class ImageCanvasView: NSView, PlainShortcutHost {
    public weak var delegate: ImageCanvasDelegate?
    public private(set) var image: CGImage?
    public private(set) var zoom = ZoomModel(imageSize: .zero, viewSize: .zero)
    public var defaultMode: ZoomModel.FitMode = .fitLarge
    public var lockZoom = false
    public var backgroundColor: NSColor = .darkGray { didSet { needsDisplay = true } }
    public var showsCheckerboard = true
    public var interpolation: CGInterpolationQuality = .high
    public var wheelZooms = false
    public lazy var selectionTool = SelectionTool(canvas: self)
    var spaceHeld = false
    var panStart: NSPoint?

    public override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) { nil }

    public override var isFlipped: Bool { true }
    public override var acceptsFirstResponder: Bool { true }
    public override var isOpaque: Bool { true }

    /// Shows a new image. Keeps the zoom when locked, otherwise applies the default fit mode.
    public func setImage(_ newImage: CGImage?, resetZoom: Bool = true) {
        image = newImage
        let size = newImage.map { CGSize(width: $0.width, height: $0.height) } ?? .zero
        let keep = lockZoom || !resetZoom
        let scale = zoom.scale, mode = zoom.mode
        zoom = ZoomModel(imageSize: size, viewSize: bounds.size, mode: keep ? mode : defaultMode)
        if keep && mode == .none { zoom.setScale(scale) }
        selectionTool.clear()
        zoomChanged()
    }

    func zoomChanged() {
        needsDisplay = true
        delegate?.canvasZoomDidChange(self)
    }

    public func apply(_ mode: ZoomModel.FitMode) {
        zoom.apply(mode)
        zoomChanged()
    }

    public func setScale(_ scale: CGFloat, anchor: CGPoint? = nil) {
        zoom.setScale(scale, anchor: anchor)
        zoomChanged()
    }

    public func zoomStep(up: Bool, anchor: CGPoint? = nil) {
        zoom.zoom(up: up, anchor: anchor)
        zoomChanged()
    }

    /// Double-click: toggle between fit and 100%.
    public func toggleFitActual() {
        apply(zoom.percent == 100 && zoom.mode != .fitLarge ? .fitWindow : .actual)
    }

    public override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        zoom.update(viewSize: newSize)
        zoomChanged()
    }

    // MARK: Drawing

    public override func draw(_ dirtyRect: NSRect) {
        backgroundColor.setFill()
        dirtyRect.fill()
        guard let image = image, let ctx = NSGraphicsContext.current?.cgContext else { return }
        let rect = zoom.imageRect
        if showsCheckerboard && ImageOps.hasAlpha(image) { CanvasDrawing.checkerboard(in: rect.intersection(bounds)) }
        CanvasDrawing.draw(image, in: rect, context: ctx, quality: zoom.scale >= 2 ? .none : interpolation)
        selectionTool.draw()
    }

    // MARK: Mouse

    public override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        if event.clickCount == 2 { return toggleFitActual() }
        if spaceHeld || !selectionTool.isEnabled { return beginPan(event) }
        selectionTool.mouseDown(at: point(event), modifiers: event.modifierFlags)
    }

    public override func mouseDragged(with event: NSEvent) {
        if panStart != nil { return continuePan(event) }
        selectionTool.mouseDragged(to: point(event), modifiers: event.modifierFlags)
    }

    public override func mouseUp(with event: NSEvent) {
        panStart = nil
        selectionTool.mouseUp()
        NSCursor.arrow.set()
    }

    public override func rightMouseDown(with event: NSEvent) { beginPan(event) }
    public override func rightMouseDragged(with event: NSEvent) { continuePan(event) }
    public override func rightMouseUp(with event: NSEvent) { panStart = nil }
    public override func otherMouseDown(with event: NSEvent) { beginPan(event) }
    public override func otherMouseDragged(with event: NSEvent) { continuePan(event) }
    public override func otherMouseUp(with event: NSEvent) { panStart = nil }

    func point(_ event: NSEvent) -> CGPoint {
        convert(event.locationInWindow, from: nil)
    }

    func beginPan(_ event: NSEvent) {
        panStart = point(event)
        NSCursor.closedHand.set()
    }

    func continuePan(_ event: NSEvent) {
        let p = point(event)
        let start = panStart ?? p
        panStart = p
        zoom.pan(dx: p.x - start.x, dy: p.y - start.y)
        zoomChanged()
    }

    public override func scrollWheel(with event: NSEvent) {
        let action = ScrollPolicy.action(dx: event.scrollingDeltaX, dy: event.scrollingDeltaY, precise: event.hasPreciseScrollingDeltas,
                                         command: event.modifierFlags.contains(.command), wheelZooms: wheelZooms, canPan: zoom.canPan)
        perform(action, at: point(event))
    }

    func perform(_ action: ScrollAction, at anchor: CGPoint) {
        switch action {
        case .pan(let dx, let dy): zoom.pan(dx: dx, dy: dy); zoomChanged()
        case .zoom(let up): zoomStep(up: up, anchor: anchor)
        case .navigate(let next): delegate?.canvas(self, navigate: next)
        case .none: break
        }
    }

    public override func magnify(with event: NSEvent) {
        zoom.magnify(by: event.magnification, anchor: point(event))
        zoomChanged()
    }

    // MARK: Keyboard (IrfanView extras that are not menu commands)

    public override func keyDown(with event: NSEvent) {
        guard !handleExtraKey(event.charactersIgnoringModifiers ?? "", isRepeat: event.isARepeat) else { return }
        // Offer plain keys to the menu first: otherwise the window takes Tab for focus changes and menu
        // shortcuts such as Tab (hide toolbar and status bar) never fire.
        guard NSApp.mainMenu?.performKeyEquivalent(with: event) != true else { return }
        super.keyDown(with: event)
    }

    public override func keyUp(with event: NSEvent) {
        if event.charactersIgnoringModifiers == " " { spaceHeld = false }
        super.keyUp(with: event)
    }

    /// Space/Backspace/Page keys navigate, +/- zoom. Holding Space while dragging pans.
    func handleExtraKey(_ key: String, isRepeat: Bool) -> Bool {
        if key == " " { return pressSpace(isRepeat: isRepeat) }
        guard let action = ImageCanvasView.extraKeys[key] else { return false }
        action(self)
        return true
    }

    func pressSpace(isRepeat: Bool) -> Bool {
        spaceHeld = true
        if !isRepeat { delegate?.canvas(self, navigate: true) }
        return true
    }

    static let extraKeys: [String: (ImageCanvasView) -> Void] = [
        "\u{7f}": { $0.delegate?.canvas($0, navigate: false) },
        KeyShortcut.pageUp: { $0.delegate?.canvas($0, navigate: false) },
        KeyShortcut.pageDown: { $0.delegate?.canvas($0, navigate: true) },
        "+": { $0.zoomStep(up: true) },
        "=": { $0.zoomStep(up: true) },
        "-": { $0.zoomStep(up: false) }
    ]

    // MARK: Drag and drop

    public override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        .copy
    }

    public override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        delegate?.canvas(self, didReceiveDroppedURLs: urls)
        return !urls.isEmpty
    }
}

enum CanvasDrawing {
    static func draw(_ image: CGImage, in rect: CGRect, context ctx: CGContext, quality: CGInterpolationQuality) {
        ctx.saveGState()
        ctx.interpolationQuality = quality
        // The view is flipped; flip the image back so it draws upright.
        ctx.translateBy(x: rect.minX, y: rect.maxY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(image, in: CGRect(origin: .zero, size: rect.size))
        ctx.restoreGState()
    }

    static func checkerboard(in rect: CGRect) {
        guard !rect.isNull else { return }
        NSColor(white: 0.8, alpha: 1).setFill()
        rect.fill()
        NSColor(white: 0.6, alpha: 1).setFill()
        let size: CGFloat = 8
        for y in stride(from: rect.minY - rect.minY.truncatingRemainder(dividingBy: size * 2), to: rect.maxY, by: size) {
            let shift = Int(y / size) % 2 == 0 ? 0 : size
            for x in stride(from: rect.minX - rect.minX.truncatingRemainder(dividingBy: size * 2) + shift, to: rect.maxX, by: size * 2) {
                CGRect(x: x, y: y, width: size, height: size).intersection(rect).fill()
            }
        }
    }
}
