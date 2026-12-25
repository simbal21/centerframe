import Testing
@testable import CenterFrameCore

@Suite("Calm shelf placement")
struct ShelfCalmTests {
    private let display = ScreenRect(x: -633, y: -1692, width: 3008, height: 1692)
    private let strip = ScreenRect(x: -617, y: -1646, width: 604, height: 1630)
    private func one(_ top: Double?, min: ScreenSize? = nil) -> ShelfStrip.Slot {
        ShelfStrip.Slot(cards: [ShelfStrip.Card(minimum: min)], top: top)
    }
    private func place(_ slots: [ShelfStrip.Slot], anchor: Int? = nil, canHide: Bool = true) -> [[ShelfPlacement]] {
        ShelfStrip.place(strip: strip, side: .left, visible: display, canHide: canHide, slots: slots, anchor: anchor)
    }

    @Test func aWindowUpToTheFullStripWidthStaysVisibleAtTheOuterEdge() {
        // Safari keeps at least 574 pt; the strip is 604 pt and fully usable.
        let r = place([one(-1300, min: ScreenSize(width: 574, height: 0))], anchor: 0)
        #expect(!r[0][0].isBehindTab)
        #expect(r[0][0].frame.width == 604)   // the strip's width; the app's 574 minimum fits
        #expect(r[0][0].frame.minX == strip.minX)   // outer edge on the strip's outer edge
        // Wider than the whole strip: behind a tab.
        let wide = place([one(-1300, min: ScreenSize(width: 680, height: 0))], anchor: 0)
        #expect(wide[0][0].isBehindTab)
    }

    @Test func aDroppedWindowStaysWhereItWasDropped() {
        // Dropped in the upper part (above the tab band): it stays at its top, the full strip width.
        let r = place([one(-1600)], anchor: 0)
        #expect(r[0][0].frame == ScreenRect(x: -617, y: -1600, width: 604, height: 453))
    }

    @Test func droppedTooLowIsPulledInsideTheStrip() {
        let r = place([one(-100)], anchor: 0)
        #expect(r[0][0].frame.maxY == strip.maxY)
    }

    @Test func overlappingNeighboursAreNudgedNotResorted() {
        // A; B dropped overlapping A's lower half (both in the upper part): B stays, A moves up just enough.
        func small(_ top: Double) -> ShelfStrip.Slot { ShelfStrip.Slot(cards: [ShelfStrip.Card(shelfSize: ScreenSize(width: 604, height: 200))], top: top) }
        let r = place([small(-1500), small(-1400)], anchor: 1)
        #expect(r[1][0].frame.minY == -1400)
        #expect(r[0][0].frame.minY == -1612)
        #expect(r[0][0].frame.maxY + 12 <= r[1][0].frame.minY + 0.5)
        #expect(r[0][0].frame.minY >= strip.minY)
        // A far away is left alone.
        let calm = place([small(-1646), small(-500)], anchor: 1)
        #expect(calm[0][0].frame.minY == -1646 && calm[1][0].frame.minY == -500)
    }

    @Test func noReflowWhenOneLeaves() {
        // Two windows (one above the tab band, one below) stay put (no closing up).
        let r = place([one(-1646), one(-500)])
        #expect(r[0][0].frame.minY == -1646 && r[1][0].frame.minY == -500)
    }

    @Test func tooManyShrinkAndStayInside() {
        let r = place(Array(repeating: one(nil), count: 6))
        #expect(r.allSatisfy { $0[0].frame.height >= ShelfStrip.minSlotHeight })
        #expect(r.last![0].frame.maxY <= strip.maxY + 1)
        let frames = r.map { $0[0].frame }.sorted { $0.minY < $1.minY }
        #expect(zip(frames, frames.dropFirst()).allSatisfy { $0.0.maxY <= $0.1.minY })
    }

    @Test func anOversizedWindowGoesBehindATabAndAffectsNoOtherWindow() {
        // Calendar can't get narrower than 680: it alone goes behind a tab; the others stay in the column.
        let r = place([one(-1646), one(-1000, min: ScreenSize(width: 680, height: 503)), one(-600, min: ScreenSize(width: 540, height: 300))], anchor: 1)
        #expect(r[1][0].isBehindTab)
        #expect(!r[0][0].isBehindTab && !r[2][0].isBehindTab)   // 540 fits the strip: not dragged behind a tab
        // Windows keep the whole strip; the tab sits at a height where no window is.
        #expect(r[0][0].frame.minX == strip.minX)
        let tab = r[1][0].hit
        for slot in [0, 2] {
            let f = r[slot][0].frame
            #expect(tab.maxY <= f.minY || tab.minY >= f.maxY)
        }
    }

    @Test func withoutHidingTheOversizedOneStaysInTheColumn() {
        let r = place([one(-1646, min: ScreenSize(width: 680, height: 503))], canHide: false)
        #expect(!r[0][0].isBehindTab && r[0][0].frame.minX == strip.minX && r[0][0].frame.width == 680)
    }

    @Test func stacksCascadeByFortyFourPoints() {
        let r = place([ShelfStrip.Slot(cards: [ShelfStrip.Card(), ShelfStrip.Card()], top: -1646)])
        #expect(r[0][1].frame.minY - r[0][0].frame.minY == 44)
        #expect(r[0][0].hit.height == 44)
    }

}

@Suite("Calm shelf placement: no room above")
struct ShelfCalmEdgeTests {
    @Test func whenThereIsNoRoomAboveTheDroppedOneGivesWay() {
        let display = ScreenRect(x: -633, y: -1692, width: 3008, height: 1692)
        let strip = ScreenRect(x: -617, y: -1646, width: 604, height: 1630)
        let slots = [ShelfStrip.Slot(cards: [ShelfStrip.Card()], top: -1646), ShelfStrip.Slot(cards: [ShelfStrip.Card()], top: -1600)]
        let r = ShelfStrip.place(strip: strip, side: .left, visible: display, canHide: true, slots: slots, anchor: 1)
        #expect(r[0][0].frame.minY == -1646)
        #expect(r[1][0].frame.minY == r[0][0].frame.maxY + 12)
    }
}

@Suite("Calm shelf placement: sizes and tabs")
struct ShelfRound4Tests {
    private let display = ScreenRect(x: -633, y: -1692, width: 3008, height: 1692)
    private let strip = ScreenRect(x: -617, y: -1646, width: 604, height: 1630)
    private func place(_ slots: [ShelfStrip.Slot], anchor: Int? = nil) -> [[ShelfPlacement]] {
        ShelfStrip.place(strip: strip, side: .left, visible: display, canHide: true, slots: slots, anchor: anchor)
    }

    @Test func aWindowResizedByHandKeepsItsSize() {
        let card = ShelfStrip.Card(shelfSize: ScreenSize(width: 500, height: 400))
        let r = place([ShelfStrip.Slot(cards: [card], top: -1600)])
        #expect(r[0][0].frame == ScreenRect(x: -617, y: -1600, width: 500, height: 400))
    }

    @Test func cardsOfAStackHaveOneSize() {
        let small = ShelfStrip.Card()
        let big = ShelfStrip.Card(minimum: ScreenSize(width: 500, height: 460))
        let r = place([ShelfStrip.Slot(cards: [small, big], top: -1646)])
        #expect(r[0][0].frame.size == r[0][1].frame.size)
        #expect(r[0][0].frame.height >= 460)
    }

    @Test func tabsKeepTheirOrderAndNeverOverlap() {
        let wide = ShelfStrip.Card(minimum: ScreenSize(width: 680, height: 503))
        let r = place([ShelfStrip.Slot(cards: [wide], top: -800), ShelfStrip.Slot(cards: [wide], top: -790)])
        let a = r[0][0].hit, b = r[1][0].hit
        #expect(a.minY < b.minY)   // the order of the wishes
        #expect(a.maxY <= b.minY || b.maxY <= a.minY)
    }

}

@Suite("Full strip: tabs find free heights")
struct FullStripTests {
    private let display = ScreenRect(x: -633, y: -1692, width: 3008, height: 1692)
    private let strip = ScreenRect(x: -617, y: -1646, width: 604, height: 1630)
    private let wide = ShelfStrip.Card(minimum: ScreenSize(width: 680, height: 503))

    private func place(_ slots: [ShelfStrip.Slot]) -> [[ShelfPlacement]] {
        ShelfStrip.place(strip: strip, side: .left, visible: display, canHide: true, slots: slots, anchor: nil)
    }

    @Test func windowsReachTheOuterEdgeEvenWithTabs() {
        let r = place([ShelfStrip.Slot(cards: [ShelfStrip.Card()], top: -1646), ShelfStrip.Slot(cards: [wide], top: -500)])
        #expect(r[0][0].frame.minX == strip.minX && r[0][0].frame.width == 604)
        #expect(r[1][0].isBehindTab && r[1][0].group == nil)
    }

    @Test func aTabNeverSitsOverAShelfWindow() {
        let r = place([ShelfStrip.Slot(cards: [ShelfStrip.Card()], top: -1646),
                       ShelfStrip.Slot(cards: [wide], top: -1500)])
        let win = r[0][0].frame, tab = r[1][0].hit
        #expect(tab.maxY <= win.minY || tab.minY >= win.maxY)
    }

    @Test func manyTabsAndWindowsKeepTheTabsInTheBand() {
        // Two windows (above and below the band) and eight tabs: the tabs share the band, shrunk
        // together, never over each other or over a window.
        let band = TabLane.tabBand(strip: strip, allBehindTabs: false)
        let high = ShelfStrip.Card(shelfSize: ScreenSize(width: 604, height: 400))
        let slots = [ShelfStrip.Slot(cards: [high], top: -1646), ShelfStrip.Slot(cards: [high], top: -420)]
            + Array(repeating: ShelfStrip.Slot(cards: [wide], top: nil), count: 8)
        let r = place(slots)
        let tabs = r.dropFirst(2).map { $0[0].hit }.sorted { $0.minY < $1.minY }
        #expect(tabs.allSatisfy { $0.minY >= band.minY - 1 && $0.maxY <= band.maxY + 1 })
        #expect(zip(tabs, tabs.dropFirst()).allSatisfy { $0.0.maxY <= $0.1.minY })
        for window in [r[0][0].frame, r[1][0].frame] {
            for tab in tabs { #expect(tab.maxY <= window.minY || tab.minY >= window.maxY) }
        }
    }
}

@Suite("Shelf: strips, hover, hit test, staying on the shelf")
struct ShelfStripGeometryTests {
    private let display = ScreenRect(x: -633, y: -1692, width: 3008, height: 1692)
    private let strip = ScreenRect(x: -617, y: -1646, width: 604, height: 1630)

    @Test func oneStripPerSide() {
        let center = Zone(id: .center, rect: ScreenRect(x: 3, y: -1646, width: 1735, height: 1630))
        let right = Zone(id: .right, rect: ScreenRect(x: 1754, y: -1646, width: 605, height: 1630))
        let strips = ShelfStrip.strips(zones: [center, Zone(id: .left, rect: strip), right])
        #expect(strips == [.left: strip, .right: right.rect])
        #expect(ShelfSide(zone: .left) == .left && ShelfSide(zone: .right) == .right && ShelfSide(zone: .center) == nil)
        #expect(ShelfSide.left.zone == .left && ShelfSide.right.zone == .right)
    }

    @Test func hitTestFindsCardsAndTabs() {
        let wide = ShelfStrip.Card(minimum: ScreenSize(width: 680, height: 600))
        let r = ShelfStrip.place(strip: strip, side: .left, visible: display, canHide: true,
                                 slots: [ShelfStrip.Slot(cards: [ShelfStrip.Card(), ShelfStrip.Card()], top: -1646),
                                         ShelfStrip.Slot(cards: [wide], top: -600)])
        let front = r[0][1].frame
        let tab = try! #require(r[1][0].tab)
        #expect(r[0][0].tab == nil)
        #expect(ShelfStrip.hitTest(ScreenPoint(x: -400, y: -1640), in: r).map { [$0.slot, $0.card] } == [0, 0])   // back card's band
        #expect(ShelfStrip.hitTest(ScreenPoint(x: -400, y: front.midY), in: r).map { [$0.slot, $0.card] } == [0, 1])
        #expect(ShelfStrip.hitTest(ScreenPoint(x: tab.midX, y: tab.midY), in: r).map { [$0.slot, $0.card] } == [1, 0])
        #expect(ShelfStrip.hitTest(ScreenPoint(x: 500, y: -1000), in: r) == nil)
    }

    @Test func anOversizedWindowStillCountsAsOnTheShelf() {
        // 1400 pt wide in a 604 pt strip: its centre lies outside while it is still shelved.
        let wide = ScreenRect(x: -617, y: -1646, width: 1400, height: 819)
        #expect(!strip.contains(wide.center))
        #expect(ShelfStrip.stillOnShelf(wide, strip: strip, side: .left, lastPlaced: wide))
        #expect(ShelfStrip.stillOnShelf(wide, strip: strip, side: .left, lastPlaced: nil))
        // Dragged away into the frame: no longer on the shelf.
        let moved = ScreenRect(x: 300, y: -1300, width: 1400, height: 819)
        #expect(!ShelfStrip.stillOnShelf(moved, strip: strip, side: .left, lastPlaced: wide))
        // Right side: the outer (right) top corner decides.
        let rightStrip = ScreenRect(x: 1754, y: -1646, width: 605, height: 1630)
        let right = ScreenRect(x: rightStrip.maxX - 1400, y: -1646, width: 1400, height: 819)
        #expect(ShelfStrip.stillOnShelf(right, strip: rightStrip, side: .right, lastPlaced: nil))
    }

    // A shelf window tiled by macOS (fn⌃←) was only noticed at the next layout; hover could grow
    // it back over its old slot first.
    @Test func aWindowMovedBySomethingElseIsTold() {
        let strip = ScreenRect(x: -617, y: -1646, width: 604, height: 1630)
        let placed = ScreenRect(x: -617, y: -1400, width: 604, height: 453)
        func moved(_ frame: ScreenRect, after time: Double = 10) -> Bool {
            ShelfStrip.movedByOthers(frame, placed: placed, strip: strip, side: .left, sincePlaced: time)
        }
        // Where CenterFrame put it, give or take a point: not moved.
        #expect(!moved(placed.insetBy(dx: 1, dy: 1)))
        // Its app settling its own size in place: not moved.
        #expect(!moved(ScreenRect(x: -617, y: -1400, width: 590, height: 480)))
        // macOS tiling it to the left half (with margins, top-left close by), long after the
        // placement: moved.
        let tiled = ScreenRect(x: -620, y: -1400, width: 1500, height: 1640)
        #expect(moved(tiled))
        // Moved within the strip by its app: moved, also right after the placement.
        let lower = ScreenRect(x: -617, y: -900, width: 604, height: 453)
        #expect(moved(lower))
        #expect(moved(lower, after: 0.5))
        // Full screen size into the frame: moved.
        #expect(moved(ScreenRect(x: -633, y: -1667, width: 3008, height: 1667)))
    }

    // Device 2026-11-04 (Spotify, Safari): a window whose app kept it wider than the strip was
    // released 0.5 s after its placement as "moved by something else", before the minimum
    // learning could make it a tab; on the right shelf it stuck out past the screen edge.
    @Test func anAppKeepingItsWindowLargerIsNeverMovedByOthers() {
        let left = ScreenRect(x: -622, y: -1684, width: 624, height: 1676)
        let placed = ScreenRect(x: -622, y: -1300, width: 624, height: 468)
        // Spotify keeps 800 pt: origin kept, wider than the strip, right after the placement.
        let spotify = ScreenRect(x: -622, y: -1300, width: 800, height: 600)
        #expect(!ShelfStrip.movedByOthers(spotify, placed: placed, strip: left, side: .left, sincePlaced: 0.5))
        #expect(!ShelfStrip.movedByOthers(spotify, placed: placed, strip: left, side: .left, sincePlaced: ShelfStrip.settleTime))
        // Right strip: the app grows from its top-left corner, past the screen's right edge.
        let right = ScreenRect(x: 1762, y: -1684, width: 624, height: 1676)
        let rightPlaced = ScreenRect(x: right.maxX - 624, y: -1300, width: 624, height: 468)
        let grownRight = ScreenRect(x: rightPlaced.minX, y: -1300, width: 800, height: 600)
        #expect(!ShelfStrip.movedByOthers(grownRight, placed: rightPlaced, strip: right, side: .right, sincePlaced: 0.5))
        // ... or CenterFrame put it flush at its real width and it grows leftward (right edge kept).
        let grownLeftward = ScreenRect(x: right.maxX - 820, y: -1300, width: 820, height: 600)
        #expect(!ShelfStrip.movedByOthers(grownLeftward, placed: rightPlaced, strip: right, side: .right, sincePlaced: 0.5))
        // The right-edge rule is only for a right strip.
        let leftShift = ScreenRect(x: placed.maxX - 820, y: -1300, width: 820, height: 600)
        #expect(ShelfStrip.movedByOthers(leftShift, placed: placed, strip: left, side: .left, sincePlaced: 0.5))
        // And such a window is still on its shelf for the layout (it is contained, not pruned).
        #expect(ShelfStrip.stillOnShelf(grownRight, strip: right, side: .right, lastPlaced: rightPlaced))
        #expect(!ShelfStrip.stillOnShelf(grownRight, strip: right, side: .right, lastPlaced: nil))
    }

    @Test func aWindowStickingOutIsContainedAtItsRealSize() {
        let right = ScreenRect(x: 1762, y: -1684, width: 624, height: 1676)
        let grown = ScreenRect(x: right.maxX - 624, y: -1300, width: 800, height: 600)
        #expect(ShelfStrip.sticksOut(grown, strip: right))
        let inside = ShelfStrip.contained(grown, strip: right, side: .right, vertical: right)
        // Flush with the outer (right) edge at its real width: x = strip.maxX − width.
        #expect(inside == ScreenRect(x: right.maxX - 800, y: -1300, width: 800, height: 600))
        #expect(inside.maxX == right.maxX)
        // Left strip: flush with the left edge; too low: moved up into the strip.
        let left = ScreenRect(x: -622, y: -1684, width: 624, height: 1676)
        let low = ScreenRect(x: -600, y: -300, width: 624, height: 468)
        let up = ShelfStrip.contained(low, strip: left, side: .left, vertical: left)
        #expect(up.minX == left.minX && up.maxY == left.maxY)
        // A window that fits stands inside.
        #expect(!ShelfStrip.sticksOut(ScreenRect(x: -622, y: -1300, width: 624, height: 468), strip: left))
        // Taller than the strip: its top at the strip's top, never above it.
        let tall = ShelfStrip.contained(ScreenRect(x: -622, y: -1300, width: 600, height: 2000), strip: left, side: .left, vertical: left)
        #expect(tall.minY == left.minY)
    }
}

@Suite("Shelf: windows behind tabs take the tab-window size")
struct ShelfTabSizeTests {
    private let display = ScreenRect(x: -633, y: -1692, width: 3008, height: 1692)
    private let strip = ScreenRect(x: -617, y: -1646, width: 604, height: 1630)
    private let standard = TabLane.standardSize(macBookWidth: 1728)

    @Test func aTooWideWindowComesOutAtTheStandardTabSize() {
        let card = ShelfStrip.Card(minimum: ScreenSize(width: 640, height: 400))
        let r = ShelfStrip.place(strip: strip, side: .left, visible: display, canHide: true,
                                 slots: [ShelfStrip.Slot(cards: [card], top: -1000)])
        #expect(r[0][0].isBehindTab)
        #expect(r[0][0].frame.size == ScreenSize(width: 691, height: 518))
        // Beside the lane, centred on its tab.
        let lane = TabLane.lane(strip: strip, side: .left, display: display)
        #expect(r[0][0].frame.minX == lane.maxX + TabLane.laneGap)
        #expect(abs(r[0][0].frame.midY - r[0][0].hit.midY) <= 1)
    }

    @Test func anAppMinimumLargerThanTheStandardWins() {
        let calendar = ShelfStrip.Card(minimum: ScreenSize(width: 916, height: 600))
        let r = ShelfStrip.place(strip: strip, side: .left, visible: display, canHide: true,
                                 slots: [ShelfStrip.Slot(cards: [calendar], top: -1000)])
        #expect(r[0][0].frame.size == ScreenSize(width: 916, height: 600))
    }

    @Test func focusModePutsEveryWindowBehindATabInColumnOrder() {
        let byHand = ScreenSize(width: 916, height: 600)
        let slots = [ShelfStrip.Slot(cards: [ShelfStrip.Card(tabSize: byHand)], top: -1646),
                     ShelfStrip.Slot(cards: [ShelfStrip.Card()], top: -1100),
                     ShelfStrip.Slot(cards: [ShelfStrip.Card(shelfSize: ScreenSize(width: 500, height: 700))], top: -600)]
        let r = ShelfStrip.place(strip: strip, side: .left, visible: display, canHide: true, allBehindTabs: true,
                                 tabSize: standard, slots: slots)
        #expect(r.allSatisfy { $0[0].isBehindTab })
        #expect(r[0][0].hit.minY < r[1][0].hit.minY && r[1][0].hit.minY < r[2][0].hit.minY)
        // The size given by hand while out, else the standard tab size (not the column size).
        #expect(r[0][0].frame.size == byHand)
        #expect(r[1][0].frame.size == standard)
        #expect(r[2][0].frame.size == standard)
        // Every tab of a lane is the same height (140 pt).
        #expect(r[0][0].hit.height == TabLane.maxTab)
    }

    @Test func focusModeNeedsAPlaceToHide() {
        let r = ShelfStrip.place(strip: strip, side: .left, visible: display, canHide: false, allBehindTabs: true,
                                 slots: [ShelfStrip.Slot(cards: [ShelfStrip.Card()], top: -1646)])
        #expect(!r[0][0].isBehindTab)
    }

    @Test func theMacBookAloneShowsTabsAtTheLeftEdgeWithWindowsAtTheTabSize() {
        let macBook = Fixtures.builtIn14
        let tabsStrip = TabsOnly.strip(display: macBook)
        let standard = TabLane.standardSize(macBookWidth: macBook.frame.width)
        let r = ShelfStrip.place(strip: tabsStrip, side: .left, visible: macBook.visibleFrame,
                                 canHide: true, allBehindTabs: true, tabSize: standard, slots: [ShelfStrip.Slot(cards: [ShelfStrip.Card()])])
        #expect(r[0][0].isBehindTab)
        #expect(r[0][0].hit.minX == macBook.frame.minX + TabLane.laneInset)
        #expect(r[0][0].frame.size == standard)
        #expect(r[0][0].frame.minX == tabsStrip.maxX)
    }

    @Test func userTabGroupsAreOneTabInMemberOrder() {
        let first = ShelfStrip.Card(minimum: ScreenSize(width: 680, height: 503), tabGroup: 1, groupPosition: 1)
        let second = ShelfStrip.Card(minimum: ScreenSize(width: 680, height: 503), tabGroup: 1, groupPosition: 0)
        let r = ShelfStrip.place(strip: strip, side: .left, visible: display, canHide: true,
                                 slots: [ShelfStrip.Slot(cards: [first], top: -1400), ShelfStrip.Slot(cards: [ShelfStrip.Card(minimum: ScreenSize(width: 680, height: 503))], top: -1000),
                                         ShelfStrip.Slot(cards: [second], top: -600)])
        #expect(r[0][0].group?.id == .user(1) && r[2][0].group?.id == .user(1))
        #expect(r[1][0].group == nil)
        // One tab for both; the member order is the book's, not the lane's.
        #expect(r[0][0].hit == r[2][0].hit && r[0][0].group?.position == 1 && r[2][0].group?.position == 0)
        // Each comes out beside its own tab in the fan.
        #expect(abs(r[2][0].frame.midY - r[2][0].group!.member.midY) <= 1 || r[2][0].frame.minY == display.minY)
    }
}

@Suite("Shelf: one rule for tabs and their column places")
struct ShelfTabRuleTests {
    private let display = ScreenRect(x: -633, y: -1692, width: 3008, height: 1692)
    private let strip = ScreenRect(x: -617, y: -1646, width: 604, height: 1630)

    // "too wide" was decided per slot in the Core and per window in the app,
    // so the narrow cards of a too-wide stack came out at their column size.
    @Test func everyCardOfATooWideStackGoesBehindATabAtItsTabSize() {
        let wide = ShelfStrip.Card(minimum: ScreenSize(width: 900, height: 700))
        let narrow = ShelfStrip.Card(tabSize: ScreenSize(width: 800, height: 600))
        let r = ShelfStrip.place(strip: strip, side: .left, visible: display, canHide: true,
                                 slots: [ShelfStrip.Slot(cards: [narrow, wide], top: -1400)])
        #expect(r[0].allSatisfy { $0.isBehindTab })
        #expect(r[0][0].frame.size == ScreenSize(width: 800, height: 600))
        #expect(r[0][1].frame.size == ScreenSize(width: 900, height: 700))
    }

    @Test func theTabSizeIsTheSameInFocusModeAndOnTheMacBook() {
        let standard = TabLane.standardSize(macBookWidth: 1728)
        let focus = ShelfStrip.place(strip: strip, side: .left, visible: display, canHide: true, allBehindTabs: true,
                                     tabSize: standard, slots: [ShelfStrip.Slot(cards: [ShelfStrip.Card()], top: -1400)])
        #expect(focus[0][0].frame.size == standard)
        // A size given by hand while out wins everywhere.
        let own = ShelfStrip.place(strip: strip, side: .left, visible: display, canHide: true, allBehindTabs: true,
                                   tabSize: standard, slots: [ShelfStrip.Slot(cards: [ShelfStrip.Card(tabSize: ScreenSize(width: 700, height: 500))], top: -1400)])
        #expect(own[0][0].frame.size == ScreenSize(width: 700, height: 500))
    }

    // After focus mode every window must stand where it stood before, not around the
    // middle of the strip where the tab group was centred.
    @Test func focusModeOffPutsTheColumnBackWhereItStood() {
        var slots = [ShelfStrip.Slot(cards: [ShelfStrip.Card()], top: -1640),
                     ShelfStrip.Slot(cards: [ShelfStrip.Card()], top: -500)]
        func place(focus: Bool) -> [[ShelfPlacement]] {
            ShelfStrip.place(strip: strip, side: .left, visible: display, canHide: true,
                             allBehindTabs: focus, slots: slots, anchor: nil)
        }
        func keep(_ placed: [[ShelfPlacement]]) {
            for index in slots.indices {
                let kept = ShelfStrip.remembered(placed[index])
                // As the app keeps it: in the column, the tab order is forgotten.
                if let column = kept.columnTop { slots[index].top = column; slots[index].tabTop = nil }
                if let tab = kept.tabTop { slots[index].tabTop = tab }
            }
        }
        let before = place(focus: false)
        keep(before)
        #expect(before.map { $0[0].frame.minY } == [-1640, -500])
        // Focus on: the tabs are grouped in the lane, nowhere near those tops.
        let focused = place(focus: true)
        #expect(focused.allSatisfy { $0[0].isBehindTab })
        keep(focused)
        #expect(slots.map(\.top) == [-1640, -500])
        // Two layouts in focus mode keep the tab order and the column places.
        keep(place(focus: true))
        // Focus off: back at their places.
        let after = place(focus: false)
        #expect(after.map { $0[0].frame.minY } == [-1640, -500])
        #expect(focused[0][0].hit.minY < focused[1][0].hit.minY)   // tabs in column order
        keep(after)
        // Reordered in the column (B over A), focus on again: the tabs follow the new column
        // order, not the old tab order.
        slots[0].top = -500
        slots[1].top = -1640
        keep(place(focus: false))
        let again = place(focus: true)
        #expect(again[1][0].hit.minY < again[0][0].hit.minY)
    }
}

@Suite("Shelf: holding still to stack")
struct StackHoldTests {
    // SPEC §6 says ≤ 6 pt; the drag code used < 6.
    @Test func sixPointsAwayStillCounts() {
        let anchor = ScreenPoint(x: 100, y: 100)
        #expect(ShelfStrip.isHeldStill(ScreenPoint(x: 106, y: 100), since: anchor))
        #expect(ShelfStrip.isHeldStill(ScreenPoint(x: 100, y: 94), since: anchor))
        #expect(!ShelfStrip.isHeldStill(ScreenPoint(x: 105, y: 105), since: anchor))   // 7.07 pt
    }
}

@Suite("Leaving a strip at a layout")
struct ShelfLeavingTests {
    // The MacBook alone (16"), its virtual left strip (lane and gap, 64 pt wide).
    private let strip = ScreenRect(x: 0, y: 38, width: 64, height: 1079)
    // Device log 2026-11-05: Calendar, a member of a tab group, back where quitting left it.
    private let calendar = ScreenRect(x: 64, y: 317, width: 914, height: 518)

    private func leaving(_ bounds: ScreenRect?, onScreen: Bool = true, held: Bool = false, calm: Bool = true,
                         rejoined: Bool = false, newcomer: Bool = false) -> ShelfStrip.Leaving? {
        ShelfStrip.leaving(bounds: bounds, onScreen: onScreen, held: held, calm: calm, rejoined: rejoined, newcomer: newcomer,
                           strip: strip, side: .left, lastPlaced: calendar)
    }

    // Back from the record and not placed yet: the window server's view ("not on screen", fact
    // 131; bounds transformed for seconds, fact 166) never takes it off; only a window that is gone.
    @Test func aWindowBackFromTheRecordIsNotJudgedByTheWindowServer() {
        let transformed = ScreenRect(x: 1202, y: 630, width: 425, height: 319)
        #expect(leaving(calendar, onScreen: false, rejoined: true) == nil)
        #expect(leaving(transformed, rejoined: true) == nil)
        #expect(leaving(nil, rejoined: true) == .gone)
        // Any other column window: as before.
        #expect(leaving(calendar, onScreen: false) == .notOnScreen)
        #expect(leaving(transformed) == .movedOff)
        #expect(leaving(calendar) == nil)
        #expect(leaving(transformed, newcomer: true) == nil)
    }

    @Test func behindATabOrWhileThingsAreUnderWayOnlyAGoneWindowLeaves() {
        let far = ScreenRect(x: 1727, y: 1009, width: 1, height: 107)
        #expect(leaving(far, onScreen: false, held: true) == nil)
        #expect(leaving(nil, held: true) == .gone)
        #expect(leaving(far, onScreen: false, calm: false) == nil)
        #expect(leaving(nil, calm: false) == .gone)
    }

    // Its first layout reads its own frame: moved off its shelf since the record pass, it leaves;
    // where it stood (or its app did not answer), it stays and goes behind its tab.
    @Test func aWindowBackFromTheRecordLeavesOnlyByItsOwnFrame() {
        #expect(!ShelfStrip.rejoinedLeaves(ownFrame: calendar, rejoinedAt: calendar, strip: strip, side: .left))
        #expect(!ShelfStrip.rejoinedLeaves(ownFrame: nil, rejoinedAt: calendar, strip: strip, side: .left))
        let moved = ScreenRect(x: 400, y: 300, width: 914, height: 518)
        #expect(ShelfStrip.rejoinedLeaves(ownFrame: moved, rejoinedAt: calendar, strip: strip, side: .left))
    }
}
