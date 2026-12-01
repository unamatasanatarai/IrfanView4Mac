import AppKit
import CoreImage

/// Colour and detail filters built on Core Image. Every function returns a new image with the same size.
public enum Filters {
    static func run(_ image: CGImage, _ name: String, _ parameters: [String: Any] = [:]) -> CGImage? {
        guard let filter = CIFilter(name: name) else { return nil }
        filter.setValue(CIImage(cgImage: image).clampedToExtent(), forKey: kCIInputImageKey)
        parameters.forEach { filter.setValue($0.value, forKey: $0.key) }
        let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        guard let output = filter.outputImage?.cropped(to: rect) else { return nil }
        return ImageOps.ciContext.createCGImage(output, from: rect, format: .RGBA8, colorSpace: ImageOps.workingColorSpace(image))
    }

    public static func grayscale(_ image: CGImage) -> CGImage? {
        run(image, "CIColorControls", [kCIInputSaturationKey: 0])
    }

    /// Inverts each colour channel (255 − value) in sRGB, keeping alpha.
    /// Inverts the stored colour values (not linear light), keeps alpha. Core Image does it in milliseconds;
    /// a per-byte Swift loop took tens of seconds on large photos in debug builds.
    public static func negative(_ image: CGImage) -> CGImage? {
        guard let output = CIFilter(name: "CIColorInvert", parameters: [kCIInputImageKey: CIImage(cgImage: image)])?.outputImage else { return nil }
        let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        return unmanaged.createCGImage(output, from: rect, format: .RGBA8, colorSpace: ImageOps.workingColorSpace(image))
    }

    /// Core Image without colour management: filters work on the encoded values as stored.
    static let unmanaged = CIContext(options: [.workingColorSpace: NSNull(), .cacheIntermediates: false])

    /// Unsharp mask; `amount` 0…2 (IrfanView's Sharpen ≈ 0.5).
    public static func sharpen(_ image: CGImage, amount: Double = 0.5) -> CGImage? {
        run(image, "CIUnsharpMask", [kCIInputRadiusKey: 2.0, kCIInputIntensityKey: amount])
    }

    public static func blur(_ image: CGImage, radius: Double) -> CGImage? {
        run(image, "CIGaussianBlur", [kCIInputRadiusKey: radius])
    }

    /// Brightness −1…1, contrast 0…4 (1 = unchanged), saturation 0…2 (1 = unchanged).
    public static func colorControls(_ image: CGImage, brightness: Double, contrast: Double, saturation: Double) -> CGImage? {
        run(image, "CIColorControls", [kCIInputBrightnessKey: brightness, kCIInputContrastKey: contrast, kCIInputSaturationKey: saturation])
    }

    /// Gamma correction; 1 = unchanged, above 1 brightens (IrfanView convention).
    public static func gamma(_ image: CGImage, _ value: Double) -> CGImage? {
        run(image, "CIGammaAdjust", ["inputPower": 1 / max(0.01, value)])
    }

    /// Draws text onto the image at an anchor, with a soft shadow for legibility.
    public static func watermark(_ image: CGImage, text: String, fontSize: CGFloat, anchor: Anchor, opacity: CGFloat, colorHex: String) -> CGImage? {
        ImageOps.render(width: image.width, height: image.height, like: image) { ctx in
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            drawText(text, in: ctx, size: CGSize(width: image.width, height: image.height), fontSize: fontSize, anchor: anchor,
                     color: (NSColor(hexString: colorHex) ?? .white).withAlphaComponent(opacity))
        }
    }

    static func drawText(_ text: String, in ctx: CGContext, size: CGSize, fontSize: CGFloat, anchor: Anchor, color: NSColor) {
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.6)
        shadow.shadowBlurRadius = fontSize / 8
        let string = NSAttributedString(string: text, attributes: [.font: NSFont.boldSystemFont(ofSize: fontSize), .foregroundColor: color, .shadow: shadow])
        let margin = fontSize / 2
        let box = CGSize(width: size.width - 2 * margin, height: size.height - 2 * margin)
        let origin = ImageOps.canvasOrigin(imageSize: string.size(), canvas: box, anchor: anchor)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        // Canvas origins are top-left; AppKit draws bottom-up here.
        string.draw(at: CGPoint(x: margin + origin.x, y: size.height - margin - origin.y - string.size().height))
        NSGraphicsContext.restoreGraphicsState()
    }

    /// Adds a solid border of `width` pixels on every side.
    public static func border(_ image: CGImage, width: Int, colorHex: String) -> CGImage? {
        ImageOps.canvas(image, width: image.width + 2 * width, height: image.height + 2 * width, anchor: .center,
                        fill: (NSColor(hexString: colorHex) ?? .black).cgColor)
    }
}
