import AppKit

// Nostalgic DMG background: a late-90s "Setup" dialog on a teal desktop.
// Geometry matches build_dmg.sh: 660x400 pt window, icons centered at (180,200) and (480,200).
// Run from the repo root: swift scripts/generate_dmg_background.swift

let ptWidth: CGFloat = 660
let ptHeight: CGFloat = 400

func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> NSColor {
    NSColor(
        srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
        green: CGFloat((hex >> 8) & 0xFF) / 255,
        blue: CGFloat(hex & 0xFF) / 255,
        alpha: a)
}

let teal = rgb(0x008080)
let tealDark = rgb(0x006A6A)
let face = rgb(0xC0C0C0)
let light = rgb(0xDFDFDF)
let shadow = rgb(0x808080)
let black = rgb(0x000000)
let white = rgb(0xFFFFFF)
let navy = rgb(0x000080)
let titleBlue = rgb(0x1084D0)

func font(_ name: String, _ size: CGFloat) -> NSFont {
    NSFont(name: name, size: size) ?? NSFont.systemFont(ofSize: size)
}

let uiFont = font("Tahoma", 11)
let uiBold = font("Tahoma-Bold", 11)

func fill(_ r: CGRect, _ c: NSColor) {
    c.setFill()
    r.fill()
}

/// Win98 two-pixel bevel. Raised for windows/buttons, sunken for wells and fields.
func bevel(_ r: CGRect, raised: Bool, outerOnly: Bool = false) {
    let (o1, o2, i1, i2) = raised ? (light, black, white, shadow) : (shadow, white, black, light)
    func edge(_ r: CGRect, _ tl: NSColor, _ br: NSColor) {
        fill(CGRect(x: r.minX, y: r.minY, width: r.width, height: 1), tl)
        fill(CGRect(x: r.minX, y: r.minY, width: 1, height: r.height), tl)
        fill(CGRect(x: r.minX, y: r.maxY - 1, width: r.width, height: 1), br)
        fill(CGRect(x: r.maxX - 1, y: r.minY, width: 1, height: r.height), br)
    }
    edge(r, o1, o2)
    if !outerOnly { edge(r.insetBy(dx: 1, dy: 1), i1, i2) }
}

/// Etched group box with a caption breaking the top line.
func groupBox(_ r: CGRect, _ title: String) {
    func frame(_ r: CGRect, _ c: NSColor) {
        fill(CGRect(x: r.minX, y: r.minY, width: r.width, height: 1), c)
        fill(CGRect(x: r.minX, y: r.maxY - 1, width: r.width, height: 1), c)
        fill(CGRect(x: r.minX, y: r.minY, width: 1, height: r.height), c)
        fill(CGRect(x: r.maxX - 1, y: r.minY, width: 1, height: r.height), c)
    }
    frame(r.offsetBy(dx: 1, dy: 1), white)
    frame(r, shadow)
    let attrs: [NSAttributedString.Key: Any] = [.font: uiFont, .foregroundColor: black]
    let size = (title as NSString).size(withAttributes: attrs)
    fill(CGRect(x: r.minX + 8, y: r.minY - 8, width: size.width + 6, height: 14), face)
    (title as NSString).draw(at: CGPoint(x: r.minX + 11, y: r.minY - 8), withAttributes: attrs)
}

/// Draws a character bitmap; each char maps to a color, "." is transparent.
func pixels(_ rows: [String], at origin: CGPoint, p: CGFloat, palette: [Character: NSColor]) {
    for (y, row) in rows.enumerated() {
        for (x, ch) in row.enumerated() {
            guard let c = palette[ch] else { continue }
            fill(CGRect(x: origin.x + CGFloat(x) * p, y: origin.y + CGFloat(y) * p, width: p, height: p), c)
        }
    }
}

func text(_ s: String, _ p: CGPoint, _ f: NSFont = uiFont, _ c: NSColor = black, underlineFirst: Bool = false) {
    let str = NSMutableAttributedString(string: s, attributes: [.font: f, .foregroundColor: c])
    if underlineFirst {
        str.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: NSRange(location: 0, length: 1))
    }
    str.draw(at: p)
}

func centeredText(_ s: String, centerX: CGFloat, y: CGFloat, _ f: NSFont = uiFont, _ c: NSColor = black) {
    let w = (s as NSString).size(withAttributes: [.font: f]).width
    text(s, CGPoint(x: (centerX - w / 2).rounded(), y: y), f, c)
}

// MARK: - Scene

func drawDesktop() {
    fill(CGRect(x: 0, y: 0, width: ptWidth, height: ptHeight), teal)
    // Subtle ordered dither, like a 256-colour desktop pattern.
    for y in stride(from: 0, to: Int(ptHeight), by: 4) {
        for x in stride(from: (y / 4) % 2 == 0 ? 0 : 2, to: Int(ptWidth), by: 4) {
            fill(CGRect(x: CGFloat(x), y: CGFloat(y), width: 1, height: 1), tealDark)
        }
    }
}

func drawTitleBar(_ r: CGRect) {
    NSGradient(starting: navy, ending: titleBlue)!.draw(in: r, angle: 0)
    // 14x12 "picture" glyph: framed landscape with a sun.
    let icon = [
        "KKKKKKKKKKKKKK",
        "KSSSSSSSSSSSSK",
        "KSSSSSSSSSYYSK",
        "KSSSSSSSSYYYYK",
        "KSSSSSSSSSYYSK",
        "KSSSSGSSSSSSSK",
        "KSSSGGGSSSSSSK",
        "KSSGGGGGSSSGSK",
        "KSGGGGGGGSGGGK",
        "KGGGGGGGGGGGGK",
        "KGGGGGGGGGGGGK",
        "KKKKKKKKKKKKKK",
    ]
    pixels(icon, at: CGPoint(x: r.minX + 3, y: r.minY + 4), p: 1, palette: [
        "K": black, "S": rgb(0x7FD3FF), "Y": rgb(0xFFE14D), "G": rgb(0x2FA84F),
    ])
    text("IrfanView for Mac Setup", CGPoint(x: r.minX + 21, y: r.minY + 3), uiBold, white)

    // Minimise, maximise, close.
    let bw: CGFloat = 16, bh: CGFloat = 14, by = r.minY + 3
    let closeX = r.maxX - 2 - bw
    let maxX = closeX - 2 - bw
    let minX = maxX - bw
    for x in [minX, maxX, closeX] {
        let b = CGRect(x: x, y: by, width: bw, height: bh)
        fill(b, face)
        bevel(b, raised: true)
    }
    fill(CGRect(x: minX + 4, y: by + 9, width: 6, height: 2), black)
    let mx = CGRect(x: maxX + 3, y: by + 2, width: 9, height: 9)
    fill(CGRect(x: mx.minX, y: mx.minY, width: mx.width, height: 2), black)
    fill(CGRect(x: mx.minX, y: mx.maxY - 1, width: mx.width, height: 1), black)
    fill(CGRect(x: mx.minX, y: mx.minY, width: 1, height: mx.height), black)
    fill(CGRect(x: mx.maxX - 1, y: mx.minY, width: 1, height: mx.height), black)
    let cross = ["XX....XX", ".XX..XX.", "..XXXX..", "...XX...", "..XXXX..", ".XX..XX.", "XX....XX"]
    pixels(cross, at: CGPoint(x: closeX + 4, y: by + 3), p: 1, palette: ["X": black])
}

func drawMenu(y: CGFloat) {
    var x: CGFloat = 20
    for item in ["File", "Edit", "View", "Help"] {
        text(item, CGPoint(x: x, y: y), uiFont, black, underlineFirst: true)
        x += (item as NSString).size(withAttributes: [.font: uiFont]).width + 16
    }
}

func drawWell(_ r: CGRect) {
    fill(r, white)
    bevel(r, raised: false)
}

func drawArrow(center: CGPoint) {
    // 13x11 chunky right arrow, generated: shaft rows 3...7, head widening to the tip.
    var rows: [String] = []
    for r in 0..<11 {
        var row = ""
        for c in 0..<13 {
            let inShaft = (3...7).contains(r) && c < 7
            let inHead = c >= 7 && c <= 7 + (5 - abs(r - 5))
            row.append(inShaft || inHead ? "A" : ".")
        }
        rows.append(row)
    }
    let p: CGFloat = 4
    let origin = CGPoint(x: (center.x - 13 * p / 2).rounded(), y: (center.y - 11 * p / 2).rounded())
    pixels(rows, at: origin.applying(.init(translationX: 2, y: 2)), p: p, palette: ["A": shadow])
    pixels(rows, at: origin, p: p, palette: ["A": navy])
    // Highlight along the top of the shaft for a little 3D pop.
    fill(CGRect(x: origin.x, y: origin.y + 3 * p, width: 7 * p, height: 1), titleBlue)

    // Fading "motion" trail leading into the arrow.
    for (i, a) in [0.25, 0.5, 0.75].enumerated() {
        let x = origin.x - 30 + CGFloat(i) * 10
        fill(CGRect(x: x, y: center.y - 2, width: 4, height: 4), navy.withAlphaComponent(a))
    }
}

func drawCursor(at p: CGPoint) {
    let cursor = [
        "K...........",
        "KK..........",
        "KWK.........",
        "KWWK........",
        "KWWWK.......",
        "KWWWWK......",
        "KWWWWWK.....",
        "KWWWWWWK....",
        "KWWWWWWWK...",
        "KWWWWWWWWK..",
        "KWWWWWKKKKK.",
        "KWWKWWK.....",
        "KWK.KWWK....",
        "KK..KWWK....",
        "K....KWWK...",
        ".....KWWK...",
        "......KK....",
    ]
    pixels(cursor, at: p, p: 2, palette: ["K": black, "W": white])
}

func drawStatusBar(_ r: CGRect) {
    let f1 = CGRect(x: r.minX, y: r.minY, width: 110, height: r.height)
    let f3 = CGRect(x: r.maxX - 150, y: r.minY, width: 150, height: r.height)
    let f2 = CGRect(x: f1.maxX + 3, y: r.minY, width: f3.minX - f1.maxX - 6, height: r.height)
    for f in [f1, f2, f3] { bevel(f, raised: false, outerOnly: true) }
    text("2 object(s)", CGPoint(x: f1.minX + 5, y: f1.minY + 3))
    text("Ready to install", CGPoint(x: f3.minX + 5, y: f3.minY + 3))

    // Classic segmented progress bar, about two thirds full.
    let bar = f2.insetBy(dx: 3, dy: 3)
    var x = bar.minX + 1
    while x + 8 <= bar.minX + bar.width * 0.66 {
        fill(CGRect(x: x, y: bar.minY + 1, width: 8, height: bar.height - 2), navy)
        x += 10
    }

    // Resize grip.
    for i in 0..<3 {
        let o = CGFloat(i) * 4
        for (dx, c) in [(0, white), (1, shadow), (2, shadow)] {
            let path = NSBezierPath()
            path.move(to: CGPoint(x: r.maxX - 3 - o - CGFloat(dx) + 0.5 - 10, y: r.maxY - 1.5))
            path.line(to: CGPoint(x: r.maxX - 3.5, y: r.maxY - 1 - 10 + o + CGFloat(dx)))
            path.lineWidth = 1
            c.setStroke()
            path.stroke()
        }
    }
}

func drawScene() {
    drawDesktop()

    let window = CGRect(x: 12, y: 12, width: 636, height: 348)
    // Hard drop shadow, the way 90s desktops faked depth.
    fill(window.offsetBy(dx: 4, dy: 4), black.withAlphaComponent(0.35))
    fill(window, face)
    bevel(window, raised: true)

    drawTitleBar(CGRect(x: 15, y: 15, width: 630, height: 20))
    drawMenu(y: 39)
    fill(CGRect(x: 15, y: 56, width: 630, height: 1), shadow)
    fill(CGRect(x: 15, y: 57, width: 630, height: 1), white)

    centeredText("To install, drag IrfanView onto the Applications folder.", centerX: 330, y: 68)

    // Icon slots. Icons are 100pt, centred at y=200; Finder labels sit just below.
    groupBox(CGRect(x: 92, y: 100, width: 176, height: 204), "Program")
    groupBox(CGRect(x: 392, y: 100, width: 176, height: 204), "Install to")
    drawWell(CGRect(x: 102, y: 114, width: 156, height: 180))
    drawWell(CGRect(x: 402, y: 114, width: 156, height: 180))

    drawArrow(center: CGPoint(x: 336, y: 200))
    drawCursor(at: CGPoint(x: 344, y: 228))
    centeredText("drag & drop", centerX: 330, y: 268, uiFont, shadow)

    drawStatusBar(CGRect(x: 16, y: 334, width: 628, height: 22))
}

// MARK: - Render

func render(scale: CGFloat, to path: String) {
    let pxW = Int(ptWidth * scale), pxH = Int(ptHeight * scale)
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pxW, pixelsHigh: pxH,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: pxW * 4, bitsPerPixel: 32)!
    rep.size = NSSize(width: ptWidth, height: ptHeight)

    guard let base = NSGraphicsContext(bitmapImageRep: rep) else { fatalError("no context") }
    let cg = base.cgContext
    // rep.size already maps points to pixels; just flip to a top-left origin.
    cg.translateBy(x: 0, y: ptHeight)
    cg.scaleBy(x: 1, y: -1)
    cg.interpolationQuality = .none

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: true)
    drawScene()
    NSGraphicsContext.restoreGraphicsState()

    guard let png = rep.representation(using: .png, properties: [:]) else { fatalError("png encode") }
    try! png.write(to: URL(fileURLWithPath: path))
    print("Generated: \(path) (\(pxW)x\(pxH))")
}

render(scale: 1, to: "Resources/dmg_background.png")
render(scale: 2, to: "Resources/dmg_background@2x.png")
