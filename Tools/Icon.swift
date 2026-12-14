// Render the terminal and two connected nodes at each native macOS icon size.
import AppKit

let directory = URL(fileURLWithPath: CommandLine.arguments[1])
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = size * scale
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                                      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                      isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        let factor = CGFloat(pixels) / 100
        NSGraphicsContext.current!.cgContext.scaleBy(x: factor, y: factor)
        let tile = NSBezierPath(roundedRect: NSRect(x: 8, y: 8, width: 84, height: 84), xRadius: 20, yRadius: 20)
        let top = NSColor(srgbRed: 0.22, green: 0.40, blue: 0.97, alpha: 1)
        let base = NSColor(srgbRed: 0.05, green: 0.08, blue: 0.32, alpha: 1)
        NSGradient(starting: base, ending: top)!.draw(in: tile, angle: 80)
        let line = NSBezierPath()
        line.move(to: NSPoint(x: 30, y: 69))
        line.line(to: NSPoint(x: 45, y: 54))
        line.line(to: NSPoint(x: 30, y: 39))
        line.lineCapStyle = .round
        line.lineJoinStyle = .round
        line.lineWidth = 7
        NSColor.white.setStroke()
        line.stroke()
        let cyan = NSColor(srgbRed: 0.45, green: 0.95, blue: 1, alpha: 1)
        cyan.setFill()
        NSBezierPath(roundedRect: NSRect(x: 51, y: 34, width: 19, height: 4), xRadius: 2, yRadius: 2).fill()
        for x in [51, 70] {
            NSBezierPath(ovalIn: NSRect(x: x - 5, y: 31, width: 10, height: 10)).fill()
        }
        NSGraphicsContext.current = nil
        let filename = "icon_\(size)x\(size)" + (scale == 2 ? "@2x" : "") + ".png"
        try bitmap.representation(using: .png, properties: [:])!.write(to: directory.appendingPathComponent(filename))
    }
}
