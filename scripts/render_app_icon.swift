// Turns a rasterised Resources/AppIcon.svg (opaque white background, from qlmanage) into the app icon PNG:
// white connected to the edges becomes transparent, the artwork is trimmed and scaled to Apple's icon grid
// (824 px of artwork centred on a 1024 px canvas).
// Usage: swift scripts/render_app_icon.swift <rendered.png> <AppIcon.png>
import AppKit

let args = CommandLine.arguments
guard args.count == 3, let data = try? Data(contentsOf: URL(fileURLWithPath: args[1])),
      let source = NSBitmapImageRep(data: data)?.cgImage else { fatalError("usage: render_app_icon <in.png> <out.png>") }

let w = source.width, h = source.height
var px = [UInt8](repeating: 0, count: w * h * 4)
let space = CGColorSpace(name: CGColorSpace.sRGB)!
let info = CGImageAlphaInfo.premultipliedLast.rawValue
CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space, bitmapInfo: info)!
    .draw(source, in: CGRect(x: 0, y: 0, width: w, height: h))

func isBackground(_ i: Int) -> Bool { px[i] > 235 && px[i + 1] > 235 && px[i + 2] > 235 }

// Flood fill from every edge pixel through near-white pixels.
var stack = (0..<w).flatMap { [($0, 0), ($0, h - 1)] } + (0..<h).flatMap { [(0, $0), (w - 1, $0)] }
var cleared = [Bool](repeating: false, count: w * h)
while let (x, y) = stack.popLast() {
    let p = y * w + x
    guard x >= 0, y >= 0, x < w, y < h, !cleared[p], isBackground(p * 4) else { continue }
    cleared[p] = true
    px.replaceSubrange(p * 4..<p * 4 + 4, with: [0, 0, 0, 0])
    stack += [(x + 1, y), (x - 1, y), (x, y + 1), (x, y - 1)]
}

// Soften the light anti-aliasing fringe next to the cleared background.
for p in 0..<(w * h) where !cleared[p] {
    let x = p % w, y = p / w
    let touches = [(x + 1, y), (x - 1, y), (x, y + 1), (x, y - 1)].contains { $0.0 >= 0 && $0.1 >= 0 && $0.0 < w && $0.1 < h && cleared[$0.1 * w + $0.0] }
    let light = min(px[p * 4], px[p * 4 + 1], px[p * 4 + 2])
    if touches && light > 150 { px[p * 4 + 3] = 128; (0..<3).forEach { px[p * 4 + $0] /= 2 } }
}

// Bounding box of the remaining artwork.
var (minX, minY, maxX, maxY) = (w, h, 0, 0)
for p in 0..<(w * h) where px[p * 4 + 3] > 0 {
    let x = p % w, y = p / w
    (minX, minY, maxX, maxY) = (min(minX, x), min(minY, y), max(maxX, x), max(maxY, y))
}

let cleaned = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space, bitmapInfo: info)!.makeImage()!
// CGImage cropping uses top-left origin rows, matching the pixel buffer.
let art = cleaned.cropping(to: CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1))!
let canvas = 1024, box = 824.0
let scale = min(box / Double(art.width), box / Double(art.height))
let size = CGSize(width: Double(art.width) * scale, height: Double(art.height) * scale)
let out = CGContext(data: nil, width: canvas, height: canvas, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: info)!
out.interpolationQuality = .high
out.draw(art, in: CGRect(x: (Double(canvas) - size.width) / 2, y: (Double(canvas) - size.height) / 2, width: size.width, height: size.height))
let rep = NSBitmapImageRep(cgImage: out.makeImage()!)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: args[2]))
print("Wrote \(args[2]) (artwork \(art.width)x\(art.height) → \(Int(size.width))x\(Int(size.height)))")
