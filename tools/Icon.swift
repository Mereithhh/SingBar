import AppKit
let dir = URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("SingBar.iconset")
try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = size * scale
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        let ctx = NSGraphicsContext(bitmapImageRep: rep)!
        NSGraphicsContext.current = ctx
        ctx.cgContext.scaleBy(x: CGFloat(pixels)/1024, y: CGFloat(pixels)/1024)
        let path = NSBezierPath(roundedRect: NSRect(x: 85, y: 85, width: 854, height: 854), xRadius: 200, yRadius: 200)
        let deep = NSColor(srgbRed: 0.03, green: 0.12, blue: 0.16, alpha: 1)
        let sea = NSColor(srgbRed: 0.04, green: 0.42, blue: 0.42, alpha: 1)
        let mint = NSColor(srgbRed: 0.48, green: 1, blue: 0.84, alpha: 1)
        NSGradient(starting: deep, ending: sea)!.draw(in: path, angle: 60)
        let route = NSBezierPath()
        route.move(to: NSPoint(x: 727, y: 726))
        route.line(to: NSPoint(x: 406, y: 726))
        route.curve(to: NSPoint(x: 406, y: 512), controlPoint1: NSPoint(x: 264, y: 726), controlPoint2: NSPoint(x: 264, y: 512))
        route.line(to: NSPoint(x: 618, y: 512))
        route.curve(to: NSPoint(x: 618, y: 298), controlPoint1: NSPoint(x: 760, y: 512), controlPoint2: NSPoint(x: 760, y: 298))
        route.line(to: NSPoint(x: 297, y: 298))
        route.lineCapStyle = .round
        route.lineWidth = 91
        NSColor.white.setStroke()
        route.stroke()
        for (x,y) in [(727,726),(297,298)] {
            deep.setFill()
            NSBezierPath(ovalIn: NSRect(x:x-95,y:y-95,width:190,height:190)).fill()
            mint.setFill()
            NSBezierPath(ovalIn: NSRect(x:x-66,y:y-66,width:132,height:132)).fill()
        }
        NSGraphicsContext.restoreGraphicsState()
        let suffix = scale == 2 ? "@2x" : ""
        try rep.representation(using: .png, properties: [:])!.write(to: dir.appendingPathComponent("icon_\(size)x\(size)\(suffix).png"))
    }
}
