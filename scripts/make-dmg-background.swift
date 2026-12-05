// Draws the DMG window background: a trail of sparkles (the wand's trail) arcing from the
// ReWord icon to the Applications link, ending in an arrowhead.
//
//   swift scripts/make-dmg-background.swift <output.tiff>
//
// Writes one TIFF with 1x and 2x representations (Finder picks the one for the display).
// The geometry must match scripts/make-release.sh: a 540×380 pt window, 128 pt icons centred
// at (140, 200) and (400, 200), measured from the window's top-left corner.
import AppKit

let width: CGFloat = 540, height: CGFloat = 380

guard CommandLine.arguments.count == 2 else {
    FileHandle.standardError.write(Data("usage: make-dmg-background.swift <output.tiff>\n".utf8))
    exit(2)
}

func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(red: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255,
            blue: CGFloat(hex & 0xff) / 255, alpha: alpha)
}

let gold: UInt32 = 0xFFC94A, lilac: UInt32 = 0x6C74D8

/// Four-pointed star, as in the app icon.
func sparkle(_ c: CGContext, at p: CGPoint, radius r: CGFloat, color: CGColor) {
    c.setFillColor(color)
    c.move(to: CGPoint(x: p.x, y: p.y - r))
    c.addQuadCurve(to: CGPoint(x: p.x + r, y: p.y), control: p)
    c.addQuadCurve(to: CGPoint(x: p.x, y: p.y + r), control: p)
    c.addQuadCurve(to: CGPoint(x: p.x - r, y: p.y), control: p)
    c.addQuadCurve(to: CGPoint(x: p.x, y: p.y - r), control: p)
    c.fillPath()
}

func drawBackground(_ c: CGContext) {
    // Soft glow behind the icons on a near-white field (Finder labels are black in light mode).
    let glow = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                          colors: [rgb(0xEEF0FB), rgb(0xFAFAFD)] as CFArray, locations: [0, 1])!
    let centre = CGPoint(x: width / 2, y: 170)
    c.drawRadialGradient(glow, startCenter: centre, startRadius: 0, endCenter: centre, endRadius: 340,
                         options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])

    // Arc above the gap between the icons (app's right edge 204, folder's left edge 336).
    let p0 = CGPoint(x: 214, y: 168), p1 = CGPoint(x: 270, y: 112), p2 = CGPoint(x: 326, y: 168)
    func point(_ t: CGFloat) -> CGPoint {
        CGPoint(x: (1 - t) * (1 - t) * p0.x + 2 * (1 - t) * t * p1.x + t * t * p2.x,
                y: (1 - t) * (1 - t) * p0.y + 2 * (1 - t) * t * p1.y + t * t * p2.y)
    }

    // Faint dotted guide.
    c.saveGState()
    c.setStrokeColor(rgb(lilac, 0.35))
    c.setLineWidth(2)
    c.setLineCap(.round)
    c.setLineDash(phase: 0, lengths: [1, 6])
    c.move(to: p0)
    c.addQuadCurve(to: p2, control: p1)
    c.strokePath()
    c.restoreGState()

    // Sparkles growing along the trail, alternating gold and lilac.
    let count = 9
    for i in 0..<count {
        let t = CGFloat(i) / CGFloat(count - 1) * 0.8
        let color = i % 2 == 0 ? rgb(gold, 0.55 + CGFloat(i) * 0.05) : rgb(lilac, 0.45 + CGFloat(i) * 0.05)
        sparkle(c, at: point(t), radius: 2.5 + CGFloat(i) * 0.9, color: color)
    }

    // Arrowhead at the end of the arc, along its direction.
    let tip = point(1), before = point(0.9)
    let angle = atan2(tip.y - before.y, tip.x - before.x)
    c.setStrokeColor(rgb(lilac))
    c.setLineWidth(3.5)
    c.setLineCap(.round)
    c.setLineJoin(.round)
    for side in [CGFloat.pi * 0.78, -CGFloat.pi * 0.78] {
        c.move(to: tip)
        c.addLine(to: CGPoint(x: tip.x + 15 * cos(angle + side), y: tip.y + 15 * sin(angle + side)))
    }
    c.strokePath()
}

func representation(scale: CGFloat) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(width * scale), pixelsHigh: Int(height * scale),
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: width, height: height) // points: 72 dpi at 1x, 144 dpi at 2x
    let context = NSGraphicsContext(bitmapImageRep: rep)!
    let c = context.cgContext // already maps points to pixels (rep.size)
    // Top-left origin, like Finder's icon positions.
    c.translateBy(x: 0, y: height)
    c.scaleBy(x: 1, y: -1)
    drawBackground(c)
    context.flushGraphics()
    return rep
}

let image = NSImage(size: NSSize(width: width, height: height))
image.addRepresentation(representation(scale: 1))
image.addRepresentation(representation(scale: 2))
guard let tiff = image.tiffRepresentation(using: .lzw, factor: 0) else {
    FileHandle.standardError.write(Data("could not encode the TIFF\n".utf8))
    exit(1)
}
try tiff.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
