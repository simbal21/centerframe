import Testing
@testable import CenterFrameCore

@Suite("Mission Control baseline")
struct MissionControlBaselineTests {
    @Test func aCountAboveTheBaselineIsShowing() {
        var baseline = MissionControlBaseline()
        let first = baseline.isShowing(count: 1)
        let second = baseline.isShowing(count: 2)
        let back = baseline.isShowing(count: 1)
        #expect(!first)
        #expect(second)
        #expect(!back)
    }

    // Device 2026-11-10: a 0 read during sleep or lock must not become the baseline, or every
    // normal desktop afterwards looks like Mission Control.
    @Test func aZeroSeenWhileHeldDoesNotLowerTheBaseline() {
        var baseline = MissionControlBaseline()
        _ = baseline.isShowing(count: 1)
        baseline.hold()
        let whileHeld = baseline.isShowing(count: 0)
        #expect(!whileHeld)
        baseline.startOver()
        let afterwards = baseline.isShowing(count: 1)
        #expect(!afterwards)
        #expect(baseline.baseline == 1)
    }

    @Test func afterStartOverTheNextCountIsLearnedFresh() {
        var baseline = MissionControlBaseline()
        _ = baseline.isShowing(count: 3)
        baseline.startOver()
        #expect(baseline.baseline == nil)
        let fresh = baseline.isShowing(count: 1)
        #expect(!fresh)
        #expect(baseline.baseline == 1)
    }

    @Test func heldAnswersFalseAndLearnsNothing() {
        var baseline = MissionControlBaseline()
        baseline.hold()
        #expect(baseline.held)
        let shown = baseline.isShowing(count: 5)
        #expect(!shown)
        #expect(baseline.baseline == nil)
    }
}
