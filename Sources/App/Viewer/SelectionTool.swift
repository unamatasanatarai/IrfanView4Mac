import AppKit

public enum SelectionHandle: CaseIterable {
    case topLeft, top, topRight, left, right, bottomLeft, bottom, bottomRight, inside

    /// Which edges a handle moves: (left, top, right, bottom).
    static let edgeTable: [SelectionHandle: [Bool]] = [
        .topLeft: [true, true, false, false], .top: [false, true, false, false], .topRight: [false, true, true, false],
        .left: [true, false, false, false], .right: [false, false, true, false], .bottomLeft: [true, false, false, true],
        .bottom: [false, false, false, true], .bottomRight: [false, false, true, true], .inside: [false, false, false, false]
    ]

    var edges: (l: Bool, t: Bool, r: Bool, b: Bool) {
        let e = SelectionHandle.edgeTable[self] ?? [false, false, false, false]
        return (e[0], e[1], e[2], e[3])
    }

    var isVerticalEdge: Bool { self == .top || self == .bottom }

    func point(in r: CGRect) -> CGPoint {
        let e = edges
        let x = e.l ? r.minX : (e.r ? r.maxX : r.midX)
        let y = e.t ? r.minY : (e.b ? r.maxY : r.midY)
        return CGPoint(x: x, y: y)
    }
}

/// Selection rectangle math in image pixel coordinates (top-left origin). Pure functions.
public enum SelectionGeometry {
    /// Rectangle spanned by a drag, optionally constrained to `aspect` (width / height).
    public static func rect(from a: CGPoint, to b: CGPoint, aspect: CGFloat?) -> CGRect {
        var w = b.x - a.x, h = b.y - a.y
        if let aspect = aspect, aspect > 0 {
            h = (abs(w) / aspect) * (h < 0 ? -1 : 1)
        }
        return CGRect(x: a.x, y: a.y, width: w, height: h).standardized
    }

    public static func resize(_ r: CGRect, handle: SelectionHandle, to p: CGPoint, aspect: CGFloat?) -> CGRect {
        let raw = dragged(r, handle: handle, to: p)
        guard let aspect = aspect, aspect > 0 else { return raw }
        return constrained(raw, handle: handle, aspect: aspect, anchorTop: !handle.edges.t, center: r.midX)
    }

    /// Moves the edges belonging to `handle` to `p`.
    static func dragged(_ r: CGRect, handle: SelectionHandle, to p: CGPoint) -> CGRect {
        let e = handle.edges
        let minX = e.l ? p.x : r.minX, maxX = e.r ? p.x : r.maxX
        let minY = e.t ? p.y : r.minY, maxY = e.b ? p.y : r.maxY
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY).standardized
    }

    /// Fixes the aspect: top/bottom handles derive width from height (centred); others derive height from width.
    static func constrained(_ r: CGRect, handle: SelectionHandle, aspect: CGFloat, anchorTop: Bool, center: CGFloat) -> CGRect {
        if handle.isVerticalEdge {
            let w = r.height * aspect
            return CGRect(x: center - w / 2, y: r.minY, width: w, height: r.height)
        }
        let h = r.width / aspect
        return CGRect(x: r.minX, y: anchorTop ? r.minY : r.maxY - h, width: r.width, height: h)
    }

    public static func move(_ r: CGRect, dx: CGFloat, dy: CGFloat, within bounds: CGRect) -> CGRect {
        let x = min(max(bounds.minX, r.minX + dx), bounds.maxX - r.width)
        let y = min(max(bounds.minY, r.minY + dy), bounds.maxY - r.height)
        return CGRect(x: x, y: y, width: r.width, height: r.height)
    }

    public static func clamp(_ r: CGRect, to bounds: CGRect) -> CGRect {
        let c = r.intersection(bounds)
        return c.isNull ? .zero : c
    }

    /// The handle under `p` (all in view coordinates), or `.inside`, or nil.
    public static func handle(at p: CGPoint, in r: CGRect, tolerance: CGFloat = 6) -> SelectionHandle? {
        let corners = SelectionHandle.allCases.filter { $0 != .inside }
        let hit = corners.first { $0.point(in: r).distance(to: p) <= tolerance }
        return hit ?? (r.contains(p) ? .inside : nil)
    }

    /// Largest rectangle with `aspect` centred in `bounds`.
    public static func maximized(aspect: CGFloat, in bounds: CGRect) -> CGRect {
        let w = min(bounds.width, bounds.height * aspect)
        let h = w / aspect
        return CGRect(x: bounds.midX - w / 2, y: bounds.midY - h / 2, width: w, height: h).integral
    }

    /// Re-centres a rectangle inside bounds without changing its size.
    public static func centered(_ r: CGRect, in bounds: CGRect) -> CGRect {
        CGRect(x: (bounds.midX - r.width / 2).rounded(), y: (bounds.midY - r.height / 2).rounded(), width: r.width, height: r.height)
    }
}

extension CGPoint {
    func distance(to p: CGPoint) -> CGFloat {
        hypot(x - p.x, y - p.y)
    }
}

/// Mouse-driven selection on the canvas: drag to create, drag handles to resize, drag inside to move.
public final class SelectionTool {
    unowned let canvas: ImageCanvasView
    public var isEnabled = true
    /// Fixed aspect ratio (width / height); nil for freeform.
    public var aspect: CGFloat?
    public var showsThirds = true
    public private(set) var selection: CGRect?
    private var activeHandle: SelectionHandle?
    private var dragOrigin: CGPoint = .zero
    private var startRect: CGRect = .zero

    init(canvas: ImageCanvasView) {
        self.canvas = canvas
    }

    var imageBounds: CGRect { CGRect(origin: .zero, size: canvas.zoom.imageSize) }

    public func set(_ rect: CGRect?) {
        selection = rect.map { SelectionGeometry.clamp($0.integral, to: imageBounds) }.flatMap { $0.isEmpty ? nil : $0 }
        changed()
    }

    public func clear() {
        guard selection != nil else { return }
        selection = nil
        changed()
    }

    func changed() {
        canvas.needsDisplay = true
        canvas.delegate?.canvasSelectionDidChange(canvas)
    }

    func viewRect(_ r: CGRect) -> CGRect {
        let a = canvas.zoom.imageToView(r.origin), b = canvas.zoom.imageToView(CGPoint(x: r.maxX, y: r.maxY))
        return CGRect(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y)
    }

    func mouseDown(at viewPoint: CGPoint, modifiers: NSEvent.ModifierFlags) {
        let p = canvas.zoom.viewToImage(viewPoint)
        activeHandle = selection.flatMap { SelectionGeometry.handle(at: viewPoint, in: viewRect($0)) }
        dragOrigin = p
        startRect = selection ?? CGRect(origin: p, size: .zero)
        if activeHandle == nil { selection = nil }
    }

    func mouseDragged(to viewPoint: CGPoint, modifiers: NSEvent.ModifierFlags) {
        let p = canvas.zoom.viewToImage(viewPoint)
        let rect = updatedRect(p, proportional: modifiers.contains(.shift))
        selection = SelectionGeometry.clamp(rect, to: imageBounds)
        changed()
    }

    func updatedRect(_ p: CGPoint, proportional: Bool) -> CGRect {
        let ratio = aspect ?? (proportional ? 1 : nil)
        switch activeHandle {
        case .inside?: return SelectionGeometry.move(startRect, dx: p.x - dragOrigin.x, dy: p.y - dragOrigin.y, within: imageBounds)
        case let handle?: return SelectionGeometry.resize(startRect, handle: handle, to: p, aspect: ratio)
        case nil: return SelectionGeometry.rect(from: dragOrigin, to: p, aspect: ratio)
        }
    }

    func mouseUp() {
        activeHandle = nil
        guard let s = selection else { return }
        set(s.width < 2 || s.height < 2 ? nil : s)
    }

    func draw() {
        guard let s = selection else { return }
        let r = viewRect(s)
        NSColor(white: 0, alpha: 0.45).setFill()
        let shade = NSBezierPath(rect: canvas.zoom.imageRect)
        shade.append(NSBezierPath(rect: r).reversed)
        shade.fill()
        drawBorder(r)
    }

    func drawBorder(_ r: CGRect) {
        NSColor.white.setStroke()
        let border = NSBezierPath(rect: r.insetBy(dx: 0.5, dy: 0.5))
        border.setLineDash([4, 4], count: 2, phase: 0)
        border.stroke()
        if showsThirds { drawThirds(r) }
        NSColor.white.setFill()
        for handle in SelectionHandle.allCases where handle != .inside {
            let p = handle.point(in: r)
            NSBezierPath(rect: CGRect(x: p.x - 3, y: p.y - 3, width: 6, height: 6)).fill()
        }
    }

    func drawThirds(_ r: CGRect) {
        NSColor(white: 1, alpha: 0.35).setStroke()
        let path = NSBezierPath()
        for i in 1...2 {
            let f = CGFloat(i) / 3
            path.move(to: CGPoint(x: r.minX + r.width * f, y: r.minY))
            path.line(to: CGPoint(x: r.minX + r.width * f, y: r.maxY))
            path.move(to: CGPoint(x: r.minX, y: r.minY + r.height * f))
            path.line(to: CGPoint(x: r.maxX, y: r.minY + r.height * f))
        }
        path.stroke()
    }
}
