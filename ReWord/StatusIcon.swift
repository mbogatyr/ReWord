import AppKit
import Observation
import ReWordKit
import SwiftUI

/// Menu-bar label: always the wand. The sparkles shimmer while a run is in progress (slower while a
/// model loads) and the whole wand flashes red three times after a failure.
///
/// `MenuBarExtra` (menu style) copies its label into the status item as a static image, so SwiftUI
/// symbol effects and implicit animations never play there. The animation is therefore a sequence of
/// pre-rendered images swapped by `StatusIconAnimator`'s timer; the view only shows the current one.
struct StatusIcon: View {
    let model: AppModel
    @State private var animator = StatusIconAnimator()
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        Image(nsImage: animator.image)
            .onChange(of: StatusIconActivity(model.runner.state), initial: true) { _, activity in
                animator.setActivity(activity)
            }
            .onChange(of: model.errorFlashToken) {
                animator.flash()
            }
            // The label lives as long as the status item (even when the menu bar hides it), so it is
            // the one always-present view that can open the Settings scene.
            .onReceive(NotificationCenter.default.publisher(for: .reWordReopened)) { _ in
                NSApp.activate()
                openSettings()
            }
    }
}

/// Drives the frames. A timer runs only while something moves (a run or a flash); idle costs nothing.
@MainActor @Observable
final class StatusIconAnimator {
    private(set) var image: NSImage

    @ObservationIgnored private var activity: StatusIconActivity = .idle
    @ObservationIgnored private var activityStart: TimeInterval = 0
    @ObservationIgnored private var flashStart: TimeInterval?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var timerInterval: TimeInterval?

    init() {
        image = StatusIconImages.frames[0]
    }

    isolated deinit {
        timer?.invalidate()
    }

    func setActivity(_ newValue: StatusIconActivity) {
        guard newValue != activity else { return }
        activity = newValue
        activityStart = Self.now
        update(restartTimer: true)
    }

    func flash() {
        flashStart = Self.now
        update(restartTimer: true)
    }

    private func tick() {
        update(restartTimer: false)
    }

    private func update(restartTimer: Bool) {
        let now = Self.now
        var sinceFlash = flashStart.map { now - $0 }
        if !StatusIconAnimation.isFlashing(sinceFlash: sinceFlash) {
            flashStart = nil
            sinceFlash = nil
        }
        let frame = StatusIconAnimation.frame(
            activity: activity, sinceActivityStart: now - activityStart, sinceFlash: sinceFlash)
        let next = frame.isRed ? StatusIconImages.red : StatusIconImages.frames[frame.sparkle]
        if next !== image { image = next }

        let interval = StatusIconAnimation.tickInterval(activity: activity, sinceFlash: sinceFlash)
        guard let interval else {
            stopTimer()
            return
        }
        guard restartTimer || timer == nil || interval != timerInterval else { return }
        stopTimer()
        // `.common` keeps the animation running while the menu is open (event-tracking run loop mode).
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        timer.tolerance = interval / 10
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        timerInterval = interval
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
        timerInterval = nil
    }

    private static var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
}

/// Frame images of `wand.and.sparkles`. The symbol has two layers (wand, sparkles); a palette
/// configuration lets the sparkles be drawn with their own opacity. `NSImage(systemSymbolName:
/// variableValue:)` has no visible effect on this symbol, so variable values can't be used.
@MainActor
enum StatusIconImages {
    /// One template image per `StatusIconAnimation.sparkleOpacities` entry; `frames[0]` is the idle icon.
    /// Built once and shared: SwiftUI may create throwaway `StatusIcon` states.
    static let frames = StatusIconAnimation.sparkleOpacities.map { template(sparkleOpacity: $0) }
    static let red = makeRed()

    private static let symbolName = "wand.and.sparkles"
    /// Matches what SwiftUI's `Image(systemName:)` gets in the menu bar.
    private static let pointSize: CGFloat = 13

    /// Template image: adapts to light/dark menu bars and to the highlighted (menu open) state.
    private static func template(sparkleOpacity: Double) -> NSImage {
        let image = render(wand: .black, sparkles: NSColor.black.withAlphaComponent(sparkleOpacity))
        image.isTemplate = true
        return image
    }

    /// Non-template so its color shows in the menu bar.
    private static func makeRed() -> NSImage {
        let image = render(wand: .systemRed, sparkles: .systemRed)
        image.isTemplate = false
        return image
    }

    private static func render(wand: NSColor, sparkles: NSColor) -> NSImage {
        let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .regular)
            .applying(.init(paletteColors: [wand, sparkles]))
        guard let symbol = NSImage(systemSymbolName: symbolName, accessibilityDescription: "ReWord")?
            .withSymbolConfiguration(config)
        else { return NSImage() }
        // Draw through a handler so the palette colors are baked in before AppKit applies template
        // tinting, and so the image stays crisp at any backing scale.
        let image = NSImage(size: symbol.size, flipped: false) { rect in
            symbol.draw(in: rect)
            return true
        }
        image.accessibilityDescription = "ReWord"
        return image
    }
}
