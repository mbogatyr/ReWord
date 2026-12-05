import AppKit

/// LM Studio's menu-bar icon — a rounded square with four stepped bars — as a monochrome template
/// image, so the Settings tab icon tints like the SF Symbols beside it (accent when selected, dark
/// mode) and matches their visual size. Each bar has a solid body and a fainter tail, like the original.
enum LMStudioGlyph {
    /// (start, end) of each bar as fractions of the inner width, top to bottom.
    private static let bars: [(CGFloat, CGFloat)] = [(0.0, 0.78), (0.28, 1.0), (0.0, 0.86), (0.28, 0.72)]

    @MainActor static let image: NSImage = {
        let image = NSImage(size: NSSize(width: 20, height: 20), flipped: true) { rect in
            let s = rect.width / 20
            // The tab bar scales this image to its icon cell, so the drawing keeps SF-Symbol-like margins.
            let box = rect.insetBy(dx: 3.9 * s, dy: 3.9 * s)
            let border = NSBezierPath(roundedRect: box, xRadius: 3.0 * s, yRadius: 3.0 * s)
            border.lineWidth = 1.2 * s
            NSColor.black.setStroke()
            border.stroke()

            let inner = box.insetBy(dx: 2.1 * s, dy: 2.4 * s)
            let barHeight = 1.35 * s
            let gap = (inner.height - CGFloat(bars.count) * barHeight) / CGFloat(bars.count - 1)
            var y = inner.minY
            for (start, end) in bars {
                let x0 = inner.minX + inner.width * start, x1 = inner.minX + inner.width * end
                let tail = (x1 - x0) * 0.32
                func capsule(_ a: CGFloat, _ b: CGFloat) -> NSBezierPath {
                    NSBezierPath(roundedRect: NSRect(x: a, y: y, width: b - a, height: barHeight),
                                 xRadius: barHeight / 2, yRadius: barHeight / 2)
                }
                NSColor.black.withAlphaComponent(0.4).setFill()
                capsule(x1 - tail - barHeight, x1).fill()
                NSColor.black.setFill()
                capsule(x0, x1 - tail).fill()
                y += barHeight + gap
            }
            return true
        }
        image.isTemplate = true
        return image
    }()
}
