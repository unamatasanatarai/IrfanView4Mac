import AppKit
import CoreImage

public enum ResampleFilter: String, CaseIterable, Codable {
    case nearest, bilinear, bicubic, mitchell, lanczos

    public var displayName: String {
        switch self {
        case .nearest: return "Nearest Neighbor"
        case .bilinear: return "Bilinear"
        case .bicubic: return "Bicubic"
        case .mitchell: return "Mitchell"
        case .lanczos: return "Lanczos"
        }
    }

    /// B and C parameters of the cubic family (Mitchell–Netravali).
    var cubicParameters: (b: Double, c: Double) {
        self == .mitchell ? (1.0 / 3, 1.0 / 3) : (0, 0.75)
    }
}

/// Where the original image sits on a resized canvas.
public enum Anchor: Int, CaseIterable, Codable {
    case topLeft, top, topRight, left, center, right, bottomLeft, bottom, bottomRight

    /// 0, 0.5 or 1 along each axis.
    public var fraction: (x: CGFloat, y: CGFloat) {
        (CGFloat(rawValue % 3) / 2, CGFloat(rawValue / 3) / 2)
    }
}

/// Pixel operations on CGImage. All rectangles use top-left-origin pixel coordinates.
public enum ImageOps {
    static let ciContext = CIContext(options: [.cacheIntermediates: false])

    public static func hasAlpha(_ image: CGImage) -> Bool {
        ![.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo)
    }

    static func workingColorSpace(_ image: CGImage) -> CGColorSpace {
        let space = image.colorSpace
        return space?.model == .rgb ? space! : CGColorSpace(name: CGColorSpace.sRGB)!
    }

    /// An RGBA 8-bit context; drawing is flipped so callers can use top-left coordinates via `draw(_:in:)` helpers.
    public static func makeContext(width: Int, height: Int, colorSpace: CGColorSpace? = nil) -> CGContext? {
        CGContext(data: nil, width: max(1, width), height: max(1, height), bitsPerComponent: 8, bytesPerRow: 0,
                  space: colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    static func render(width: Int, height: Int, like image: CGImage, _ draw: (CGContext) -> Void) -> CGImage? {
        guard let ctx = makeContext(width: width, height: height, colorSpace: workingColorSpace(image)) else { return nil }
        ctx.interpolationQuality = .high
        draw(ctx)
        return ctx.makeImage()
    }

    public static func flatten(_ image: CGImage, background: CGColor) -> CGImage? {
        render(width: image.width, height: image.height, like: image) { ctx in
            ctx.setFillColor(background)
            ctx.fill(CGRect(x: 0, y: 0, width: image.width, height: image.height))
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
    }

    // MARK: Rotate and flip

    public static func rotate90(_ image: CGImage, clockwise: Bool) -> CGImage? {
        render(width: image.height, height: image.width, like: image) { ctx in
            ctx.translateBy(x: CGFloat(image.height) / 2, y: CGFloat(image.width) / 2)
            ctx.rotate(by: clockwise ? -.pi / 2 : .pi / 2)
            ctx.draw(image, in: CGRect(x: -CGFloat(image.width) / 2, y: -CGFloat(image.height) / 2,
                                       width: CGFloat(image.width), height: CGFloat(image.height)))
        }
    }

    public static func rotate180(_ image: CGImage) -> CGImage? {
        transformed(image) { ctx, w, h in
            ctx.translateBy(x: w, y: h)
            ctx.rotate(by: .pi)
        }
    }

    public static func flip(_ image: CGImage, horizontal: Bool) -> CGImage? {
        transformed(image) { ctx, w, h in
            ctx.translateBy(x: horizontal ? w : 0, y: horizontal ? 0 : h)
            ctx.scaleBy(x: horizontal ? -1 : 1, y: horizontal ? 1 : -1)
        }
    }

    static func transformed(_ image: CGImage, _ transform: (CGContext, CGFloat, CGFloat) -> Void) -> CGImage? {
        render(width: image.width, height: image.height, like: image) { ctx in
            let w = CGFloat(image.width), h = CGFloat(image.height)
            transform(ctx, w, h)
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
    }

    /// Size of the bounding box of a w×h rectangle rotated by `degrees`.
    public static func rotatedBounds(width: CGFloat, height: CGFloat, degrees: CGFloat) -> CGSize {
        let r = degrees * .pi / 180
        let c = abs(cos(r)), s = abs(sin(r))
        return CGSize(width: (width * c + height * s).rounded(), height: (width * s + height * c).rounded())
    }

    /// Arbitrary rotation (positive = clockwise). The canvas grows to fit; empty corners get `background` (nil = transparent).
    public static func rotate(_ image: CGImage, degrees: CGFloat, background: CGColor?) -> CGImage? {
        let size = rotatedBounds(width: CGFloat(image.width), height: CGFloat(image.height), degrees: degrees)
        return render(width: Int(size.width), height: Int(size.height), like: image) { ctx in
            fill(ctx, background, size)
            ctx.translateBy(x: size.width / 2, y: size.height / 2)
            ctx.rotate(by: -degrees * .pi / 180)
            ctx.draw(image, in: CGRect(x: -CGFloat(image.width) / 2, y: -CGFloat(image.height) / 2,
                                       width: CGFloat(image.width), height: CGFloat(image.height)))
        }
    }

    static func fill(_ ctx: CGContext, _ color: CGColor?, _ size: CGSize) {
        guard let color = color else { return }
        ctx.setFillColor(color)
        ctx.fill(CGRect(origin: .zero, size: size))
    }

    /// Largest axis-aligned rectangle of the original aspect that fits inside a w×h image rotated by `degrees`.
    public static func straightenCropSize(width: CGFloat, height: CGFloat, degrees: CGFloat) -> CGSize {
        let r = abs(degrees) * .pi / 180
        let c = cos(r), s = sin(r)
        let scale = min(width / (width * c + height * s), height / (width * s + height * c))
        return CGSize(width: (width * scale).rounded(.down), height: (height * scale).rounded(.down))
    }

    /// Rotates by a small angle and crops away the empty corners, keeping the original aspect ratio.
    public static func straighten(_ image: CGImage, degrees: CGFloat) -> CGImage? {
        guard let rotated = rotate(image, degrees: degrees, background: nil) else { return nil }
        let crop = straightenCropSize(width: CGFloat(image.width), height: CGFloat(image.height), degrees: degrees)
        let rect = CGRect(x: ((CGFloat(rotated.width) - crop.width) / 2).rounded(.down),
                          y: ((CGFloat(rotated.height) - crop.height) / 2).rounded(.down),
                          width: crop.width, height: crop.height)
        return self.crop(rotated, to: rect)
    }

    // MARK: Crop, canvas, resize

    public static func crop(_ image: CGImage, to rect: CGRect) -> CGImage? {
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let r = rect.integral.intersection(bounds)
        guard !r.isNull, r.width >= 1, r.height >= 1 else { return nil }
        return image.cropping(to: r)
    }

    /// Places the image on a new canvas. `fill` nil keeps the padding transparent.
    public static func canvas(_ image: CGImage, width: Int, height: Int, anchor: Anchor, fill: CGColor?) -> CGImage? {
        let origin = canvasOrigin(imageSize: CGSize(width: image.width, height: image.height),
                                  canvas: CGSize(width: width, height: height), anchor: anchor)
        return render(width: width, height: height, like: image) { ctx in
            self.fill(ctx, fill, CGSize(width: width, height: height))
            // Convert the top-left origin into CG's bottom-left space.
            let y = CGFloat(height) - origin.y - CGFloat(image.height)
            ctx.draw(image, in: CGRect(x: origin.x, y: y, width: CGFloat(image.width), height: CGFloat(image.height)))
        }
    }

    /// Top-left position of the image on the canvas.
    public static func canvasOrigin(imageSize: CGSize, canvas: CGSize, anchor: Anchor) -> CGPoint {
        let f = anchor.fraction
        return CGPoint(x: ((canvas.width - imageSize.width) * f.x).rounded(.down),
                       y: ((canvas.height - imageSize.height) * f.y).rounded(.down))
    }

    public static func resize(_ image: CGImage, width: Int, height: Int, filter: ResampleFilter) -> CGImage? {
        guard width > 0, height > 0 else { return nil }
        guard let quality = ImageOps.drawQualities[filter] else { return ciScaled(image, width: width, height: height, filter: filter) }
        return drawScaled(image, width: width, height: height, quality: quality)
    }

    static let drawQualities: [ResampleFilter: CGInterpolationQuality] = [.nearest: .none, .bilinear: .low]

    static func drawScaled(_ image: CGImage, width: Int, height: Int, quality: CGInterpolationQuality) -> CGImage? {
        render(width: width, height: height, like: image) { ctx in
            ctx.interpolationQuality = quality
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
    }

    static func ciScaled(_ image: CGImage, width: Int, height: Int, filter: ResampleFilter) -> CGImage? {
        let input = CIImage(cgImage: image).clampedToExtent()
        let sy = CGFloat(height) / CGFloat(image.height)
        let aspect = (CGFloat(width) / CGFloat(image.width)) / sy
        let ci = makeScaleFilter(filter, scale: sy, aspect: aspect)
        ci.setValue(input, forKey: kCIInputImageKey)
        guard let output = ci.outputImage else { return nil }
        let rect = CGRect(x: 0, y: 0, width: width, height: height)
        return ciContext.createCGImage(output.cropped(to: rect), from: rect, format: .RGBA8, colorSpace: workingColorSpace(image))
    }

    static func makeScaleFilter(_ filter: ResampleFilter, scale: CGFloat, aspect: CGFloat) -> CIFilter {
        let lanczos = filter == .lanczos
        let ci = CIFilter(name: lanczos ? "CILanczosScaleTransform" : "CIBicubicScaleTransform")!
        ci.setValue(scale, forKey: kCIInputScaleKey)
        ci.setValue(aspect, forKey: kCIInputAspectRatioKey)
        if !lanczos {
            ci.setValue(filter.cubicParameters.b, forKey: "inputB")
            ci.setValue(filter.cubicParameters.c, forKey: "inputC")
        }
        return ci
    }

    // MARK: Pixel access (tests, hashing, histogram)

    /// Straight (non-premultiplied when opaque) RGBA8 bytes in sRGB, row-major from the top-left.
    public static func rgba(_ image: CGImage, width: Int? = nil, height: Int? = nil) -> [UInt8] {
        let w = width ?? image.width, h = height ?? image.height
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        bytes.withUnsafeMutableBytes { buffer in
            let ctx = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            ctx?.interpolationQuality = .medium
            ctx?.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        return bytes
    }

    /// Creates an image from RGBA8 bytes (premultiplied, top-left first). Used by tests and filters.
    public static func image(fromRGBA bytes: [UInt8], width: Int, height: Int) -> CGImage? {
        let data = Data(bytes) as CFData
        guard let provider = CGDataProvider(data: data) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}
