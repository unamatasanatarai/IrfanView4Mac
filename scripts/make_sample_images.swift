// Generates colourful sample images (with EXIF) for screenshots and manual testing.
// Usage: swift scripts/make_sample_images.swift <output-folder>
import AppKit
import ImageIO

let out = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "build/samples")
try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

func makeImage(width: Int, height: Int, hue: CGFloat, seed: Int) -> CGImage {
    let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let top = NSColor(hue: hue, saturation: 0.55, brightness: 0.95, alpha: 1).cgColor
    let bottom = NSColor(hue: fmod(hue + 0.12, 1), saturation: 0.8, brightness: 0.35, alpha: 1).cgColor
    let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [top, bottom] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: height), end: .zero, options: [])
    // Sun
    ctx.setFillColor(NSColor(hue: fmod(hue + 0.5, 1), saturation: 0.35, brightness: 1, alpha: 0.9).cgColor)
    let r = CGFloat(min(width, height)) * 0.12
    ctx.fillEllipse(in: CGRect(x: CGFloat(width) * 0.68, y: CGFloat(height) * 0.62, width: r * 2, height: r * 2))
    // Hills
    for layer in 0..<3 {
        let b = 0.25 + CGFloat(layer) * 0.12
        ctx.setFillColor(NSColor(hue: fmod(hue + 0.3, 1), saturation: 0.5, brightness: b, alpha: 1).cgColor)
        let path = CGMutablePath()
        path.move(to: .zero)
        let base = CGFloat(height) * (0.42 - CGFloat(layer) * 0.1)
        for x in stride(from: 0, through: width, by: max(1, width / 40)) {
            let y = base + sin(CGFloat(x + seed * 37 + layer * 90) / CGFloat(width) * 9) * CGFloat(height) * 0.06
            path.addLine(to: CGPoint(x: CGFloat(x), y: y))
        }
        path.addLine(to: CGPoint(x: width, y: 0))
        path.closeSubpath()
        ctx.addPath(path)
        ctx.fillPath()
    }
    return ctx.makeImage()!
}

func write(_ image: CGImage, name: String, type: String, date: String) {
    let dest = CGImageDestinationCreateWithURL(out.appendingPathComponent(name) as CFURL, type as CFString, 1, nil)!
    let props: [CFString: Any] = [
        kCGImageDestinationLossyCompressionQuality: 0.9,
        kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: date, kCGImagePropertyExifFNumber: 5.6,
                                         kCGImagePropertyExifExposureTime: 0.004, kCGImagePropertyExifISOSpeedRatings: [200],
                                         kCGImagePropertyExifFocalLength: 35, kCGImagePropertyExifLensModel: "Sample 35mm f/1.8"],
        kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFMake: "Sample", kCGImagePropertyTIFFModel: "Camera One",
                                         kCGImagePropertyTIFFArtist: "IrfanView for Mac", kCGImagePropertyTIFFSoftware: "make_sample_images"],
        kCGImagePropertyIPTCDictionary: [kCGImagePropertyIPTCKeywords: ["sample", "landscape"], kCGImagePropertyIPTCCaptionAbstract: "Generated landscape"],
        kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 52.23, kCGImagePropertyGPSLatitudeRef: "N",
                                        kCGImagePropertyGPSLongitude: 21.01, kCGImagePropertyGPSLongitudeRef: "E"]
    ]
    CGImageDestinationAddImage(dest, image, props as CFDictionary)
    CGImageDestinationFinalize(dest)
}

let specs: [(String, Int, Int, CGFloat, String)] = [
    ("landscape_01.jpg", 1920, 1280, 0.58, "public.jpeg"), ("landscape_02.jpg", 1600, 1067, 0.08, "public.jpeg"),
    ("landscape_03.jpg", 1280, 1920, 0.75, "public.jpeg"), ("landscape_04.png", 1200, 800, 0.33, "public.png"),
    ("landscape_05.jpg", 2400, 1600, 0.95, "public.jpeg"), ("landscape_06.tif", 1024, 1024, 0.5, "public.tiff"),
    ("landscape_07.jpg", 1920, 1080, 0.15, "public.jpeg"), ("landscape_08.heic", 1600, 1200, 0.65, "public.heic"),
    ("landscape_10.jpg", 1280, 853, 0.25, "public.jpeg"), ("landscape_11.jpg", 1920, 1280, 0.85, "public.jpeg")
]
for (i, spec) in specs.enumerated() {
    write(makeImage(width: spec.1, height: spec.2, hue: spec.3, seed: i), name: spec.0, type: spec.4, date: "2025:0\(1 + i % 9):1\(i) 1\(i % 10):2\(i % 6):00")
}
// A duplicate pair for duplicate detection.
try? FileManager.default.copyItem(at: out.appendingPathComponent("landscape_01.jpg"), to: out.appendingPathComponent("landscape_01 copy.jpg"))
print("Wrote \(specs.count + 1) images to \(out.path)")
