import Foundation

/// What the menu-bar icon shows besides an error flash.
public enum StatusIconActivity: Equatable, Sendable {
    case idle
    case working
    case loadingModel

    public init(_ state: RunnerState) {
        switch state {
        case .idle: self = .idle
        case .working: self = .working
        case .loadingModel: self = .loadingModel
        }
    }
}

/// One frame of the menu-bar icon: which sparkle intensity to draw, or the red error frame.
public struct StatusIconFrame: Equatable, Sendable {
    /// Index into `StatusIconAnimation.sparkleOpacities`; 0 is the plain icon.
    public var sparkle: Int
    /// Draw the whole wand in red (error flash) instead of the template image.
    public var isRed: Bool

    public init(sparkle: Int, isRed: Bool) {
        self.sparkle = sparkle
        self.isRed = isRed
    }
}

/// Pure timing of the menu-bar icon animation. Frames are derived from elapsed time, not from a tick
/// counter, so a late or coalesced timer never shifts the animation.
public enum StatusIconAnimation {
    /// Sparkle opacities of the pre-rendered frames; index 0 (full) is the idle icon.
    public static let sparkleOpacities: [Double] = [1.0, 0.75, 0.5, 0.3, 0.15]
    public static let flashCount = 3
    public static let flashDuration: TimeInterval = 1.5

    private static let workingInterval: TimeInterval = 1.0 / 8
    private static let loadingInterval: TimeInterval = 1.0 / 4
    /// Sampling rate while flashing: each red/normal half of a flash (0.25 s) spans two ticks.
    private static let flashInterval: TimeInterval = 1.0 / 8
    /// Absorbs floating-point error when elapsed time lands a hair before a tick boundary.
    private static let epsilon = 1e-6

    public static func isFlashing(sinceFlash: TimeInterval?) -> Bool {
        guard let t = sinceFlash else { return false }
        return t >= 0 && t < flashDuration
    }

    /// How often the icon must be redrawn; `nil` means it is static and no timer should run.
    public static func tickInterval(activity: StatusIconActivity, sinceFlash: TimeInterval?) -> TimeInterval? {
        let base: TimeInterval? = switch activity {
        case .idle: nil
        case .working: workingInterval
        case .loadingModel: loadingInterval
        }
        guard isFlashing(sinceFlash: sinceFlash) else { return base }
        return min(base ?? flashInterval, flashInterval)
    }

    public static func frame(
        activity: StatusIconActivity, sinceActivityStart: TimeInterval, sinceFlash: TimeInterval?
    ) -> StatusIconFrame {
        StatusIconFrame(
            sparkle: sparkle(activity: activity, elapsed: sinceActivityStart),
            isRed: isRed(sinceFlash: sinceFlash))
    }

    /// Ping-pong through the sparkle levels: 0, 1, …, n-1, …, 1, 0, …
    private static func sparkle(activity: StatusIconActivity, elapsed: TimeInterval) -> Int {
        let interval: TimeInterval
        switch activity {
        case .idle: return 0
        case .working: interval = workingInterval
        case .loadingModel: interval = loadingInterval
        }
        guard elapsed > 0 else { return 0 }
        let tick = Int((elapsed / interval + epsilon).rounded(.down))
        let last = sparkleOpacities.count - 1
        let position = tick % (2 * last)
        return position <= last ? position : 2 * last - position
    }

    /// Each of the `flashCount` flashes is red for the first half of its period.
    private static func isRed(sinceFlash: TimeInterval?) -> Bool {
        guard isFlashing(sinceFlash: sinceFlash), let t = sinceFlash, t + epsilon < flashDuration else { return false }
        let period = flashDuration / Double(flashCount)
        let phase = (t + epsilon).truncatingRemainder(dividingBy: period)
        return phase < period / 2
    }
}
