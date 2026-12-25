import AppKit

/// Generates OfflineCopy.icns (and optional 512px PNG preview).
/// Warm deep emerald-teal icon matching the Offline Mac Tools family with a crisp document + text viewfinder mark.
let outputICNS = CommandLine.arguments[1]
let optionalPNG = CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : nil

let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".iconset")
try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: temp) }

func drawIcon(px: Int) -> NSBitmapImageRep {
    let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0
    )!
    let ctx = NSGraphicsContext(bitmapImageRep: bitmap)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = ctx
    ctx.cgContext.setAllowsAntialiasing(true)
    ctx.cgContext.setShouldAntialias(true)
    ctx.cgContext.scaleBy(x: CGFloat(px) / 100.0, y: CGFloat(px) / 100.0)

    func rr(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> NSBezierPath {
        NSBezierPath(roundedRect: CGRect(x: x, y: y, width: w, height: h), xRadius: r, yRadius: r)
    }

    // Subtle drop shadow + macOS squircle canvas
    let bg = rr(6, 6, 88, 88, 21)
    let start = NSColor(calibratedRed: 0.08, green: 0.37, blue: 0.34, alpha: 1.0) // deep offline teal
    let end = NSColor(calibratedRed: 0.14, green: 0.56, blue: 0.45, alpha: 1.0)   // studio emerald
    NSGradient(starting: start, ending: end)!.draw(in: bg, angle: 65)

    // Subtle top warm highlight sheen
    NSColor.white.withAlphaComponent(0.14).setStroke()
    bg.lineWidth = 1.2
    bg.stroke()

    // Back stacked sheet (clipboard history layer)
    NSColor(calibratedRed: 0.98, green: 0.96, blue: 0.92, alpha: 0.50).setFill()
    rr(24, 34, 42, 46, 7).fill()

    // Front warm-cream paper card
    NSColor(calibratedRed: 1.0, green: 0.99, blue: 0.97, alpha: 1.0).setFill()
    rr(34, 22, 43, 47, 7).fill()

    // Crisp text lines inside the front card
    let ink = NSColor(calibratedRed: 0.10, green: 0.42, blue: 0.36, alpha: 0.92)
    ink.setFill()
    rr(42, 55, 27, 4.2, 2.1).fill()
    rr(42, 45.5, 27, 4.2, 2.1).fill()
    rr(42, 36, 18, 4.2, 2.1).fill()

    // Subtle viewfinder corner ticks framing the text block
    let accent = NSColor(calibratedRed: 0.78, green: 0.29, blue: 0.16, alpha: 0.95) // studio terracotta dot/corner
    accent.setFill()
    rr(63, 35.5, 6.5, 5.2, 2.2).fill()

    // Crisp white outer corner brackets (top-left & bottom-right) signaling screen text grab
    NSColor.white.withAlphaComponent(0.92).setStroke()
    let bracket = NSBezierPath()
    bracket.lineWidth = 3.2
    bracket.lineCapStyle = .round
    bracket.lineJoinStyle = .round
    // Top-left bracket
    bracket.move(to: NSPoint(x: 18, y: 72))
    bracket.line(to: NSPoint(x: 18, y: 82))
    bracket.line(to: NSPoint(x: 28, y: 82))
    // Bottom-right bracket
    bracket.move(to: NSPoint(x: 72, y: 18))
    bracket.line(to: NSPoint(x: 82, y: 18))
    bracket.line(to: NSPoint(x: 82, y: 28))
    bracket.stroke()

    NSGraphicsContext.restoreGraphicsState()
    return bitmap
}

for side in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let px = side * scale
        let rep = drawIcon(px: px)
        let suffix = scale == 2 ? "@2x" : ""
        let png = rep.representation(using: .png, properties: [:])!
        try png.write(to: temp.appendingPathComponent("icon_\(side)x\(side)\(suffix).png"))
        if side == 512 && scale == 1, let optionalPNG {
            try png.write(to: URL(fileURLWithPath: optionalPNG))
        }
    }
}

let converter = Process()
converter.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
converter.arguments = ["-c", "icns", temp.path, "-o", outputICNS]
try converter.run()
converter.waitUntilExit()
exit(converter.terminationStatus)
