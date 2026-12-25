// Draws CenterFrame's app icon and writes it as an .iconset (every size macOS asks for).
// Run through scripts/make-icon.sh, which turns the iconset into Resources/AppIcon.icns with
// `iconutil` (part of the Command Line Tools). The .icns is checked in, so a build never needs this.
//
// The picture: a rounded macOS icon tile in blue; on it a monitor whose screen holds a light,
// MacBook-shaped frame in the middle (with the camera notch) and a shelf of windows on each side.
// Everything is drawn as vectors on a 1024 grid (Apple's macOS icon grid: an 824 pt tile) and
// scaled, so every size is sharp.
import AppKit

let arguments = CommandLine.arguments
guard arguments.count == 2 else {
    FileHandle.standardError.write("usage: make-icon.swift <out.iconset>\n".data(using: .utf8)!)
    exit(2)
}
let out = URL(fileURLWithPath: arguments[1], isDirectory: true)
try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: r, green: g, blue: b, alpha: a)
}

func rounded(_ rect: CGRect, _ radius: CGFloat) -> CGPath {
    CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
}

func fillGradient(_ ctx: CGContext, _ path: CGPath, top: CGColor, bottom: CGColor, in rect: CGRect) {
    ctx.saveGState()
    ctx.addPath(path)
    ctx.clip()
    let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [top, bottom] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(gradient, start: CGPoint(x: rect.midX, y: rect.maxY), end: CGPoint(x: rect.midX, y: rect.minY), options: [])
    ctx.restoreGState()
}

/// The icon on a 1024 × 1024 canvas (bottom-left origin).
func drawIcon(_ ctx: CGContext) {
    // The tile, with a soft shadow below it.
    let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
    let tilePath = rounded(tile, 185)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: color(0, 0, 0, 0.3))
    ctx.addPath(tilePath)
    ctx.setFillColor(color(0.2, 0.4, 0.9))
    ctx.fillPath()
    ctx.restoreGState()
    fillGradient(ctx, tilePath, top: color(0.33, 0.62, 1.0), bottom: color(0.12, 0.30, 0.78), in: tile)
    // A faint top light, as on Apple's tiles.
    fillGradient(ctx, tilePath, top: color(1, 1, 1, 0.18), bottom: color(1, 1, 1, 0), in: CGRect(x: tile.minX, y: tile.midY, width: tile.width, height: tile.height / 2))

    // The monitor: stand, bezel, screen.
    let neck = CGMutablePath()
    neck.move(to: CGPoint(x: 462, y: 318))
    neck.addLine(to: CGPoint(x: 562, y: 318))
    neck.addLine(to: CGPoint(x: 580, y: 236))
    neck.addLine(to: CGPoint(x: 444, y: 236))
    neck.closeSubpath()
    fillGradient(ctx, neck, top: color(0.80, 0.83, 0.88), bottom: color(0.68, 0.71, 0.77), in: CGRect(x: 444, y: 236, width: 136, height: 82))
    fillGradient(ctx, rounded(CGRect(x: 382, y: 214, width: 260, height: 30), 15), top: color(0.90, 0.92, 0.95), bottom: color(0.72, 0.75, 0.80),
                 in: CGRect(x: 382, y: 214, width: 260, height: 30))

    let bezel = CGRect(x: 192, y: 306, width: 640, height: 420)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -8), blur: 20, color: color(0, 0, 0, 0.35))
    ctx.addPath(rounded(bezel, 34))
    ctx.setFillColor(color(0.09, 0.10, 0.13))
    ctx.fillPath()
    ctx.restoreGState()
    let screen = bezel.insetBy(dx: 18, dy: 18)
    fillGradient(ctx, rounded(screen, 18), top: color(0.20, 0.25, 0.38), bottom: color(0.10, 0.12, 0.20), in: screen)

    // The shelves: windows beside the frame.
    let shelfWindow = color(1, 1, 1, 0.34)
    for rect in [CGRect(x: 230, y: 548, width: 84, height: 96), CGRect(x: 230, y: 434, width: 84, height: 96),
                 CGRect(x: 710, y: 520, width: 84, height: 124)] {
        ctx.addPath(rounded(rect, 12))
        ctx.setFillColor(shelfWindow)
        ctx.fillPath()
        ctx.addPath(rounded(CGRect(x: rect.minX, y: rect.maxY - 18, width: rect.width, height: 18), 9))
        ctx.setFillColor(color(1, 1, 1, 0.22))
        ctx.fillPath()
    }

    // The frame: the MacBook's screen, lit, with its camera notch.
    let frame = CGRect(x: 332, y: 398, width: 360, height: 236)
    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: 28, color: color(0.55, 0.78, 1, 0.75))
    ctx.addPath(rounded(frame, 20))
    ctx.setFillColor(color(0.93, 0.96, 1))
    ctx.fillPath()
    ctx.restoreGState()
    fillGradient(ctx, rounded(frame, 20), top: color(1, 1, 1), bottom: color(0.84, 0.90, 0.99), in: frame)
    ctx.addPath(rounded(CGRect(x: frame.midX - 34, y: frame.maxY - 16, width: 68, height: 26), 9))
    ctx.setFillColor(color(0.09, 0.10, 0.13))
    ctx.fillPath()
    // A window in the frame.
    let inner = frame.insetBy(dx: 30, dy: 34).offsetBy(dx: 0, dy: -8)
    ctx.addPath(rounded(inner, 10))
    ctx.setFillColor(color(0.20, 0.45, 0.95, 0.20))
    ctx.fillPath()
    ctx.addPath(rounded(CGRect(x: inner.minX, y: inner.maxY - 22, width: inner.width, height: 22), 10))
    ctx.setFillColor(color(0.20, 0.45, 0.95, 0.35))
    ctx.fillPath()
}

func write(pixels: Int, name: String) throws {
    guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                                     samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                     bytesPerRow: 0, bitsPerPixel: 0),
          let context = NSGraphicsContext(bitmapImageRep: rep) else { throw CocoaError(.fileWriteUnknown) }
    let ctx = context.cgContext
    ctx.interpolationQuality = .high
    ctx.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
    drawIcon(ctx)
    guard let png = rep.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
    try png.write(to: out.appendingPathComponent(name))
}

for points in [16, 32, 128, 256, 512] {
    try write(pixels: points, name: "icon_\(points)x\(points).png")
    try write(pixels: points * 2, name: "icon_\(points)x\(points)@2x.png")
}
print("wrote \(out.path)")
