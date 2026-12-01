import CoreGraphics

/// Zoom and pan state of the canvas. Pure value type: all view math lives here so it can be tested.
/// Coordinates are top-left based for both the view and the image.
public struct ZoomModel: Equatable {
    public static let presets = [10, 25, 50, 75, 100, 150, 200, 300, 400, 600, 800]
    public static let minScale: CGFloat = 0.01
    public static let maxScale: CGFloat = 32

    public enum FitMode: String, CaseIterable {
        case none, fitWindow, fitLarge, fitWidth, fitHeight, actual
    }

    public var imageSize: CGSize
    public var viewSize: CGSize
    public private(set) var scale: CGFloat = 1
    /// Image coordinate shown at the centre of the view.
    public private(set) var center: CGPoint
    public private(set) var mode: FitMode

    public init(imageSize: CGSize, viewSize: CGSize, mode: FitMode = .fitLarge) {
        self.imageSize = imageSize
        self.viewSize = viewSize
        self.mode = mode
        self.center = CGPoint(x: imageSize.width / 2, y: imageSize.height / 2)
        apply(mode)
    }

    public var percent: Int { Int((scale * 100).rounded()) }

    var viewCenter: CGPoint { CGPoint(x: viewSize.width / 2, y: viewSize.height / 2) }

    func ratio(_ view: CGFloat, _ image: CGFloat) -> CGFloat {
        image > 0 ? view / image : 1
    }

    public func scale(for mode: FitMode) -> CGFloat {
        let w = ratio(viewSize.width, imageSize.width)
        let h = ratio(viewSize.height, imageSize.height)
        let table: [FitMode: CGFloat] = [.fitWindow: min(w, h), .fitLarge: min(1, min(w, h)), .fitWidth: w, .fitHeight: h, .actual: 1]
        return table[mode] ?? scale
    }

    public mutating func apply(_ newMode: FitMode) {
        mode = newMode
        scale = ZoomModel.clamp(scale(for: newMode))
        center = CGPoint(x: imageSize.width / 2, y: imageSize.height / 2)
        clampCenter()
    }

    /// Re-fits after the view or image changed size; manual zoom keeps its scale.
    public mutating func update(imageSize: CGSize? = nil, viewSize: CGSize? = nil) {
        self.imageSize = imageSize ?? self.imageSize
        self.viewSize = viewSize ?? self.viewSize
        if mode == .none { clampCenter() } else { apply(mode) }
    }

    static func clamp(_ s: CGFloat) -> CGFloat {
        min(maxScale, max(minScale, s))
    }

    /// Sets an explicit scale keeping the image point under `anchor` (view coordinates) fixed.
    public mutating func setScale(_ newScale: CGFloat, anchor: CGPoint? = nil) {
        let p = anchor ?? viewCenter
        let imagePoint = viewToImage(p)
        scale = ZoomModel.clamp(newScale)
        mode = .none
        center = CGPoint(x: imagePoint.x - (p.x - viewCenter.x) / scale,
                         y: imagePoint.y - (p.y - viewCenter.y) / scale)
        clampCenter()
    }

    /// Next larger or smaller preset relative to the current scale.
    public func nextPreset(up: Bool) -> CGFloat {
        let current = scale * 100
        let candidates = ZoomModel.presets.map(CGFloat.init)
        let next = up ? candidates.first { $0 > current + 0.5 } : candidates.last { $0 < current - 0.5 }
        return (next ?? (up ? current * 1.5 : current / 1.5)) / 100
    }

    public mutating func zoom(up: Bool, anchor: CGPoint? = nil) {
        setScale(nextPreset(up: up), anchor: anchor)
    }

    /// Multiplies the scale (trackpad pinch); `magnification` is the incremental delta from the event.
    public mutating func magnify(by magnification: CGFloat, anchor: CGPoint) {
        setScale(scale * (1 + magnification), anchor: anchor)
    }

    /// Moves the image by a view-space delta (drag direction: positive x moves the image right).
    public mutating func pan(dx: CGFloat, dy: CGFloat) {
        center = CGPoint(x: center.x - dx / scale, y: center.y - dy / scale)
        clampCenter()
    }

    mutating func clampCenter() {
        center = CGPoint(x: ZoomModel.clampAxis(center.x, image: imageSize.width, view: viewSize.width, scale: scale),
                         y: ZoomModel.clampAxis(center.y, image: imageSize.height, view: viewSize.height, scale: scale))
    }

    static func clampAxis(_ value: CGFloat, image: CGFloat, view: CGFloat, scale: CGFloat) -> CGFloat {
        let half = view / 2 / scale
        guard image * scale > view else { return image / 2 }
        return min(image - half, max(half, value))
    }

    public var canPan: Bool {
        imageSize.width * scale > viewSize.width + 0.5 || imageSize.height * scale > viewSize.height + 0.5
    }

    /// Where the whole image is drawn, in view coordinates (rounded to whole points to stay crisp).
    public var imageRect: CGRect {
        let origin = imageToView(.zero)
        return CGRect(x: origin.x.rounded(), y: origin.y.rounded(),
                      width: imageSize.width * scale, height: imageSize.height * scale)
    }

    public func viewToImage(_ p: CGPoint) -> CGPoint {
        CGPoint(x: center.x + (p.x - viewCenter.x) / scale, y: center.y + (p.y - viewCenter.y) / scale)
    }

    public func imageToView(_ p: CGPoint) -> CGPoint {
        CGPoint(x: viewCenter.x + (p.x - center.x) * scale, y: viewCenter.y + (p.y - center.y) * scale)
    }
}
