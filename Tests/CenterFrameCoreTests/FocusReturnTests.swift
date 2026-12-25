import Testing
@testable import CenterFrameCore

@Suite("Who gets the keyboard back")
struct FocusReturnTests {
    private let key = ShelfKey(display: "d", side: .left)

    @Test func theAppInFrontBeforeGetsItBackUnlessTheUserClicked() {
        var focus = FocusReturn<ShelfKey, String>()
        focus.remember("Mail", for: key)
        focus.remember("Safari", for: key)   // only the first per reveal counts
        #expect(focus.takeReturn(for: key) == "Mail")
        #expect(focus.takeReturn(for: key) == nil)   // used up
        focus.remember("Mail", for: key)
        focus.noteClick(on: key)
        #expect(focus.takeReturn(for: key) == nil)
        // The click is used up with that reveal.
        focus.remember("Notes", for: key)
        #expect(focus.takeReturn(for: key) == "Notes")
    }

    // A reveal cleared without going back (torn out) left its app and click behind for the next.
    @Test func aForgottenRevealLeavesNothingForTheNext() {
        var focus = FocusReturn<ShelfKey, String>()
        focus.remember("Mail", for: key)
        focus.noteClick(on: key)
        focus.forget(key)
        focus.remember("Safari", for: key)
        #expect(focus.takeReturn(for: key) == "Safari")
        let other = ShelfKey(display: "d", side: .right)
        focus.remember("Notes", for: other)
        focus.forget(key)
        #expect(focus.takeReturn(for: other) == "Notes")
    }

    @Test func aPinnedWindowPutAwayGivesTheKeyboardBackEvenAfterAClick() {
        var focus = FocusReturn<ShelfKey, String>()
        let key = ShelfKey(display: "d", side: .left)
        focus.remember("Mail", for: key)
        focus.noteClick(on: key)
        #expect(focus.takeReturn(for: key, putAway: true) == "Mail")
        #expect(focus.takeReturn(for: key, putAway: true) == nil)
    }

    // Review 2026-11-05: A pinned (claim: Mail), then B pinned while A was in front (claim: A's app,
    // Safari). A put away: Safari has no window in sight any more, so B's claim goes on to Mail.
    @Test func aClaimFollowsTheWindowItCameAfterAndSkipsAppsOutOfSight() {
        var focus = FocusReturn<Int, String>()
        focus.remember("Mail", for: 1)
        focus.remember("Safari", for: 2, after: 1)
        #expect(focus.takeReturn(for: 1, putAway: true, inSight: { _ in true }) == "Mail")
        #expect(focus.takeReturn(for: 2, putAway: true, inSight: { $0 != "Safari" }) == "Mail")
        // With A still out, Safari (in sight) gets it.
        focus.remember("Mail", for: 1)
        focus.remember("Safari", for: 2, after: 1)
        #expect(focus.takeReturn(for: 2, inSight: { _ in true }) == "Safari")
        // Nobody in sight: nobody.
        #expect(focus.takeReturn(for: 1, inSight: { _ in false }) == nil)
    }

    @Test func aHoverSwitchHandsTheClaimOnUnlessClicked() {
        var focus = FocusReturn<Int, String>()
        focus.remember("Mail", for: 1)
        focus.handOver(from: 1, to: 2)
        #expect(focus.takeReturn(for: 2) == "Mail")
        focus.remember("Mail", for: 1)
        focus.noteClick(on: 1)
        focus.handOver(from: 1, to: 2)
        #expect(focus.takeReturn(for: 2) == nil)
    }
}
