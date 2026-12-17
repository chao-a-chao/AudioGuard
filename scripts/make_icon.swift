import AppKit

func makeIcon(size: CGFloat) -> NSImage {
    let image = NSImage(size: NSSize(width: size, height: size))
    image.lockFocus()
    let s = size / 1024.0
    let ctx = NSGraphicsContext.current!.cgContext
    ctx.scaleBy(x: s, y: s)

    // 圆角背景 + 渐变
    let bgRect = NSRect(x: 32, y: 32, width: 960, height: 960)
    let bgPath = NSBezierPath(roundedRect: bgRect, xRadius: 215, yRadius: 215)
    bgPath.addClip()
    let gradient = NSGradient(colors: [
        NSColor(srgbRed: 0.40, green: 0.63, blue: 1.00, alpha: 1.0),
        NSColor(srgbRed: 0.16, green: 0.31, blue: 0.88, alpha: 1.0)
    ])!
    gradient.draw(in: bgRect, angle: -55)

    // 高光
    let highlight = NSBezierPath(ovalIn: NSRect(x: 120, y: 560, width: 780, height: 620))
    NSColor.white.withAlphaComponent(0.10).setFill()
    highlight.fill()

    // 喇叭
    NSColor.white.setFill()
    let body = NSBezierPath(roundedRect: NSRect(x: 236, y: 422, width: 132, height: 180), xRadius: 26, yRadius: 26)
    body.fill()

    let cone = NSBezierPath()
    cone.move(to: NSPoint(x: 352, y: 432))
    cone.line(to: NSPoint(x: 352, y: 592))
    cone.line(to: NSPoint(x: 530, y: 742))
    cone.line(to: NSPoint(x: 530, y: 282))
    cone.close()
    cone.lineJoinStyle = .round
    cone.lineWidth = 26
    NSColor.white.setStroke()
    NSColor.white.setFill()
    cone.fill()
    cone.stroke()

    // 声波
    for (radius, alpha) in [(120.0, 1.0), (215.0, 0.92)] {
        let wave = NSBezierPath()
        wave.appendArc(withCenter: NSPoint(x: 548, y: 512), radius: CGFloat(radius), startAngle: -48, endAngle: 48, clockwise: false)
        wave.lineWidth = 48
        wave.lineCapStyle = .round
        NSColor.white.withAlphaComponent(alpha).setStroke()
        wave.stroke()
    }

    image.unlockFocus()
    return image
}

func savePNG(_ image: NSImage, to path: String) {
    guard let tiff = image.tiffRepresentation,
          let rep = NSBitmapImageRep(data: tiff),
          let png = rep.representation(using: .png, properties: [:]) else {
        fatalError("无法生成 PNG: \(path)")
    }
    try! png.write(to: URL(fileURLWithPath: path))
}

let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.iconset"
try? FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)

let specs: [(String, CGFloat)] = [
    ("icon_16x16.png", 16), ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32), ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128), ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256), ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512), ("icon_512x512@2x.png", 1024)
]
for (name, px) in specs {
    let img = makeIcon(size: px)
    savePNG(img, to: "\(outDir)/\(name)")
}
print("iconset generated at \(outDir)")
