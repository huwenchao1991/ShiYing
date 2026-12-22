import AppKit

let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: r/255, green: g/255, blue: b/255, alpha: a)
}

func draw(_ ctx: CGContext, _ n: Int) {
    ctx.scaleBy(x: CGFloat(n) / 1024, y: CGFloat(n) / 1024)
    let box = NSBezierPath(roundedRect: NSRect(x: 76, y: 76, width: 872, height: 872),
                           xRadius: 202, yRadius: 202)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 20, color: rgb(0, 18, 66, 0.32).cgColor)
    rgb(17, 68, 165).setFill()
    box.fill()
    ctx.restoreGState()
    NSGradient(colors: [rgb(50, 201, 240), rgb(20, 124, 248), rgb(43, 54, 201)])!.draw(in: box, angle: -58)
    ctx.saveGState()
    box.addClip()
    let sea = NSBezierPath()
    sea.move(to: NSPoint(x: 50, y: 520))
    sea.curve(to: NSPoint(x: 1000, y: 520), controlPoint1: NSPoint(x: 470,y: 160), controlPoint2: NSPoint(x: 578, y: 808))
    sea.line(to: NSPoint(x: 1000, y: 0))
    sea.line(to: NSPoint(x: 50, y: 0))
    sea.close()
    NSGradient(starting: rgb(53, 68, 213, 0.06), ending: rgb(3, 36, 168, 0.52))!.draw(in: sea, angle: 90)
    ctx.restoreGState()
    rgb(255, 255, 255, 0.18).setStroke()
    box.lineWidth = 5
    box.stroke()
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0,height: -9), blur: 12, color: rgb(0, 30, 120, 0.25).cgColor)
    ctx.translateBy(x: 512, y: 512)
    for _ in 0..<4 {
        let corner = NSBezierPath()
        corner.move(to: NSPoint(x: -114, y: 264))
        corner.line(to: NSPoint(x: -179, y: 264))
        corner.curve(to: NSPoint(x: -264, y: 179), controlPoint1: NSPoint(x: -235, y: 264),
                     controlPoint2: NSPoint(x: -264, y: 235))
        corner.line(to: NSPoint(x: -264, y: 114))
        corner.lineWidth = n <= 32 ? 80 : 66
        corner.lineCapStyle = .round
        NSColor.white.setStroke()
        corner.stroke()
        ctx.rotate(by: .pi / 2)
    }
    let orb = NSBezierPath(ovalIn: NSRect(x: -145, y: -145, width: 290, height: 290))
    NSGradient(starting: rgb(255, 243, 171), ending: rgb(255, 173, 64))!.draw(in: orb, angle: -72)
    ctx.restoreGState()
}
for size in [16, 32, 128, 256, 512] {
    for scale in 1...2 {
        let n = size * scale
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        draw(NSGraphicsContext.current!.cgContext, n)
        NSGraphicsContext.restoreGraphicsState()
        let file = "icon_\(size)x\(size)" + (scale == 2 ? "@2x" : "") + ".png"
        try rep.representation(using: .png, properties: [:])!.write(to: root.appendingPathComponent(file))
    }
}
