import Testing
import CoreGraphics
@testable import ReWordKit

@Suite struct CaretGeometryTests {
    let screens = [CGRect(x: 0, y: 0, width: 1440, height: 900),
                   CGRect(x: 1440, y: 100, width: 1920, height: 1080)]
    let mouse = CGPoint(x: 5, y: 6)

    func origin(_ r: CGRect?) -> CGPoint {
        CaretGeometry.menuOrigin(axBounds: r, primaryScreenMaxY: 900, screenFrames: screens, mouse: mouse)
    }

    @Test func flipsToBottomLeftOfSelection() {
        // AX rect top=100,height=20 -> bottom edge at AX y=120 -> Cocoa y=780.
        #expect(origin(CGRect(x: 200, y: 100, width: 50, height: 20)) == CGPoint(x: 200, y: 780))
    }

    @Test func nilFallsBackToMouse() { #expect(origin(nil) == mouse) }

    @Test func zeroSizeFallsBackToMouse() {
        #expect(origin(CGRect(x: 200, y: 100, width: 0, height: 0)) == mouse)
    }

    @Test func zeroWidthCaretWithHeightIsUsed() {
        #expect(origin(CGRect(x: 200, y: 100, width: 0, height: 18)) == CGPoint(x: 200, y: 782))
    }

    @Test func offScreenFallsBackToMouse() {
        #expect(origin(CGRect(x: -5000, y: 100, width: 50, height: 20)) == mouse)
    }

    @Test func nonFiniteFallsBackToMouse() {
        #expect(origin(CGRect(x: CGFloat.nan, y: 100, width: 50, height: 20)) == mouse)
    }

    @Test func secondaryScreenAbovePrimaryWorks() {
        // Screen above primary: Cocoa y 900..1980; AX y negative.
        let s = [CGRect(x: 0, y: 0, width: 1440, height: 900), CGRect(x: 0, y: 900, width: 1440, height: 1080)]
        let p = CaretGeometry.menuOrigin(axBounds: CGRect(x: 10, y: -300, width: 40, height: 20),
                                         primaryScreenMaxY: 900, screenFrames: s, mouse: mouse)
        #expect(p == CGPoint(x: 10, y: 1180))
    }
}
