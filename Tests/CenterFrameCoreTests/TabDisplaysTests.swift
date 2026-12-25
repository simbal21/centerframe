import Testing
@testable import CenterFrameCore

@Suite("Tabs across displays and desktops")
struct TabDisplaysTests {
    private let mac = ScreenRect(x: 0, y: 1692, width: 1512, height: 982)
    private let monitor = ScreenRect(x: 0, y: 0, width: 3008, height: 1692)

    @Test func theModeFollowsTheDisplayCount() {
        #expect(TabDisplays.mode(displayCount: 1) == .ownDesktop)
        #expect(TabDisplays.mode(displayCount: 2) == .everywhere)
        #expect(TabDisplays.mode(displayCount: 1, canBringApps: true) == .everywhere)
    }

    @Test func anAppComesOnlyWhenNoWindowInSightElsewhereComesAlong() {
        func window(tab: Bool = false, on desktops: Set<UInt64>) -> AppPull.Window {
            AppPull.Window(isBehindTab: tab, desktops: desktops)
        }
        #expect(AppPull.isAllowed(others: [], current: 1))
        #expect(!AppPull.isAllowed(others: [window(on: [2])], current: 1))
        // Behind a tab, here already, on every desktop, or closed but kept by macOS.
        #expect(AppPull.isAllowed(others: [window(tab: true, on: [2]), window(on: [1]), window(on: [1, 2]), window(on: [])], current: 1))
    }

    @Test func ownDesktopTabsCountOnTheWindowsOwnDesktop() {
        // Window on another desktop: its tab lives there, ordered in once.
        #expect(TabDisplays.ownDesktopReachable(.elsewhere, panelExists: true, tabOrderedIn: true, panelReachable: false))
        #expect(!TabDisplays.ownDesktopReachable(.elsewhere, panelExists: true, tabOrderedIn: false, panelReachable: false))
        // Window here: the tab must really be here.
        #expect(!TabDisplays.ownDesktopReachable(.here, panelExists: true, tabOrderedIn: true, panelReachable: false))
        #expect(TabDisplays.ownDesktopReachable(.here, panelExists: true, tabOrderedIn: true, panelReachable: true))
        #expect(!TabDisplays.ownDesktopReachable(.here, panelExists: false, tabOrderedIn: false, panelReachable: false))
    }

    @Test func aGroupTabStandsOnTheDesktopsItsMembersTabsWouldStandOn() {
        // On screen now: the active desktop.
        #expect(TabDisplays.panelDesk(onScreenNow: true, seen: 1, placed: 2, current: 0, known: [0, 1, 2]) == 0)
        // Seen on another desktop: there.
        #expect(TabDisplays.panelDesk(onScreenNow: false, seen: 1, placed: 2, current: 0, known: [0, 1, 2]) == 1)
        // Not seen: where its group tab was first ordered in (like a window's tab panel stays).
        #expect(TabDisplays.panelDesk(onScreenNow: false, seen: nil, placed: 2, current: 0, known: [0, 1, 2]) == 2)
        // A desktop that went (merged), or nothing known: the active one (never missing, D7).
        #expect(TabDisplays.panelDesk(onScreenNow: false, seen: 5, placed: 6, current: 0, known: [0, 1]) == 0)
        #expect(TabDisplays.panelDesk(onScreenNow: false, seen: nil, placed: nil, current: 1, known: [0, 1]) == 1)
        #expect(TabDisplays.panelDesk(onScreenNow: false, seen: nil, placed: nil, current: nil, known: []) == nil)
    }

    @Test func aGroupMemberWithASecondDisplayIsReachableOnlyInItsFanHere() {
        #expect(TabDisplays.everywhereMemberReachable(groupTabReachable: true, showsHere: true, countsAsVisibleByChoice: false,
                                                      windowOnScreenHere: false))
        #expect(!TabDisplays.everywhereMemberReachable(groupTabReachable: false, showsHere: true, countsAsVisibleByChoice: false,
                                                       windowOnScreenHere: false))
        #expect(!TabDisplays.everywhereMemberReachable(groupTabReachable: true, showsHere: false, countsAsVisibleByChoice: false,
                                                       windowOnScreenHere: false))
        // Hidden here by the user's choice and shown elsewhere: fine while its window is not here.
        #expect(TabDisplays.everywhereMemberReachable(groupTabReachable: false, showsHere: false, countsAsVisibleByChoice: true,
                                                      windowOnScreenHere: false))
        #expect(!TabDisplays.everywhereMemberReachable(groupTabReachable: false, showsHere: false, countsAsVisibleByChoice: true,
                                                       windowOnScreenHere: true))
    }

    @Test func aParkedWindowNotOnScreenIsNeverJudgedOnAnotherDesktop() {
        // Device log 2026-11-04: after wake, four windows parked in the MacBook's corner were
        // "on another desktop", got no tab, and the watchdog brought them all back.
        let unknown = TabDisplays.membership(onScreenNow: false, remembered: nil, current: 0, known: [0, 1])
        #expect(unknown == .unknown)
        #expect(TabDisplays.makesPanelHere(unknown))
        // Remembered on this desktop: here, whatever the window server says.
        #expect(TabDisplays.membership(onScreenNow: false, remembered: 0, current: 0, known: [0, 1]) == .here)
        // On screen now is a yes.
        #expect(TabDisplays.membership(onScreenNow: true, remembered: 1, current: 0, known: [0, 1]) == .here)
        // A desktop that is no longer known, or no current desktop: not known.
        #expect(TabDisplays.membership(onScreenNow: false, remembered: 5, current: 0, known: [0, 1]) == .unknown)
        #expect(TabDisplays.membership(onScreenNow: false, remembered: 1, current: nil, known: [0, 1]) == .unknown)
        // Only positive knowledge says elsewhere; then the tab is made there.
        let elsewhere = TabDisplays.membership(onScreenNow: false, remembered: 1, current: 0, known: [0, 1])
        #expect(elsewhere == .elsewhere)
        #expect(!TabDisplays.makesPanelHere(elsewhere))
    }

    @Test func aTabWaitingForItsDesktopCountsAndAnUnknownOneMustStandSomewhere() {
        // Known on another desktop, no panel yet: it is made when the user comes there.
        #expect(TabDisplays.ownDesktopReachable(.elsewhere, panelExists: false, tabOrderedIn: false, panelReachable: false))
        // Not known: its tab is made here; it counts while it stands here or where it was ordered in.
        #expect(TabDisplays.ownDesktopReachable(.unknown, panelExists: true, tabOrderedIn: false, panelReachable: true))
        #expect(TabDisplays.ownDesktopReachable(.unknown, panelExists: true, tabOrderedIn: true, panelReachable: false))
        #expect(!TabDisplays.ownDesktopReachable(.unknown, panelExists: true, tabOrderedIn: false, panelReachable: false))
        #expect(!TabDisplays.ownDesktopReachable(.unknown, panelExists: false, tabOrderedIn: false, panelReachable: false))
    }

    @Test func theWatchdogStillCatchesAnUnreachableWindow() {
        var dog = HiddenWindowWatchdog()
        let reachable: Set<UInt32> = [1]
        #expect(dog.orphans(hidden: [1, 2], withVisibleTab: reachable, now: 0).isEmpty)
        #expect(dog.orphans(hidden: [1, 2], withVisibleTab: reachable, now: 2) == [2])
    }

    @Test func theHopGoesToAnotherDisplaysCornerAndBack() {
        let size = ScreenSize(width: 691, height: 518)
        let route = DesktopHop.route(target: mac, others: [monitor], size: size)
        #expect(route != nil)
        #expect(route?.home.size == size && route?.waypoint.size == size)
        #expect(route?.home.minX == mac.maxX - 1 && route?.home.minY == mac.maxY - 1)
        #expect(route?.waypoint.minX == monitor.maxX - 1 && route?.waypoint.minY == monitor.maxY - 1)
    }

    @Test func noHopWithoutAnotherDisplayOrWithAShownCorner() {
        #expect(DesktopHop.route(target: mac, others: [], size: ScreenSize(width: 691, height: 518)) == nil)
        // A display right of the target shows the target's corner: not out of sight.
        let right = ScreenRect(x: mac.maxX, y: mac.minY, width: 1920, height: mac.height + 300)
        #expect(DesktopHop.route(target: mac, others: [right], size: ScreenSize(width: 691, height: 518)) == nil)
    }
}
