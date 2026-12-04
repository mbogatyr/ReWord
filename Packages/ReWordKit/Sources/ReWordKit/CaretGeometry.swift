import CoreGraphics

/// Pure geometry for placing the quick menu at the text caret.
public enum CaretGeometry {
    /// Where to pop the menu, in Cocoa (bottom-left origin) global coordinates.
    ///
    /// `axBounds` is the selection rect in AX (top-left origin) global coordinates. The result is the
    /// bottom-left corner of that rect (just below the selection). Falls back to `mouse` when the rect
    /// is missing, empty, non-finite, or lies outside every screen.
    /// - Parameters:
    ///   - primaryScreenMaxY: `NSScreen.screens[0].frame.maxY` (height of the primary screen).
    ///   - screenFrames: Cocoa-coordinate frames of all screens.
    public static func menuOrigin(axBounds: CGRect?, primaryScreenMaxY: CGFloat,
                                  screenFrames: [CGRect], mouse: CGPoint) -> CGPoint {
        guard let r = axBounds, r.origin.x.isFinite, r.origin.y.isFinite,
              r.width.isFinite, r.height.isFinite,
              r.width > 0 || r.height > 0 else { return mouse }
        // Cocoa y of the rect's bottom edge.
        let point = CGPoint(x: r.minX, y: primaryScreenMaxY - r.maxY)
        // Slightly inset probe so a point on the bottom edge of the lowest screen still counts.
        let probe = CGPoint(x: point.x, y: point.y + 1)
        let onScreen = screenFrames.contains { $0.contains(point) || $0.contains(probe) }
        return onScreen ? point : mouse
    }
}
