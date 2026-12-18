import AppKit

let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let edge = size * scale
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: edge, pixelsHigh: edge,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        let unit = CGFloat(edge) / 1024
        NSGraphicsContext.current?.cgContext.scaleBy(x: unit, y: unit)
        let shape = NSBezierPath(roundedRect: NSRect(x: 92, y: 92, width: 840, height: 840), xRadius: 196, yRadius: 196)
        shape.addClip()
        let blue = NSColor(srgbRed: 0.08, green: 0.48, blue: 0.98, alpha: 1)
        let sky = NSColor(srgbRed: 0.52, green: 0.81, blue: 1, alpha: 1)
        NSGradient(starting: sky, ending: blue)!.draw(in: shape, angle: -75)
        NSColor(srgbRed: 0.97, green: 0.99, blue: 1, alpha: 1).setFill()
        NSBezierPath(ovalIn: NSRect(x: 327,y: 360,width: 370,height: 370)).fill()
        for index in 0...1 {
            let hill = NSBezierPath()
            hill.move(to: NSPoint(x: 50, y: 0))
            hill.line(to: NSPoint(x: 50, y: index == 0 ? 635 : 352))
            hill.curve(to: NSPoint(x: 970, y: index == 0 ? 310 : 580),
                       controlPoint1: NSPoint(x: 485, y: index == 0 ? 660 : 215),
                       controlPoint2: NSPoint(x: 590, y: index == 0 ? 235 : 641))
            hill.line(to: NSPoint(x: 970, y: 0))
            hill.close()
            (index == 0 ? blue : NSColor(srgbRed: 0.05,green: 0.31,blue: 0.86,alpha: 1)).setFill()
            hill.fill()
        }
        let line = NSBezierPath()
        line.appendArc(withCenter: NSPoint(x: 512,y: 512), radius: 302, startAngle: 67, endAngle: 23, clockwise: false)
        line.lineWidth = 46
        line.lineCapStyle = .round
        NSColor.white.setStroke()
        line.stroke()
        NSGraphicsContext.restoreGraphicsState()
        let suffix = scale == 2 ? "@2x" : ""
        let file = directory.appendingPathComponent("icon_\(size)x\(size)\(suffix).png")
        try bitmap.representation(using: .png, properties: [:])!.write(to: file)
    }
}
