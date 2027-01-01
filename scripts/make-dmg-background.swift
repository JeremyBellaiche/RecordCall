// Draws the background of the disk image window and writes it as a TIFF holding the
// picture at 1x and 2x.
// Usage: swift scripts/make-dmg-background.swift [output.tiff]   (default: Resources/dmg-background.tiff)
//
// The picture is the app's concrete room, lit: the two icons stand on the floor, each in a
// pool of light, with an arrow on the wall between them. Finder writes the icon names in
// black or white depending on the system appearance, so the floor under the icons is kept
// at a middle gray that both can be read on.
// The positions below must match the ones in scripts/make-dmg-layout.sh.
import AppKit
import CoreGraphics

let output = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "Resources/dmg-background.tiff"
let roomPath = "Sources/RecordCallCore/Resources/room.jpg"
/// Height of the floor line in room.jpg, as a fraction; printed by scripts/render-room.py.
let roomFloorLine: CGFloat = 0.4815

// In points, origin at the top left as in Finder. The picture is taller than the window:
// Finder pins it to the top left, and the title bar height varies between macOS versions.
let size = CGSize(width: 660, height: 480)
let appIcon = CGPoint(x: 170, y: 170)
let applicationsIcon = CGPoint(x: 490, y: 170)
let floorY: CGFloat = 226

guard let room = NSImage(contentsOfFile: roomPath)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
    FileHandle.standardError.write("Cannot read \(roomPath)\n".data(using: .utf8)!)
    exit(1)
}

func gray(_ white: CGFloat, _ alpha: CGFloat) -> CGColor {
    CGColor(colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!, components: [white, white, white, alpha])!
}

func render(scale: CGFloat) -> NSBitmapImageRep {
    let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
    let ctx = CGContext(
        data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8,
        bytesPerRow: 0, space: sRGB, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    // Top-left origin, in points.
    ctx.translateBy(x: 0, y: size.height * scale)
    ctx.scaleBy(x: scale, y: -scale)
    ctx.interpolationQuality = .high
    let all = CGRect(origin: .zero, size: size)

    // The room, framed so that its floor line falls under the icons.
    let roomScale: CGFloat = 0.32
    let drawn = CGSize(width: CGFloat(room.width) * roomScale, height: CGFloat(room.height) * roomScale)
    let frame = CGRect(x: (size.width - drawn.width) / 2, y: floorY - roomFloorLine * drawn.height,
                       width: drawn.width, height: drawn.height)
    ctx.saveGState()
    ctx.translateBy(x: 0, y: frame.maxY + frame.minY)
    ctx.scaleBy(x: 1, y: -1)
    ctx.draw(room, in: frame)
    ctx.restoreGState()

    // Lights on: the whole room is lifted, as if the ceiling light were turned up.
    ctx.saveGState()
    ctx.setBlendMode(.colorDodge)
    ctx.setFillColor(gray(0.3, 1))
    ctx.fill(all)
    ctx.restoreGState()

    // A pool of light on the floor under each icon, where Finder writes its name.
    for icon in [appIcon, applicationsIcon] {
        ctx.saveGState()
        ctx.clip(to: CGRect(x: 0, y: floorY, width: size.width, height: size.height - floorY))
        ctx.translateBy(x: icon.x, y: floorY + 26)
        ctx.scaleBy(x: 1, y: 0.42)
        ctx.setBlendMode(.screen)
        let pool = CGGradient(colorsSpace: sRGB, colors: [gray(1, 0.26), gray(1, 0.12), gray(1, 0)] as CFArray, locations: [0, 0.5, 1])!
        ctx.drawRadialGradient(pool, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: 150, options: [])
        ctx.restoreGState()
    }

    // The arrow, painted on the wall between the two icons.
    let from = CGPoint(x: appIcon.x + 104, y: appIcon.y)
    let to = CGPoint(x: applicationsIcon.x - 104, y: applicationsIcon.y)
    ctx.saveGState()
    ctx.setStrokeColor(gray(1, 0.82))
    ctx.setLineWidth(3)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.setShadow(offset: CGSize(width: 0, height: 1 * scale), blur: 3 * scale, color: gray(0, 0.25))
    ctx.move(to: from)
    ctx.addLine(to: to)
    ctx.move(to: CGPoint(x: to.x - 13, y: to.y - 13))
    ctx.addLine(to: to)
    ctx.addLine(to: CGPoint(x: to.x - 13, y: to.y + 13))
    ctx.strokePath()
    ctx.restoreGState()
    let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
    rep.size = size
    return rep
}

let image = NSImage(size: size)
image.addRepresentation(render(scale: 1))
image.addRepresentation(render(scale: 2))
guard let tiff = image.tiffRepresentation(using: .lzw, factor: 0) else { exit(1) }
try tiff.write(to: URL(fileURLWithPath: output))
print("Background: \(output)")
