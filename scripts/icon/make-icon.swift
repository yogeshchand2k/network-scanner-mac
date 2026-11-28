// Renders the app icon at every required size and packs it into AppIcon.icns.
// Usage: swift scripts/icon/make-icon.swift <output-dir>
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "build")
let iconset = out.appendingPathComponent("AppIcon.iconset")
try? FileManager.default.removeItem(at: iconset)
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)

func color(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: a)
}

func draw(_ ctx: CGContext, _ s: CGFloat) {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    // macOS icon grid: 824/1024 body with ~22.5% continuous corner radius.
    let inset = s * 100 / 1024, body = CGRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
    let radius = body.width * 0.225
    let shape = CGPath(roundedRect: body, cornerWidth: radius, cornerHeight: radius, transform: nil)

    // Drop shadow
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.012), blur: s * 0.03, color: color(0x000000, 0.35))
    ctx.addPath(shape); ctx.setFillColor(color(0x0B1530)); ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(shape); ctx.clip()

    // Background gradient: deep navy → indigo
    let bg = CGGradient(colorsSpace: space, colors: [color(0x0A1A3F), color(0x1B2F7A), color(0x2A49C9)] as CFArray, locations: [0, 0.55, 1])!
    ctx.drawLinearGradient(bg, start: CGPoint(x: body.minX, y: body.minY), end: CGPoint(x: body.maxX, y: body.maxY), options: [])

    let c = CGPoint(x: body.midX, y: body.midY - body.height * 0.02)
    let maxR = body.width * 0.40

    // Soft glow at center
    let glow = CGGradient(colorsSpace: space, colors: [color(0x38E1FF, 0.45), color(0x38E1FF, 0)] as CFArray, locations: [0, 1])!
    ctx.drawRadialGradient(glow, startCenter: c, startRadius: 0, endCenter: c, endRadius: maxR * 1.1, options: [])

    // Radar sweep wedge
    ctx.saveGState()
    let start: CGFloat = .pi * 0.18, sweep: CGFloat = .pi * 0.42
    let wedge = CGMutablePath()
    wedge.move(to: c)
    wedge.addArc(center: c, radius: maxR, startAngle: start, endAngle: start + sweep, clockwise: false)
    wedge.closeSubpath()
    ctx.addPath(wedge); ctx.clip()
    let sweepGrad = CGGradient(colorsSpace: space, colors: [color(0x5CF2FF, 0.55), color(0x5CF2FF, 0.0)] as CFArray, locations: [0, 1])!
    let edge = CGPoint(x: c.x + cos(start + sweep) * maxR, y: c.y + sin(start + sweep) * maxR)
    let tail = CGPoint(x: c.x + cos(start) * maxR, y: c.y + sin(start) * maxR)
    ctx.drawLinearGradient(sweepGrad, start: edge, end: tail, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    ctx.restoreGState()

    // Concentric rings
    for (i, f) in [0.33, 0.66, 1.0].enumerated() {
        ctx.addEllipse(in: CGRect(x: c.x - maxR * f, y: c.y - maxR * f, width: maxR * 2 * f, height: maxR * 2 * f))
        ctx.setStrokeColor(color(0x8FE9FF, 0.22 + 0.12 * CGFloat(2 - i)))
        ctx.setLineWidth(s * 0.009)
        ctx.strokePath()
    }

    // Leading edge line of the sweep
    ctx.move(to: c); ctx.addLine(to: edge)
    ctx.setStrokeColor(color(0xB8F7FF, 0.95)); ctx.setLineWidth(s * 0.011); ctx.setLineCap(.round); ctx.strokePath()

    // Device nodes connected to the hub
    let nodes: [(CGFloat, CGFloat, CGFloat)] = [  // angle, radius fraction, size
        (0.50, 0.70, 1.0), (1.05, 0.92, 0.8), (2.35, 0.62, 0.9), (3.55, 0.88, 1.0), (4.55, 0.55, 0.75), (5.55, 0.86, 0.85),
    ]
    for (a, f, _) in nodes {
        let p = CGPoint(x: c.x + cos(a) * maxR * f, y: c.y + sin(a) * maxR * f)
        ctx.move(to: c); ctx.addLine(to: p)
    }
    ctx.setStrokeColor(color(0x8FE9FF, 0.28)); ctx.setLineWidth(s * 0.006); ctx.strokePath()

    for (a, f, z) in nodes {
        let p = CGPoint(x: c.x + cos(a) * maxR * f, y: c.y + sin(a) * maxR * f)
        let r = s * 0.028 * z
        ctx.saveGState()
        ctx.setShadow(offset: .zero, blur: s * 0.03, color: color(0x5CF2FF, 0.9))
        ctx.addEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r))
        ctx.setFillColor(color(0xE6FCFF)); ctx.fillPath()
        ctx.restoreGState()
    }

    // Central hub
    let hub = s * 0.062
    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: s * 0.05, color: color(0x5CF2FF, 1))
    ctx.addEllipse(in: CGRect(x: c.x - hub, y: c.y - hub, width: 2 * hub, height: 2 * hub))
    ctx.setFillColor(color(0xFFFFFF)); ctx.fillPath()
    ctx.restoreGState()
    let inner = hub * 0.5
    ctx.addEllipse(in: CGRect(x: c.x - inner, y: c.y - inner, width: 2 * inner, height: 2 * inner))
    ctx.setFillColor(color(0x2A49C9)); ctx.fillPath()

    // Top gloss
    let gloss = CGGradient(colorsSpace: space, colors: [color(0xFFFFFF, 0.16), color(0xFFFFFF, 0)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(gloss, start: CGPoint(x: body.midX, y: body.maxY), end: CGPoint(x: body.midX, y: body.midY), options: [])
    ctx.restoreGState()

    // Hairline border
    ctx.addPath(shape); ctx.setStrokeColor(color(0xFFFFFF, 0.12)); ctx.setLineWidth(s * 0.004); ctx.strokePath()
}

func png(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!.cgContext
    ctx.interpolationQuality = .high
    draw(ctx, CGFloat(px))
    return rep.representation(using: .png, properties: [:])!
}

for base in [16, 32, 128, 256, 512] {
    try png(base).write(to: iconset.appendingPathComponent("icon_\(base)x\(base).png"))
    try png(base * 2).write(to: iconset.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
try png(1024).write(to: out.appendingPathComponent("AppIcon-1024.png"))

let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", iconset.path, "-o", out.appendingPathComponent("AppIcon.icns").path]
try p.run(); p.waitUntilExit()
try? FileManager.default.removeItem(at: iconset)
print("Wrote \(out.appendingPathComponent("AppIcon.icns").path)")
