import Testing
@testable import CenterFrameCore

/// A monitor unplugged for good: its tabs stay tabs on the MacBook, and go back when it returns
/// (maintainer 2026-11-04: "when the monitor goes away the tabs remain").
@Suite("Tabs of a gone display")
struct TabCarryTests {
    private let macBook = TabCarry.Host(key: "mac", isBuiltIn: true, canHideLeft: true, minX: 0)
    private let left = TabCarry.Host(key: "left", isBuiltIn: false, canHideLeft: true, minX: -2560)
    private let right = TabCarry.Host(key: "right", isBuiltIn: false, canHideLeft: true, minX: 1728)

    @Test func theMacBookTakesTheTabsFirst() {
        #expect(TabCarry.host(among: [right, macBook, left], gone: ["monitor"]) == "mac")
    }

    @Test func withoutAMacBookThatCanHideTheLeftmostOtherDisplayDoes() {
        var blocked = macBook
        blocked.canHideLeft = false   // another display beyond its edge (MACOS.md fact 64)
        #expect(TabCarry.host(among: [right, blocked, left], gone: ["monitor"]) == "left")
        // The lid closed: the MacBook is the gone display.
        #expect(TabCarry.host(among: [macBook, right], gone: ["mac"]) == "right")
    }

    @Test func nobodyCanHideThemSoTheyComeBackOnScreen() {
        var blocked = macBook
        blocked.canHideLeft = false
        #expect(TabCarry.host(among: [blocked], gone: ["monitor"]) == nil)
        #expect(TabCarry.fate(behindTab: true, host: nil) == .bringBack)
    }

    @Test func onlyWindowsBehindTabsAreCarried() {
        #expect(TabCarry.fate(behindTab: true, host: "mac") == .carry(host: "mac"))
        #expect(TabCarry.fate(behindTab: false, host: "mac") == .leave)
        #expect(TabCarry.fate(behindTab: false, host: nil) == .leave)
    }

    @Test func tabsMadeOnAMonitorComeBackAsWindowsWhenItGoes() {
        // Made on the gone display: back on screen as an ordinary window, even where a host could hide it.
        #expect(TabCarry.fate(behindTab: true, host: "mac", createdHere: true) == .bringBack)
        #expect(TabCarry.fate(behindTab: true, host: nil, createdHere: true) == .bringBack)
        // Carried there from another display: still a tab, carried on.
        #expect(TabCarry.fate(behindTab: true, host: "mac", createdHere: false) == .carry(host: "mac"))
        // A window standing in the column is never a tab.
        #expect(TabCarry.fate(behindTab: false, host: "mac", createdHere: true) == .leave)
    }

    @Test func onlyTabsMadeOnAnExternalMonitorCountAsMadeThere() {
        #expect(TabCarry.createdHere(carriedFrom: false, goneIsBuiltIn: false))
        #expect(!TabCarry.createdHere(carriedFrom: false, goneIsBuiltIn: true))
        #expect(!TabCarry.createdHere(carriedFrom: true, goneIsBuiltIn: false))
    }

    @Test func carriedTabsGoBackOnlyToAShelfThatIsThere() {
        let home = ShelfKey(display: "monitor", side: .right)
        let other = ShelfKey(display: "lost", side: .left)
        let back = TabCarry.returns(carried: [1: home, 2: other], available: [home, ShelfKey(display: "mac", side: .left)])
        #expect(back == [1: home])
        #expect(TabCarry.returns(carried: [1: home], available: []).isEmpty)
    }

    @Test func aCarriedWindowStaysBehindItsTabOnTheMacBookWithAFrame() {
        // A left strip with room for a column window: the carried card still goes behind a tab.
        let strip = ScreenRect(x: 0, y: 30, width: 600, height: 1000)
        let visible = ScreenRect(x: 0, y: 30, width: 1728, height: 1080)
        let slots = [ShelfStrip.Slot(cards: [ShelfStrip.Card()], top: 100),
                     ShelfStrip.Slot(cards: [ShelfStrip.Card(staysBehindTab: true)])]
        let r = ShelfStrip.place(strip: strip, side: .left, visible: visible, canHide: true, slots: slots)
        #expect(!r[0][0].isBehindTab)
        #expect(r[1][0].isBehindTab)
        // Where it cannot hide, it is not hidden (D7).
        let blocked = ShelfStrip.place(strip: strip, side: .left, visible: visible, canHide: false, slots: slots)
        #expect(!blocked[1][0].isBehindTab)
    }
}
