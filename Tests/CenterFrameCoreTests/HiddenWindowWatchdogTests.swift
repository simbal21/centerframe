import Testing
@testable import CenterFrameCore

@Suite("Hidden window watchdog")
struct HiddenWindowWatchdogTests {
    @Test func graceKeepsANewTabFromTripping() {
        var dog = HiddenWindowWatchdog()
        #expect(dog.orphans(hidden: [1], withVisibleTab: [], now: 10).isEmpty)
        #expect(dog.orphans(hidden: [1], withVisibleTab: [], now: 11.4).isEmpty)
        #expect(dog.orphans(hidden: [1], withVisibleTab: [], now: 11.6) == [1])
    }

    @Test func aWindowWithATabIsNeverAnOrphan() {
        var dog = HiddenWindowWatchdog()
        #expect(dog.orphans(hidden: [1], withVisibleTab: [1], now: 0).isEmpty)
        #expect(dog.orphans(hidden: [1], withVisibleTab: [1], now: 100).isEmpty)
    }

    // While only displays change the clocks pause; they neither run nor start over.
    @Test func aPauseKeepsWhatWasCountedAndStopsTheClock() {
        var dog = HiddenWindowWatchdog()
        #expect(dog.orphans(hidden: [1], withVisibleTab: [], now: 0).isEmpty)
        dog.pause(now: 1)
        dog.pause(now: 5)   // a second pause does not move the start
        // 1 s counted before the pause; the clock goes on from there at the next check.
        #expect(dog.orphans(hidden: [1], withVisibleTab: [], now: 30).isEmpty)
        #expect(dog.orphans(hidden: [1], withVisibleTab: [], now: 30.4).isEmpty)
        #expect(dog.orphans(hidden: [1], withVisibleTab: [], now: 30.6) == [1])
    }

    @Test func recoveryResetsTheClock() {
        var dog = HiddenWindowWatchdog()
        _ = dog.orphans(hidden: [1], withVisibleTab: [], now: 0)
        // The tab appears just before the grace ends, then vanishes again: a fresh grace.
        #expect(dog.orphans(hidden: [1], withVisibleTab: [1], now: 1.4).isEmpty)
        #expect(dog.orphans(hidden: [1], withVisibleTab: [], now: 1.6).isEmpty)
        #expect(dog.orphans(hidden: [1], withVisibleTab: [], now: 3.0).isEmpty)
        #expect(dog.orphans(hidden: [1], withVisibleTab: [], now: 3.2) == [1])
    }

    @Test func forgetsWindowsThatAreNoLongerHidden() {
        var dog = HiddenWindowWatchdog()
        _ = dog.orphans(hidden: [1], withVisibleTab: [], now: 0)
        #expect(dog.orphans(hidden: [], withVisibleTab: [], now: 2).isEmpty)
        // Hidden again later: the old clock must not count.
        #expect(dog.orphans(hidden: [1], withVisibleTab: [], now: 5).isEmpty)
        #expect(dog.orphans(hidden: [1], withVisibleTab: [], now: 6.6) == [1])
    }

    @Test func severalWindowsAreJudgedEachOnItsOwnClock() {
        var dog = HiddenWindowWatchdog()
        _ = dog.orphans(hidden: [3, 1], withVisibleTab: [], now: 0)
        // Window 2 joins late; 1 and 3 are overdue, 4 has a tab.
        let result = dog.orphans(hidden: [1, 2, 3, 4], withVisibleTab: [4], now: 2)
        #expect(result == [1, 3])
        #expect(dog.orphans(hidden: [1, 2, 3, 4], withVisibleTab: [4], now: 3.6) == [1, 2, 3])
    }

    @Test func aFailedReturnIsReportedAgain() {
        var dog = HiddenWindowWatchdog()
        _ = dog.orphans(hidden: [1], withVisibleTab: [], now: 0)
        #expect(dog.orphans(hidden: [1], withVisibleTab: [], now: 2) == [1])
        #expect(dog.orphans(hidden: [1], withVisibleTab: [], now: 7) == [1])
    }

    @Test func aTuckedTabCountsAsReachableWithoutOverlappingAnyDisplay() {
        // Dock-like: entirely past the edge (or faded out), state decides, not geometry.
        #expect(HiddenWindowWatchdog.tabIsReachable(orderedIn: true, onActiveSpace: true, overlapsDisplay: false, tucked: true))
        #expect(HiddenWindowWatchdog.tabIsReachable(orderedIn: true, onActiveSpace: true, overlapsDisplay: true, tucked: false))
        // Off screen without being tucked: lost.
        #expect(!HiddenWindowWatchdog.tabIsReachable(orderedIn: true, onActiveSpace: true, overlapsDisplay: false, tucked: false))
        // Not ordered in, or on another Space: never.
        #expect(!HiddenWindowWatchdog.tabIsReachable(orderedIn: false, onActiveSpace: true, overlapsDisplay: true, tucked: true))
        #expect(!HiddenWindowWatchdog.tabIsReachable(orderedIn: true, onActiveSpace: false, overlapsDisplay: true, tucked: true))
    }

    @Test func tuckedTabsKeepTheirWindowsOutOfTheOrphanList() {
        var dog = HiddenWindowWatchdog()
        let reachable = HiddenWindowWatchdog.tabIsReachable(orderedIn: true, onActiveSpace: true, overlapsDisplay: false, tucked: true)
        let with: Set<UInt32> = reachable ? [1] : []
        #expect(dog.orphans(hidden: [1], withVisibleTab: with, now: 0).isEmpty)
        #expect(dog.orphans(hidden: [1], withVisibleTab: with, now: 60).isEmpty)
    }
}

@Suite("Watchdog skip on full-screen Spaces")
struct WatchdogSkipTests {
    @Test func skipsOnlyOnARealFullScreenSpace() {
        #expect(HiddenWindowWatchdog.skipsCheck(ownDesktopMode: false, panelOrderedIn: true, panelOnActiveSpace: false, hiddenWindowOnThisSpace: false))
    }

    @Test func neverSkipsWithOnlyTheMacBook() {
        #expect(!HiddenWindowWatchdog.skipsCheck(ownDesktopMode: true, panelOrderedIn: true, panelOnActiveSpace: false, hiddenWindowOnThisSpace: false))
    }

    @Test func neverSkipsWhileAHiddenWindowIsOnThisSpace() {
        #expect(!HiddenWindowWatchdog.skipsCheck(ownDesktopMode: false, panelOrderedIn: true, panelOnActiveSpace: false, hiddenWindowOnThisSpace: true))
    }

    @Test func doesNotSkipWhenAPanelIsHereOrNoneIsOrderedIn() {
        #expect(!HiddenWindowWatchdog.skipsCheck(ownDesktopMode: false, panelOrderedIn: true, panelOnActiveSpace: true, hiddenWindowOnThisSpace: false))
        #expect(!HiddenWindowWatchdog.skipsCheck(ownDesktopMode: false, panelOrderedIn: false, panelOnActiveSpace: false, hiddenWindowOnThisSpace: false))
    }
}
