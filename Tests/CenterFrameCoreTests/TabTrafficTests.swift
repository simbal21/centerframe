import Testing
@testable import CenterFrameCore

// Device 2026-11-04: hovering a second tab started its window coming out while the first one was
// still going back in; both genies ran at once.
@Suite("Tabs: a hover switch goes back first, then the next comes out")
struct TabTrafficTests {
    @Test func aWindowComingOutWaitsForTheOneGoingBackOnItsDisplay() {
        var traffic = TabTraffic()
        traffic.startsClosing(1, on: "bigDisplay", now: 10)
        #expect(traffic.mustWait(2, on: "bigDisplay", now: 10.2))
        // Not for itself, and not on another display.
        #expect(!traffic.mustWait(1, on: "bigDisplay", now: 10.2))
        #expect(!traffic.mustWait(2, on: "macbook", now: 10.2))
        // Once it is fully in, the next one comes out.
        traffic.finished(1)
        #expect(!traffic.mustWait(2, on: "bigDisplay", now: 10.3))
    }

    @Test func aGoingBackThatNeverEndsBlocksOnlyBriefly() {
        var traffic = TabTraffic()
        traffic.startsClosing(1, on: "bigDisplay", now: 10)
        #expect(traffic.mustWait(2, on: "bigDisplay", now: 10 + TabTraffic.maxWait - 0.01))
        #expect(!traffic.mustWait(2, on: "bigDisplay", now: 10 + TabTraffic.maxWait))
    }

    // Maintainer 2026-11-04: switching from tab to tab felt slow. Going back because another tab was
    // pointed at is quicker; both together stay under half a second of motion.
    @Test func aSwitchHurriesTheWindowGoingBack() {
        var traffic = TabTraffic()
        traffic.startsClosing(1, on: "bigDisplay", now: 10)
        traffic.startsClosing(2, on: "bigDisplay", now: 10, hurried: true)
        #expect(traffic.genieDuration(into: 1, now: 10) == TabTraffic.genieDuration)
        #expect(traffic.genieDuration(into: 2, now: 10) == TabTraffic.hurriedGenieDuration)
        #expect(traffic.genieDuration(into: 3, now: 10) == TabTraffic.genieDuration)
        #expect(TabTraffic.hurriedGenieDuration + TabTraffic.genieDuration <= 0.5)
    }

    // A hurried going-back whose layout never reported its end made a later normal
    // one quick too.
    @Test func aStaleHurriedGoingBackNoLongerCounts() {
        var traffic = TabTraffic()
        traffic.startsClosing(2, on: "bigDisplay", now: 10, hurried: true)
        #expect(traffic.genieDuration(into: 2, now: 10 + TabTraffic.maxWait) == TabTraffic.genieDuration)
        // And it is dropped with the next going-back: it blocks nothing.
        traffic.startsClosing(3, on: "macbook", now: 10 + TabTraffic.maxWait)
        #expect(!traffic.mustWait(4, on: "bigDisplay", now: 10 + TabTraffic.maxWait))
    }
}
