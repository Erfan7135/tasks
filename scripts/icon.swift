// Draws the app icon: swift scripts/icon.swift <output.iconset>
import AppKit
let folder = CommandLine.arguments[1]
try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let px = CGFloat(points * scale)
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(px), pixelsHigh: Int(px), bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        let box = NSRect(x: px * 0.1, y: px * 0.1, width: px * 0.8, height: px * 0.8)
        let shape = NSBezierPath(roundedRect: box, xRadius: px * 0.18, yRadius: px * 0.18)
        NSGradient(starting: NSColor(red: 0.13, green: 0.62, blue: 0.58, alpha: 1), ending: NSColor(red: 0.04, green: 0.36, blue: 0.42, alpha: 1))!.draw(in: shape, angle: -90)
        NSColor.white.setStroke()
        for (i, y) in [0.64, 0.5, 0.36].enumerated() {
            let line = NSBezierPath(); line.lineWidth = px * 0.05; line.lineCapStyle = .round; line.lineJoinStyle = .round
            if i < 2 {
                line.move(to: NSPoint(x: px * 0.25, y: px * y)); line.line(to: NSPoint(x: px * 0.29, y: px * (y - 0.035))); line.line(to: NSPoint(x: px * 0.36, y: px * (y + 0.045)))
            } else { line.appendOval(in: NSRect(x: px * 0.27, y: px * (y - 0.035), width: px * 0.07, height: px * 0.07)) }
            line.move(to: NSPoint(x: px * 0.46, y: px * y)); line.line(to: NSPoint(x: px * (i == 1 ? 0.66 : 0.74), y: px * y)); line.stroke()
        }
        NSGraphicsContext.restoreGraphicsState()
        try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(folder)/icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"))
    }
}
