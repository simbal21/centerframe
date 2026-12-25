import Testing
@testable import CenterFrameCore

@Suite("Tab auto-hide: cover, hidden place, edge band")
struct TabAutoHideTests {
    private let display = ScreenRect(x: 0, y: 0, width: 1512, height: 982)
    private let lane = ScreenRect(x: 6, y: 100, width: 48, height: 600)

    @Test func aBigOverlapCovers() {
        #expect(TabAutoHide.isCovered(lane: lane, by: [ScreenRect(x: 0, y: 0, width: 800, height: 900)]))
    }

    @Test func aSliverDoesNot() {
        // 10 pt wide overlap, or only 20 pt tall: not covered.
        #expect(!TabAutoHide.isCovered(lane: lane, by: [ScreenRect(x: 44, y: 0, width: 800, height: 900)]))
        #expect(!TabAutoHide.isCovered(lane: lane, by: [ScreenRect(x: 0, y: 680, width: 800, height: 300)]))
        #expect(!TabAutoHide.isCovered(lane: lane, by: []))
    }

    @Test func exactlyTheMinimumCovers() {
        #expect(TabAutoHide.isCovered(lane: lane, by: [ScreenRect(x: 30, y: 660, width: 100, height: 100)]))
    }

    @Test func windowsAwayFromTheLaneDoNot() {
        #expect(!TabAutoHide.isCovered(lane: lane, by: [ScreenRect(x: 200, y: 0, width: 800, height: 900)]))
    }

    @Test func hiddenTabsSitFullyPastTheEdge() {
        let tab = ScreenRect(x: 6, y: 120, width: 48, height: 100)
        let left = TabAutoHide.hiddenOrigin(for: tab, side: .left, display: display)
        #expect(left.maxX == display.minX && left.minY == 120 && left.size == tab.size)
        let rightTab = ScreenRect(x: 1458, y: 120, width: 48, height: 100)
        let right = TabAutoHide.hiddenOrigin(for: rightTab, side: .right, display: display)
        #expect(right.minX == display.maxX && right.width == 48)
    }

    @Test func edgeBandIsTwoPointsAtTheOuterEdge() {
        let left = TabAutoHide.edgeBand(display: display, side: .left, strip: lane)
        #expect(left.minX == 0 && left.width == 2 && left.minY == 100 && left.height == 600)
        #expect(left.contains(ScreenPoint(x: 0, y: 300)) && !left.contains(ScreenPoint(x: 2, y: 300)))
        let right = TabAutoHide.edgeBand(display: display, side: .right, strip: lane)
        #expect(right.maxX == display.maxX && right.contains(ScreenPoint(x: 1511, y: 300)))
    }

    @Test func stayAreaAddsAMargin() {
        let area = TabAutoHide.stayArea(lane: lane)
        #expect(area.contains(ScreenPoint(x: 70, y: 300)) && !area.contains(ScreenPoint(x: 90, y: 300)))
    }

    @Test func tuckedTabsSlideFullyOutWhenNothingLiesBeyond() {
        let tab = ScreenRect(x: 6, y: 120, width: 48, height: 100)
        let left = TabAutoHide.tuck(for: tab, side: .left, display: display, otherDisplays: [])
        #expect(left == .slideOut(ScreenRect(x: -48, y: 120, width: 48, height: 100)))
        let rightTab = ScreenRect(x: display.maxX - 54, y: 120, width: 48, height: 100)
        let right = TabAutoHide.tuck(for: rightTab, side: .right, display: display, otherDisplays: [])
        #expect(right == .slideOut(ScreenRect(x: display.maxX, y: 120, width: 48, height: 100)))
        // A display above or below does not lie beyond the side edge.
        let above = ScreenRect(x: 0, y: -1000, width: 1512, height: 1000)
        #expect(TabAutoHide.tuck(for: tab, side: .left, display: display, otherDisplays: [above]) == .slideOut(ScreenRect(x: -48, y: 120, width: 48, height: 100)))
    }

    @Test func aNeighbourBeyondTheEdgeMakesTheTabFadeInPlace() {
        let tab = ScreenRect(x: 6, y: 120, width: 48, height: 100)
        let neighbour = ScreenRect(x: -1920, y: 0, width: 1920, height: 1080)
        #expect(TabAutoHide.tuck(for: tab, side: .left, display: display, otherDisplays: [neighbour]) == .fadeInPlace)
        // The neighbour must overlap the tab's own rows.
        let low = ScreenRect(x: -1920, y: 600, width: 1920, height: 1080)
        #expect(TabAutoHide.tuck(for: tab, side: .left, display: display, otherDisplays: [low]) != .fadeInPlace)
        let rightTab = ScreenRect(x: display.maxX - 54, y: 120, width: 48, height: 100)
        let right = ScreenRect(x: display.maxX, y: 0, width: 1920, height: 1080)
        #expect(TabAutoHide.tuck(for: rightTab, side: .right, display: display, otherDisplays: [right]) == .fadeInPlace)
    }

    @Test func aTuckedTabLeavesNothingOnItsOwnDisplay() {
        let tab = ScreenRect(x: 6, y: 120, width: 48, height: 100)
        guard case let .slideOut(past) = TabAutoHide.tuck(for: tab, side: .left, display: display, otherDisplays: []) else {
            Issue.record("expected a slide")
            return
        }
        #expect(past.intersection(display) == nil || (past.intersection(display)?.width ?? 0) == 0)
    }

    @Test func theEdgeTriggerRunsAlongTheUsableHeight() {
        let display = ScreenRect(x: 0, y: 0, width: 1500, height: 900)
        let visible = ScreenRect(x: 0, y: 30, width: 1500, height: 840)   // menu bar on top, Dock at the bottom
        let left = TabAutoHide.edgeTrigger(display: display, visible: visible, side: .left)
        #expect(left.minX == 0 && left.width == TabAutoHide.edgeWidth && left.minY == 30 && left.height == 840)
        #expect(left.contains(ScreenPoint(x: 1, y: 35)) && left.contains(ScreenPoint(x: 1, y: 865)))
        #expect(!left.contains(ScreenPoint(x: 1, y: 5)) && !left.contains(ScreenPoint(x: 1, y: 890)))
        let right = TabAutoHide.edgeTrigger(display: display, visible: visible, side: .right)
        #expect(right.maxX == 1500 && right.height == 840)
    }

    // A Dock standing on the lane's side: the band runs along its inner edge, never on it. A
    // Dock that hides itself leaves only a few points: the band stays at the display's edge.
    @Test func theEdgeTriggerStaysOffASideDock() {
        let display = ScreenRect(x: 0, y: 0, width: 1500, height: 900)
        let dockLeft = ScreenRect(x: 70, y: 30, width: 1430, height: 870)
        let left = TabAutoHide.edgeTrigger(display: display, visible: dockLeft, side: .left)
        #expect(left.minX == 70 && left.width == TabAutoHide.edgeWidth)
        let hiddenDock = ScreenRect(x: 4, y: 30, width: 1496, height: 870)
        #expect(TabAutoHide.edgeTrigger(display: display, visible: hiddenDock, side: .left).minX == 0)
        let dockRight = ScreenRect(x: 0, y: 30, width: 1430, height: 870)
        #expect(TabAutoHide.edgeTrigger(display: display, visible: dockRight, side: .right).maxX == 1430)
    }
}
