import Testing
@testable import CenterFrameCore

@Suite("Side tabs: lane, heights, reveal")
struct TabLaneTests {
    private let display = ScreenRect(x: -633, y: -1692, width: 3008, height: 1692)
    private let strip = ScreenRect(x: -617, y: -1646, width: 604, height: 1630)

    @Test func laneSitsNearTheEdgeAndReservesNothing() {
        let lane = TabLane.lane(strip: strip, side: .left, display: display)
        #expect(lane.minX == display.minX + 6 && lane.width == 48 && lane.height == strip.height)
        // The lane lies over the strip's outer margin; the strip itself is whole.
        #expect(lane.maxX > strip.minX)
        let right = ScreenRect(x: 1754, y: -1646, width: 605, height: 1630)
        let rightLane = TabLane.lane(strip: right, side: .right, display: display)
        #expect(rightLane.maxX == display.maxX - 6)
    }

    @Test func everyTabOfALaneHasTheSameHeight() {
        let lane = TabLane.lane(strip: strip, side: .left, display: display)
        let heights = TabLane.tabHeights(lane: lane, heights: [300, 100, 2000])
        #expect(heights == [140, 140, 140])   // the window's height does not matter
        let arranged = TabLane.arrange(lane: lane, heights: [400, 800], tops: [nil, nil], avoiding: [])
        #expect(arranged.rects.allSatisfy { $0.height == 140 && $0.minX == lane.minX && $0.width == lane.width })
    }

    @Test func manyTabsShrinkAlikeIntoAShortLane() {
        let short = ScreenRect(x: -617, y: -1646, width: 604, height: 300)
        let lane = TabLane.lane(strip: short, side: .left, display: display)
        let heights = TabLane.tabHeights(lane: lane, heights: Array(repeating: 600, count: 8))
        #expect(heights.reduce(0, +) + 7 * TabLane.tabGap <= lane.height + 0.001)
        #expect(Set(heights).count == 1)
    }

    @Test func windowsComeOutBesideTheLaneAtTheirTabSize() {
        let lane = TabLane.lane(strip: strip, side: .left, display: display)
        let own = ScreenSize(width: 1100, height: 700)
        let size = TabLane.revealSize(own, minimum: nil, visible: display)
        #expect(size == own)
        let tab = ScreenRect(x: lane.minX, y: -1200, width: 48, height: 140)
        let out = TabLane.reveal(tab: tab, size: size, lane: lane, side: .left, visible: display)
        #expect(out.minX == lane.maxX + 10 && abs(out.midY - tab.midY) <= 1)
        #expect(out.size == own)
        // On the right, it comes out left of the lane.
        let right = ScreenRect(x: 1754, y: -1646, width: 605, height: 1630)
        let rightLane = TabLane.lane(strip: right, side: .right, display: display)
        let rightOut = TabLane.reveal(tab: ScreenRect(x: rightLane.minX, y: -1200, width: 48, height: 140), size: size,
                                      lane: rightLane, side: .right, visible: display)
        #expect(rightOut.maxX == rightLane.minX - 10)
    }

    @Test func theStandardTabSizeIsTheMacBookPreset() {
        // 40 % of the MacBook's width at 4:3: 1728 pt → 691 × 518 pt, 1512 pt → 604 × 453 pt.
        #expect(TabLane.standardSize(macBookWidth: 1728) == ScreenSize(width: 691, height: 518))
        #expect(TabLane.standardSize(macBookWidth: 1512) == ScreenSize(width: 604, height: 453))
        // Within 480–960 pt.
        #expect(TabLane.standardSize(macBookWidth: 1000).width == 480)
        #expect(TabLane.standardSize(macBookWidth: 4000) == ScreenSize(width: 960, height: 720))
    }

    @Test func revealSizeIsRaisedToTheMinimumAndCutToTheArea() {
        let visible = ScreenRect(x: 0, y: 38, width: 1512, height: 944)
        let standard = TabLane.standardSize(macBookWidth: 1728)
        // The same absolute size wherever it fits.
        #expect(TabLane.revealSize(standard, minimum: nil, visible: visible) == standard)
        #expect(TabLane.revealSize(standard, minimum: nil, visible: display) == standard)
        // The app's minimum if larger.
        #expect(TabLane.revealSize(standard, minimum: ScreenSize(width: 916, height: 400), visible: visible)
                == ScreenSize(width: 916, height: 518))
        // Never larger than the usable area beside the lane.
        #expect(TabLane.revealSize(ScreenSize(width: 5000, height: 5000), minimum: nil, visible: visible)
                == ScreenSize(width: 1512 - TabsOnly.stripWidth, height: 944))
        #expect(TabLane.revealSize(standard, minimum: ScreenSize(width: 3000, height: 400), visible: visible).width
                == 1512 - TabsOnly.stripWidth)
    }

    // MARK: Free placement and groups

    private var lane: ScreenRect { TabLane.lane(strip: strip, side: .left, display: display) }

    private func noOverlap(_ rects: [ScreenRect]) -> Bool {
        let sorted = rects.sorted { $0.minY < $1.minY }
        return zip(sorted, sorted.dropFirst()).allSatisfy { $0.0.maxY <= $0.1.minY }
    }

    @Test func tabsStandCentredAsAGroup() {
        let a = TabLane.arrange(lane: lane, heights: [400, 400, 400], tops: [nil, nil, nil], avoiding: [])
        #expect(a.groups.isEmpty && !a.overWindow)
        let union = a.rects.dropFirst().reduce(a.rects[0]) { $0.union($1) }
        #expect(abs(union.midY - lane.midY) <= 1)
        #expect(noOverlap(a.rects))
        // In the order of the wishes, not the input.
        let b = TabLane.arrange(lane: lane, heights: [400, 400], tops: [-500, -900], avoiding: [])
        #expect(b.rects[1].minY < b.rects[0].minY)
    }

    @Test func tabsAvoidShelfWindowsAndStillSitNearTheMiddle() {
        let blocked = [(-1646.0)...(-800.0)]   // the upper part is taken
        let a = TabLane.arrange(lane: lane, heights: [400, 400], tops: [nil, nil], avoiding: blocked)
        #expect(a.groups.isEmpty)
        #expect(a.rects.allSatisfy { $0.minY >= -800 + TabLane.tabGap - 0.5 && $0.maxY <= lane.maxY + 0.5 })
        #expect(noOverlap(a.rects))
        // A window across the middle: the group splits around it, never over it.
        let middle = [(-900.0)...(-700.0)]
        let b = TabLane.arrange(lane: lane, heights: [400, 400], tops: [nil, nil], avoiding: middle)
        #expect(b.rects.allSatisfy { $0.maxY <= -900 || $0.minY >= -700 } && noOverlap(b.rects))
    }

    @Test func nothingGoesIntoMoreWhileTheTabsFitAtTheMinimum() {
        // Five tabs in a lane that holds them only squeezed: they shrink, they do not pile up.
        let short = ScreenRect(x: lane.minX, y: -1000, width: 48, height: 5 * 72 + 4 * 6 + 10)
        let a = TabLane.arrange(lane: short, heights: Array(repeating: 600, count: 5), tops: [], avoiding: [])
        #expect(a.groups.isEmpty && a.rects.allSatisfy { $0.height >= TabLane.minTab - 1 })
        #expect(noOverlap(a.rects) && a.rects.allSatisfy { $0.maxY <= short.maxY + 0.5 && $0.minY >= short.minY - 0.5 })
        // Two tabs fit the one free band only squeezed: they shrink and stand side by side.
        let blocked = [(-1646.0)...(-1000.0), (-800.0)...(-16.0)]
        let b = TabLane.arrange(lane: lane, heights: [400, 400], tops: [nil, nil], avoiding: blocked)
        #expect(b.groups.isEmpty && noOverlap(b.rects))
        #expect(b.rects.allSatisfy { $0.minY >= -1000 + TabLane.tabGap - 0.5 && $0.maxY <= -800 - TabLane.tabGap + 0.5 })
    }

    @Test func aUserGroupIsOneTabAsTallAsItsTallestMember() {
        let a = TabLane.arrange(lane: lane, heights: [400, 300, 400], tops: [nil, nil, nil], avoiding: [], groups: [[1, 0]])
        #expect(a.groups.count == 1 && a.groups[0].members == [1, 0] && a.groups[0].source == 0)
        // Both members have the group tab's rect; the tab is as tall as the taller member's tab.
        #expect(a.rects[0] == a.rects[1] && a.rects[0] == a.groups[0].rect)
        #expect(a.rects[0].height == 140)
        #expect(a.group(of: 1)?.position == 0 && a.group(of: 0)?.position == 1 && a.group(of: 2) == nil)
        #expect(noOverlap([a.rects[0], a.rects[2]]))
        // The fan holds both members, in member order.
        #expect(a.groups[0].fan.rects.count == 2)
        // A group of one is no group.
        #expect(TabLane.arrange(lane: lane, heights: [400, 400], tops: [nil, nil], avoiding: [], groups: [[1]]).groups.isEmpty)
    }

    @Test func anOverfullLanePutsTheLastTabsIntoMore() {
        // Free: one band of 160. Two 72 tabs do not leave room for a third.
        let blocked = [(-1646.0)...(-1000.0), (-840.0)...(-16.0)]
        let a = TabLane.arrange(lane: lane, heights: [400, 400, 400, 400], tops: [-4, -3, -2, -1], avoiding: blocked)
        #expect(a.groups.count == 1 && a.groups[0].source == nil && !a.overWindow)
        #expect(a.group(of: 0) == nil && a.group(of: 3) != nil)
        let more = a.groups[0].rect
        #expect(more.minY >= -1000 + TabLane.tabGap - 0.5 && more.maxY <= -840 - TabLane.tabGap + 0.5)
        #expect(more.height >= TabLane.groupMinTab - 0.5)
    }

    @Test func aMoreGroupWithNoFreeBandAtAllStandsOverAWindowAndSaysSo() {
        let a = TabLane.arrange(lane: lane, heights: [400, 400], tops: [nil, nil], avoiding: [(-1646.0)...(-16.0)])
        #expect(a.overWindow && a.groups.count == 1 && a.groups[0].members.count == 2)
    }

    @Test func userGroupsInsideMoreShowTheirMembersThere() {
        // Only one tab's height is free: the group and the single go into one "More".
        let blocked = [(-1646.0)...(-1000.0), (-910.0)...(-16.0)]
        let a = TabLane.arrange(lane: lane, heights: [400, 400, 400], tops: [-3, -2, -1], avoiding: blocked, groups: [[1, 2]])
        #expect(a.groups.count == 1 && a.groups[0].source == nil && Set(a.groups[0].members) == [0, 1, 2])
    }

    @Test func groupMarksNameTheUserGroupOrMore() {
        let a = TabLane.arrange(lane: lane, heights: [400, 400, 400], tops: [nil, nil, nil], avoiding: [], groups: [[0, 2]])
        let marks = TabLane.marks(a, ids: [7])
        #expect(marks[0]?.id == .user(7) && marks[2]?.id == .user(7) && marks[1] == nil)
        #expect(marks[0]?.position == 0 && marks[2]?.position == 1 && marks[0]?.member == a.groups[0].fan.rects[0])
    }

    @Test func mirroredTabsKeepTheHeightOfTheOriginalTabs() {
        let f = TabLane.arrangeForeign(lane: lane, heights: [140, 100], tops: [nil, nil], windows: [], nativeTabs: [])
        #expect(f.rects[0].height == 140 && f.rects[1].height == 100)
    }

    @Test func foreignTabsStandAroundNativeTabsAndWindows() {
        let native = [TabLane.arrange(lane: lane, heights: [400], tops: [-1646], avoiding: []).rects[0]]
        let windows = [(-1300.0)...(-900.0)]
        let f = TabLane.arrangeForeign(lane: lane, heights: [400], tops: [nil], windows: windows, nativeTabs: native)
        #expect(f.rects[0].maxY <= native[0].minY || f.rects[0].minY >= native[0].maxY)
        #expect(f.rects[0].maxY <= windows[0].lowerBound || f.rects[0].minY >= windows[0].upperBound)
    }

    @Test func onlyWindowsCrossingTheLaneBlockIt() {
        let inside = ScreenRect(x: -617, y: -1000, width: 600, height: 300)
        let far = ScreenRect(x: 500, y: -500, width: 300, height: 300)
        #expect(TabLane.blockedRanges(lane: lane, windows: [inside, far]) == [(-1000.0)...(-700.0)])
    }
}

@Suite("Tab band")
struct TabBandTests {
    @Test func unpinnedTabsStandCentredInTheBand() {
        let strip = ScreenRect(x: 0, y: 0, width: 600, height: 1600)
        let display = ScreenRect(x: 0, y: 0, width: 3000, height: 1600)
        let band = TabLane.tabBand(strip: strip, allBehindTabs: false)
        #expect(abs(band.midY - strip.midY) < 0.5 && band.height < strip.height)
        let wide = ShelfStrip.Card(minimum: ScreenSize(width: 700, height: 300))
        let slots = (0..<3).map { _ in ShelfStrip.Slot(cards: [wide], top: nil) }
        let r = ShelfStrip.place(strip: strip, side: .left, visible: display, canHide: true, slots: slots)
        let tabs = r.map { $0[0].hit }
        #expect(tabs.allSatisfy { $0.minY >= band.minY - 1 && $0.maxY <= band.maxY + 1 })
        let middle = (tabs.map(\.minY).min()! + tabs.map(\.maxY).max()!) / 2
        #expect(abs(middle - strip.midY) < 2)
        // The parts leave a gap to the band and are never shorter than 160 pt.
        let parts = TabLane.shelfParts(strip: strip, band: band)
        #expect(parts.count == 2 && parts.allSatisfy { $0.height >= TabLane.minShelfPart })
        #expect(abs(band.minY - parts[0].maxY - LayoutEngine.gap) < 0.01)
        // A strip too short for two parts has fewer, or none.
        let short = ScreenRect(x: 0, y: 0, width: 600, height: 400)
        #expect(TabLane.shelfParts(strip: short, band: TabLane.tabBand(strip: short, allBehindTabs: false)).isEmpty)
    }
}
