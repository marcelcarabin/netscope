// Draws the app icon into an .iconset folder: swiftc icon.swift && ./icon out.iconset
import AppKit

func render(_ px: Int) -> Data? {
    guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                                     samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                     colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
          let gc = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
    NSGraphicsContext.current = gc
    let ctx = gc.cgContext
    let s = CGFloat(px)
    let inset = s * 0.09
    let rect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let shape = CGPath(roundedRect: rect, cornerWidth: rect.width * 0.225, cornerHeight: rect.width * 0.225, transform: nil)
    let space = CGColorSpaceCreateDeviceRGB()
    func color(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
        CGColor(red: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255,
                blue: CGFloat(hex & 255) / 255, alpha: a)
    }

    ctx.addPath(shape)
    ctx.clip()
    let bg = CGGradient(colorsSpace: space, colors: [color(0x14233D), color(0x05080F)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(bg, start: CGPoint(x: 0, y: s), end: CGPoint(x: s, y: 0), options: [])

    let c = CGPoint(x: s / 2, y: s / 2)
    let glow = CGGradient(colorsSpace: space, colors: [color(0x3DF5C4, 0.30), color(0x3DF5C4, 0)] as CFArray, locations: [0, 1])!
    ctx.drawRadialGradient(glow, startCenter: c, startRadius: 0, endCenter: c, endRadius: s * 0.42, options: [])

    // Rings
    for (i, f) in [0.14, 0.24, 0.34].enumerated() {
        ctx.setStrokeColor(color(0x3DF5C4, 0.75 - CGFloat(i) * 0.2))
        ctx.setLineWidth(s * 0.018)
        ctx.strokeEllipse(in: CGRect(x: c.x - s * f, y: c.y - s * f, width: s * f * 2, height: s * f * 2))
    }
    // Sweep wedge
    ctx.move(to: c)
    ctx.addArc(center: c, radius: s * 0.34, startAngle: .pi * 0.18, endAngle: .pi * 0.48, clockwise: false)
    ctx.closePath()
    ctx.setFillColor(color(0x4CC9F0, 0.30))
    ctx.fillPath()

    func dot(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ hex: UInt32) {
        ctx.setFillColor(color(hex))
        ctx.fillEllipse(in: CGRect(x: c.x + s * x - s * r, y: c.y + s * y - s * r, width: s * r * 2, height: s * r * 2))
    }
    dot(0, 0, 0.045, 0xFFFFFF)
    dot(0.17, 0.17, 0.03, 0x4CC9F0)
    dot(-0.22, 0.08, 0.026, 0xFFB84D)
    dot(-0.08, -0.26, 0.026, 0xB28DFF)
    NSGraphicsContext.current = nil
    return rep.representation(using: .png, properties: [:])
}

let out = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.iconset")
try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
for (name, px) in [("icon_16x16", 16), ("icon_16x16@2x", 32), ("icon_32x32", 32), ("icon_32x32@2x", 64),
                   ("icon_128x128", 128), ("icon_128x128@2x", 256), ("icon_256x256", 256),
                   ("icon_256x256@2x", 512), ("icon_512x512", 512), ("icon_512x512@2x", 1024)] {
    if let data = render(px) { try? data.write(to: out.appendingPathComponent(name + ".png")) }
}
