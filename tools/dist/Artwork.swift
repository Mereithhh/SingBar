import AppKit
let destination = URL(fileURLWithPath:CommandLine.arguments[1])
let ink = NSColor(srgbRed:0.027,green:0.17,blue:0.19,alpha:1)
let green = NSColor(srgbRed:0.02,green:0.49,blue:0.41,alpha:1)
let bounds = NSRect(x:0,y:0,width:600,height:354)
func title(_ text:String,_ size:CGFloat,_ weight:NSFont.Weight,_ y:CGFloat,_ color:NSColor) {
    let line = NSAttributedString(string:text,attributes:[.font:NSFont.systemFont(ofSize:size,weight:weight),.foregroundColor:color])
    line.draw(at:NSPoint(x:(600-line.size().width)/2,y:y))
}
for scale in [1,2] {
    let surface = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:600*scale,pixelsHigh:354*scale,
        bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
    surface.size = bounds.size
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep:surface)!
    NSGradient(starting:NSColor(srgbRed:0.91,green:0.98,blue:0.955,alpha:1),ending:NSColor.white)!.draw(in:bounds,angle:90)
    title("将 SingBar 拖到「应用程序」",22,.semibold,291,ink)
    title("Drag SingBar to Applications",14,.medium,264,green)
    let arrow = NSBezierPath()
    arrow.move(to:NSPoint(x:264,y:177)); arrow.line(to:NSPoint(x:336,y:177))
    arrow.move(to:NSPoint(x:322,y:191)); arrow.line(to:NSPoint(x:336,y:177)); arrow.line(to:NSPoint(x:322,y:163))
    arrow.lineCapStyle = .round; arrow.lineJoinStyle = .round; arrow.lineWidth = 4
    green.setStroke(); arrow.stroke()
    for i in 0..<6 {
        let curve = NSBezierPath()
        let y = CGFloat(i)*5
        curve.move(to:NSPoint(x:0,y:7+y))
        curve.curve(to:NSPoint(x:600,y:36+y),controlPoint1:NSPoint(x:215,y:4+y),controlPoint2:NSPoint(x:352,y:40+y))
        green.withAlphaComponent(0.12).setStroke(); curve.stroke()
    }
    title("已有旧版？双击左侧图标，在原位置更新。",14,.medium,66,ink)
    title("Already installed? Double-click SingBar to update in place.",12,.regular,44,green)
    NSGraphicsContext.restoreGraphicsState()
    let name = scale == 1 ? "install.png" : "install@2x.png"
    try surface.representation(using:.png,properties:[:])!.write(to:destination.appendingPathComponent(name))
}
