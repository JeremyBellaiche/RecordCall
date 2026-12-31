// Draws the RecordCall app icon and writes an .iconset folder.
// Usage: swift scripts/make-icon.swift <output.iconset>   (then: iconutil -c icns <output.iconset>)
import AppKit
import CoreGraphics

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

func gradient(_ colors: [CGColor]) -> CGGradient {
    CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors as CFArray, locations: nil)!
}

/// Draws the icon on a 1024-point canvas, scaled to `pixels`.
func render(pixels: Int) -> Data {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let ctx = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                        space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
    ctx.setShouldAntialias(true)
    ctx.interpolationQuality = .high

    // macOS icon grid: an 824-point rounded square centred on the canvas.
    let plate = CGRect(x: 100, y: 100, width: 824, height: 824)
    let platePath = CGPath(roundedRect: plate, cornerWidth: 186, cornerHeight: 186, transform: nil)

    // Soft drop shadow under the plate.
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: color(0x000000, 0.28))
    ctx.addPath(platePath)
    ctx.setFillColor(color(0x14161B))
    ctx.fillPath()
    ctx.restoreGState()

    // Plate: deep ink, slightly lighter at the top.
    ctx.saveGState()
    ctx.addPath(platePath)
    ctx.clip()
    ctx.drawLinearGradient(gradient([color(0x2B2F3A), color(0x111318)]),
                           start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
    // Faint highlight along the top edge.
    ctx.drawRadialGradient(gradient([color(0xFFFFFF, 0.10), color(0xFFFFFF, 0)]),
                           startCenter: CGPoint(x: 512, y: 960), startRadius: 0,
                           endCenter: CGPoint(x: 512, y: 960), endRadius: 560, options: [])
    ctx.restoreGState()

    // Record disc.
    let centre = CGPoint(x: 512, y: 512)
    let radius: CGFloat = 268
    let disc = CGRect(x: centre.x - radius, y: centre.y - radius, width: radius * 2, height: radius * 2)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 40, color: color(0xFF3B30, 0.45))
    ctx.setFillColor(color(0xF03A2E))
    ctx.fillEllipse(in: disc)
    ctx.restoreGState()
    ctx.saveGState()
    ctx.addEllipse(in: disc)
    ctx.clip()
    ctx.drawLinearGradient(gradient([color(0xFF6A55), color(0xE0261C)]),
                           start: CGPoint(x: 512, y: centre.y + radius), end: CGPoint(x: 512, y: centre.y - radius), options: [])
    ctx.restoreGState()

    // Thin ring around the disc, like a record button.
    ctx.setStrokeColor(color(0xFFFFFF, 0.16))
    ctx.setLineWidth(10)
    ctx.strokeEllipse(in: disc.insetBy(dx: -34, dy: -34))

    // Voice waveform: five rounded bars.
    let heights: [CGFloat] = [96, 208, 300, 168, 76]
    let barWidth: CGFloat = 46
    let gap: CGFloat = 32
    let total = CGFloat(heights.count) * barWidth + CGFloat(heights.count - 1) * gap
    var x = centre.x - total / 2
    ctx.setFillColor(color(0xFFFFFF))
    for height in heights {
        let bar = CGRect(x: x, y: centre.y - height / 2, width: barWidth, height: height)
        ctx.addPath(CGPath(roundedRect: bar, cornerWidth: barWidth / 2, cornerHeight: barWidth / 2, transform: nil))
        ctx.fillPath()
        x += barWidth + gap
    }

    let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
    return rep.representation(using: .png, properties: [:])!
}

guard CommandLine.arguments.count > 1 else {
    FileHandle.standardError.write(Data("usage: make-icon.swift <output.iconset>\n".utf8))
    exit(1)
}
let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
for points in [16, 32, 128, 256, 512] {
    try render(pixels: points).write(to: output.appendingPathComponent("icon_\(points)x\(points).png"))
    try render(pixels: points * 2).write(to: output.appendingPathComponent("icon_\(points)x\(points)@2x.png"))
}
print("Wrote \(output.path)")
