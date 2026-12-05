// Draws ReWord's app icon («Ночь»: a classic magic wand with sparkles on a night sky) into
// ReWord/Assets.xcassets/AppIcon.appiconset. Run from the repo root: `swift scripts/make-app-icon.swift`.
// The art follows the macOS icon grid: an 824-pt rounded square centred on a 1024-pt canvas.
import AppKit

let design: CGFloat = 170              // the sketch's coordinate space (one side of the rounded square)
let out = URL(fileURLWithPath: "ReWord/Assets.xcassets/AppIcon.appiconset")

func color(_ hex: UInt32) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
}

func sparkle(_ cx: CGFloat, _ cy: CGFloat, _ r: CGFloat) -> NSBezierPath {
    let p = NSBezierPath()
    let c = NSPoint(x: cx, y: cy)
    p.move(to: NSPoint(x: cx, y: cy - r))
    p.curve(to: NSPoint(x: cx + r, y: cy), controlPoint1: c, controlPoint2: c)
    p.curve(to: NSPoint(x: cx, y: cy + r), controlPoint1: c, controlPoint2: c)
    p.curve(to: NSPoint(x: cx - r, y: cy), controlPoint1: c, controlPoint2: c)
    p.curve(to: NSPoint(x: cx, y: cy - r), controlPoint1: c, controlPoint2: c)
    p.close()
    return p
}

func stroke(_ from: NSPoint, _ to: NSPoint, width: CGFloat, _ hex: UInt32) {
    let p = NSBezierPath()
    p.move(to: from)
    p.line(to: to)
    p.lineWidth = width
    p.lineCapStyle = .round
    color(hex).setStroke()
    p.stroke()
}

func render(pixels: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = ctx
    let cg = ctx.cgContext
    let canvas = CGFloat(pixels)
    let side = canvas * 824 / 1024
    let inset = (canvas - side) / 2
    // Top-left origin in sketch units.
    cg.translateBy(x: inset, y: canvas - inset)
    cg.scaleBy(x: side / design, y: -side / design)

    let tile = NSBezierPath(roundedRect: NSRect(x: 0, y: 0, width: design, height: design), xRadius: 38, yRadius: 38)
    cg.saveGState()
    if pixels >= 64 {
        cg.setShadow(offset: CGSize(width: 0, height: -1.2), blur: 4, color: NSColor.black.withAlphaComponent(0.35).cgColor)
    }
    color(0x1C2340).setFill()
    tile.fill()
    cg.restoreGState()

    tile.addClip()
    color(0x8C96C9).setFill()
    for (x, y, r) in [(30.0, 40.0, 1.8), (150, 96, 2), (36, 150, 2.5), (72, 22, 2)] as [(CGFloat, CGFloat, CGFloat)] {
        NSBezierPath(ovalIn: NSRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)).fill()
    }
    let tip = NSPoint(x: 61, y: 61), joint = NSPoint(x: 76, y: 76), end = NSPoint(x: 138, y: 143)
    stroke(joint, end, width: 17, 0x0B0E1A)
    stroke(joint, end, width: 13, 0x3A4266)
    stroke(tip, joint, width: 15, 0xF4F1E8)
    color(0xFFC94A).setFill()
    sparkle(109, 49, 22).fill()
    color(0xFFE7A3).setFill()
    sparkle(47, 106, 16).fill()
    sparkle(65, 130, 10).fill()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
var images: [[String: String]] = []
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
        try render(pixels: points * scale).write(to: out.appendingPathComponent(name))
        images.append(["idiom": "mac", "size": "\(points)x\(points)", "scale": "\(scale)x", "filename": name])
    }
}
let contents: [String: Any] = ["images": images, "info": ["author": "xcode", "version": 1]]
try JSONSerialization.data(withJSONObject: contents, options: [.prettyPrinted, .sortedKeys])
    .write(to: out.appendingPathComponent("Contents.json"))
let catalog = out.deletingLastPathComponent().appendingPathComponent("Contents.json")
try Data(#"{"info":{"author":"xcode","version":1}}"#.utf8).write(to: catalog)
print("wrote \(images.count) images to \(out.path)")
