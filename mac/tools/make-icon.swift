// Draws the app icon: swiftc tools/make-icon.swift -o make-icon && ./make-icon <out.iconset>
import AppKit

/// Draws the icon on a 1024-point canvas; `s` scales it so every size is rendered natively, not downsampled.
func draw(size px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let t = NSAffineTransform(); t.scale(by: CGFloat(px) / 1024); t.concat()

    // macOS icon grid: an 824 pt squircle centred in the 1024 pt canvas.
    let tile = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185)
    NSGradient(starting: NSColor(srgbRed: 0.20, green: 0.22, blue: 0.34, alpha: 1),
               ending: NSColor(srgbRed: 0.05, green: 0.05, blue: 0.09, alpha: 1))!.draw(in: tile, angle: -90)
    NSColor.white.withAlphaComponent(0.14).setStroke(); tile.lineWidth = 4; tile.stroke()

    // Five lines of text; the middle one sits in the highlighted reading band.
    let amber = NSColor(srgbRed: 1, green: 0.84, blue: 0.04, alpha: 1)
    let widths: [CGFloat] = [0.78, 0.60, 1.0, 0.72, 0.48], x: CGFloat = 250, full: CGFloat = 524
    let height: CGFloat = 44, pitch: CGFloat = 96, top: CGFloat = 512 + 2 * pitch
    let band = NSBezierPath(roundedRect: NSRect(x: 190, y: 512 - 46, width: 644, height: 92), xRadius: 26, yRadius: 26)
    amber.withAlphaComponent(0.2).setFill(); band.fill()
    amber.withAlphaComponent(0.55).setStroke(); band.lineWidth = 4; band.stroke()
    for (i, w) in widths.enumerated() {
        let y = top - CGFloat(i) * pitch - height / 2
        let color = i == 2 ? amber : NSColor.white.withAlphaComponent(i < 2 ? 0.30 : 0.78)   // already read / current / coming up
        color.setFill()
        NSBezierPath(roundedRect: NSRect(x: x, y: y, width: full * w, height: height), xRadius: height / 2, yRadius: height / 2).fill()
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

guard CommandLine.arguments.count == 2 else { print("usage: make-icon <out.iconset>"); exit(1) }
let dir = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = "icon_\(base)x\(base)" + (scale == 2 ? "@2x" : "") + ".png"
        try draw(size: base * scale).write(to: dir.appendingPathComponent(name))
    }
}
