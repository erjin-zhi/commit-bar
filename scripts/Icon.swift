import AppKit

// Draw the same three commit nodes as the menu bar glyph at each icon resolution.
let folder = URL(filePath: CommandLine.arguments[1])
for base in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = base * scale
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                                  bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                  isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0,
                                  bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        let context = NSGraphicsContext(bitmapImageRep: rep)!
        NSGraphicsContext.current = context
        context.cgContext.scaleBy(x: CGFloat(pixels) / 100, y: CGFloat(pixels) / 100)
        let tile = NSBezierPath(roundedRect: NSRect(x: 9.5, y: 9.5, width: 81, height: 81),
                                xRadius: 18.8, yRadius: 18.8)
        let top = NSColor(srgbRed: 0.24, green: 0.77, blue: 1.0, alpha: 1)
        let bottom = NSColor(srgbRed: 0.04, green: 0.24, blue: 0.83, alpha: 1)
        NSGradient(starting: bottom, ending: top)!.draw(in: tile, angle: 72)
        let fork = NSBezierPath()
        fork.move(to: .init(x: 36, y: 37))
        fork.line(to: .init(x: 36, y: 63))
        fork.move(to: .init(x: 36, y: 38))
        fork.curve(to: .init(x: 65, y: 55), controlPoint1: .init(x: 41, y: 52),
                   controlPoint2: .init(x: 65, y: 41))
        for (x, y) in [(36.0, 30.0), (36, 70), (65, 62)] {
            fork.appendOval(in: .init(x: x - 7, y: y - 7, width: 14, height: 14))
        }
        fork.lineWidth = 5.5
        NSColor.white.setStroke()
        fork.stroke()
        context.flushGraphics()
        NSGraphicsContext.restoreGraphicsState()
        let name = "icon_\(base)x\(base)\(scale == 2 ? "@2x" : "").png"
        try rep.representation(using: .png, properties: [:])!.write(to: folder.appending(path: name))
    }
}
