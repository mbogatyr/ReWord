import Foundation
import Testing
@testable import ReWordKit

@Suite struct StatusIconAnimationTests {
    private typealias A = StatusIconAnimation

    @Test func activityMapsRunnerState() {
        #expect(StatusIconActivity(.idle) == .idle)
        #expect(StatusIconActivity(.working(actionID: UUID())) == .working)
        #expect(StatusIconActivity(.loadingModel(actionID: UUID(), model: "m")) == .loadingModel)
    }

    @Test func idleIsStaticAndNeedsNoTimer() {
        #expect(A.frame(activity: .idle, sinceActivityStart: 3.7, sinceFlash: nil) == StatusIconFrame(sparkle: 0, isRed: false))
        #expect(A.tickInterval(activity: .idle, sinceFlash: nil) == nil)
        #expect(A.tickInterval(activity: .idle, sinceFlash: A.flashDuration) == nil)
        #expect(A.tickInterval(activity: .idle, sinceFlash: 99) == nil)
    }

    @Test func workingPingPongsThroughSparkleLevelsAtEightFPS() {
        #expect(A.tickInterval(activity: .working, sinceFlash: nil) == 1.0 / 8)
        let frames = (0..<10).map { A.frame(activity: .working, sinceActivityStart: Double($0) / 8, sinceFlash: nil).sparkle }
        #expect(frames == [0, 1, 2, 3, 4, 3, 2, 1, 0, 1])
        #expect(A.sparkleOpacities.count == 5)
        #expect(A.sparkleOpacities[0] == 1)
    }

    @Test func loadingModelIsTheSameEffectAtHalfSpeed() {
        #expect(A.tickInterval(activity: .loadingModel, sinceFlash: nil) == 1.0 / 4)
        let frames = (0..<10).map { A.frame(activity: .loadingModel, sinceActivityStart: Double($0) / 8, sinceFlash: nil).sparkle }
        #expect(frames == [0, 0, 1, 1, 2, 2, 3, 3, 4, 4])
    }

    @Test func flashBlinksRedThreeTimesInOneAndAHalfSeconds() {
        let samples = (0..<16).map { A.frame(activity: .idle, sinceActivityStart: 0, sinceFlash: Double($0) / 8).isRed }
        #expect(samples == [true, true, false, false, true, true, false, false, true, true, false, false, false, false, false, false])
        // Count red onsets when sampled at the timer rate.
        var onsets = 0
        for i in samples.indices where samples[i] && (i == 0 || !samples[i - 1]) { onsets += 1 }
        #expect(onsets == A.flashCount)
        #expect(A.flashCount == 3)
        #expect(A.flashDuration == 1.5)
    }

    @Test func flashNeedsATimerUntilItEnds() {
        #expect(A.tickInterval(activity: .idle, sinceFlash: 0) == 1.0 / 8)
        #expect(A.tickInterval(activity: .idle, sinceFlash: 1.49) == 1.0 / 8)
        #expect(A.tickInterval(activity: .loadingModel, sinceFlash: 0.2) == 1.0 / 8)
        #expect(A.tickInterval(activity: .loadingModel, sinceFlash: 1.5) == 1.0 / 4)
        #expect(A.isFlashing(sinceFlash: 0))
        #expect(!A.isFlashing(sinceFlash: 1.5))
        #expect(!A.isFlashing(sinceFlash: nil))
        #expect(!A.isFlashing(sinceFlash: -0.1))
    }

    @Test func flashOverridesSparklesOnlyWhileRed() {
        let red = A.frame(activity: .working, sinceActivityStart: 0.25, sinceFlash: 0.1)
        #expect(red.isRed)
        let between = A.frame(activity: .working, sinceActivityStart: 0.25, sinceFlash: 0.3)
        #expect(between == StatusIconFrame(sparkle: 2, isRed: false))
        let after = A.frame(activity: .working, sinceActivityStart: 0.25, sinceFlash: 2)
        #expect(after == StatusIconFrame(sparkle: 2, isRed: false))
    }

    @Test func toleratesFloatingPointJitterAtTickBoundaries() {
        // 3 * 0.125 computed as a sum can land a hair below 0.375.
        let t = 0.125 + 0.125 + 0.125 - 1e-12
        #expect(A.frame(activity: .working, sinceActivityStart: t, sinceFlash: nil).sparkle == 3)
        #expect(A.frame(activity: .working, sinceActivityStart: -1, sinceFlash: nil).sparkle == 0)
    }
}
