import Testing
@testable import CenterFrameCore

@Suite("Pinned windows: one below the other in their lane")
struct PinnedStackTests {
    private let area = 40.0...940.0
    private func item(_ height: Double, _ top: Double) -> PinnedStack.Item { PinnedStack.Item(height: height, top: top) }

    @Test func windowsThatDoNotTouchStayWhereTheyAre() {
        #expect(PinnedStack.arrange([item(300, 100), item(300, 500)], in: area) == [100, 500])
    }

    @Test func theAnchorStaysAndTheOtherMovesAsideJustEnough() {
        // B (the anchor) wished over A's lower half: A moves up, 8 pt above B.
        #expect(PinnedStack.arrange([item(300, 100), item(300, 500)], in: area, anchor: 1) == [100, 500])
        #expect(PinnedStack.arrange([item(300, 300), item(300, 500)], in: area, anchor: 1) == [192, 500])
        // No room above: A stays at the top edge and B is held just below it.
        #expect(PinnedStack.arrange([item(300, 100), item(300, 300)], in: area, anchor: 1) == [40, 348])
    }

    @Test func draggingIntoAnotherWindowPushesItUntilTheEdgeThenStops() {
        // A (anchor, dragged) pulled down onto B: B is pushed down along.
        #expect(PinnedStack.arrange([item(300, 300), item(300, 500)], in: area, anchor: 0) == [300, 608])
        // Pulled further: B reaches the bottom edge, and A stops right above it.
        #expect(PinnedStack.arrange([item(300, 700), item(300, 800)], in: area, anchor: 0) == [332, 640])
        // Pulled past the top: A stays at the edge.
        #expect(PinnedStack.arrange([item(300, -200), item(300, 500)], in: area, anchor: 0) == [40, 500])
    }

    @Test func tooManyDoNotFit() {
        #expect(PinnedStack.arrange([item(500, 40), item(500, 600)], in: area) == nil)
        #expect(PinnedStack.arrange([item(446, 40), item(446, 600)], in: area) == [40, 494])
    }

    @Test func whenRoomRunsOutTheGapsGoFirstThenTheOldest() {
        // 900 pt: two of 450 only fit touching.
        let touching = PinnedStack.keep([item(450, 40), item(450, 600)], ages: [0, 1], in: area)
        #expect(touching.dropped.isEmpty && touching.tops == [0: 40, 1: 490] && touching.squeezed)
        #expect(!PinnedStack.keep([item(300, 40), item(300, 600)], ages: [0, 1], in: area).squeezed)
        // Three of 400: the oldest goes back behind its tab, never the anchor.
        let three = PinnedStack.keep([item(400, 40), item(400, 300), item(400, 600)], ages: [5, 1, 3], in: area, anchor: 1)
        #expect(three.dropped == [2])
        #expect(three.tops[0] != nil && three.tops[1] != nil)
    }

    @Test func aFixedRangeIsNeverCrossed() {
        // A mirror's window stands at 400…600: one window above it, one below.
        let tops = PinnedStack.arrange([item(200, 300), item(200, 500)], in: area, fixed: [400...600], anchor: nil)
        #expect(tops == [192, 608])
        // No room above it for this one: it does not fit.
        #expect(PinnedStack.arrange([item(400, 100)], in: area, fixed: [300...600]) == nil)
    }

    // Review 2026-11-05: a pinned window taller than the area (or with no room beside a mirror's
    // window) went back behind its tab right after the user resized it.
    @Test func theAnchorIsNeverSentBack() {
        let alone = PinnedStack.keep([item(950, 0)], ages: [0], in: area, anchor: 0)
        #expect(alone.dropped.isEmpty && alone.tops == [0: 40])
        let besideMirror = PinnedStack.keep([item(600, 300)], ages: [0], in: area, fixed: [400...500], anchor: 0)
        #expect(besideMirror.dropped.isEmpty && besideMirror.tops == [0: 300] && besideMirror.squeezed)
        // The older one goes, even when the anchor is older still.
        let two = PinnedStack.keep([item(700, 40), item(700, 200)], ages: [0, 1], in: area, anchor: 0)
        #expect(two.dropped == [1] && two.tops[0] == 40)
        // Without an anchor the newest stays.
        #expect(PinnedStack.keep([item(700, 40), item(700, 200)], ages: [0, 1], in: area).dropped == [0])
    }

    // Review 2026-11-05: dragged across a mirror's window, a pinned window jumped to its other side.
    @Test func aDraggedWindowStopsAtAFixedRange() {
        let mirror = [400.0...600.0]
        // Pulled down past the mirror's window from above it: it stops 8 pt above it.
        #expect(PinnedStack.arrange([PinnedStack.Item(height: 200, top: 650, from: 100)], in: area, fixed: mirror, anchor: 0) == [192])
        // A window it pushes stops there too, and so does the dragged one above it.
        let pushed = PinnedStack.arrange([PinnedStack.Item(height: 150, top: 200, from: 50), PinnedStack.Item(height: 100, top: 280, from: 280)],
                                         in: area, fixed: mirror, anchor: 0)
        #expect(pushed == [134, 292])
        // Not dragged: the side its wished middle lies on.
        #expect(PinnedStack.arrange([item(200, 650)], in: area, fixed: mirror, anchor: 0) == [650])
    }

    @Test func aHoveredWindowOnlyComesOutInAGap() {
        let occupied = [100.0...400.0]
        // Its tab's middle below the pinned window: moved down inside the gap.
        #expect(PinnedStack.inGap(height: 300, top: 350, occupied: occupied, in: area) == 408)
        // Its middle over the pinned window: no preview.
        #expect(PinnedStack.inGap(height: 300, top: 150, occupied: occupied, in: area) == nil)
        // The gap below is too small.
        #expect(PinnedStack.inGap(height: 600, top: 500, occupied: occupied, in: area) == nil)
    }

    @Test func aPinnedTabIsCentredOnItsWindowInsideTheLane() {
        let lane = ScreenRect(x: 6, y: 40, width: 48, height: 900)
        let tab = PinnedStack.tab(centredOn: ScreenRect(x: 64, y: 300, width: 400, height: 300), height: 104, lane: lane)
        #expect(tab.midY == 450 && tab.minX == 6)
        let low = PinnedStack.tab(centredOn: ScreenRect(x: 64, y: 900, width: 400, height: 20), height: 105, lane: lane)
        #expect(low.maxY == lane.maxY)
    }

    @Test func pastTheLimitTheTabGivesOnlyALittle() {
        let range = 100.0...500.0
        #expect(TabDrag.rubberBand(300, within: range) == 300)
        let little = TabDrag.rubberBand(520, within: range) - 500, more = TabDrag.rubberBand(600, within: range) - 500
        #expect(little > 0 && little < 20 && more > little)
        #expect(TabDrag.rubberBand(100_000, within: range) < 500 + TabDrag.pinnedGive)
    }
}

@Suite("Pinned windows in the shelf layout")
struct PinnedLayoutTests {
    private let visible = ScreenRect(x: 0, y: 40, width: 1512, height: 900)
    private var strip: ScreenRect { ScreenRect(x: 0, y: 40, width: TabsOnly.stripWidth, height: 900) }
    private let size = ScreenSize(width: 400, height: 300)

    private func card(pin: ShelfStrip.Pin? = nil, hovered: Bool = false) -> ShelfStrip.Slot {
        ShelfStrip.Slot(cards: [ShelfStrip.Card(tabSize: size, pin: pin, hovered: hovered)], tabTop: nil)
    }
    private func layout(_ slots: [ShelfStrip.Slot]) -> ShelfStrip.Placed {
        ShelfStrip.layout(strip: strip, side: .left, visible: visible, canHide: true, allBehindTabs: true, slots: slots)
    }

    @Test func pinnedWindowsDoNotOverlapAndTheirTabsAreCentredOnThem() {
        let placed = layout([card(pin: .init(top: 100, age: 0)), card(pin: .init(top: 400, age: 1, isAnchor: true)), card()])
        let a = placed.placements[0][0], b = placed.placements[1][0], c = placed.placements[2][0]
        #expect(b.frame.minY == 400 && a.frame.maxY + PinnedStack.gap <= b.frame.minY)
        #expect(abs(a.hit.midY - a.frame.midY) <= 1 && abs(b.hit.midY - b.frame.midY) <= 1)
        // The other tab stands clear of the pinned tabs.
        #expect(!c.hit.overlaps(a.hit) && !c.hit.overlaps(b.hit))
        #expect(placed.unpinned.isEmpty && placed.hoverFits)
    }

    /// Maintainer, 2026-11-12: the top tab's window snapped down when pinned. A MacBook-like display
    /// (usable area below the menu bar); six tabs, the topmost one's window comes out clamped at the top.
    @Test func aWindowHoveredOutOfTheTopTabStandsWhereItStaysWhenPinned() {
        let visible = ScreenRect(x: 0, y: 33, width: 1728, height: 1084)
        let strip = ScreenRect(x: 0, y: 33, width: TabsOnly.stripWidth, height: 1084)
        let big = ScreenSize(width: 861, height: 540)
        func place(topCard: ShelfStrip.Card) -> ScreenRect {
            let others = (1..<6).map { _ in ShelfStrip.Slot(cards: [ShelfStrip.Card(tabSize: big)], tabTop: nil) }
            let slots = [ShelfStrip.Slot(cards: [topCard], tabTop: 0)] + others
            return ShelfStrip.layout(strip: strip, side: .left, visible: visible, canHide: true, allBehindTabs: true, slots: slots).placements[0][0].frame
        }
        let hovered = place(topCard: ShelfStrip.Card(tabSize: big, hovered: true))
        let pinned = place(topCard: ShelfStrip.Card(tabSize: big, pin: .init(top: hovered.minY, isAnchor: true)))
        #expect(pinned.minY == hovered.minY)
        #expect(hovered.minY == visible.minY + LayoutEngine.gap)
    }

    @Test func aPinnedWindowStopsEightPointsFromTheUsableAreasEdges() {
        let low = layout([card(pin: .init(top: 5000, isAnchor: true))]).placements[0][0].frame
        #expect(low.maxY == visible.maxY - LayoutEngine.gap)
        let high = layout([card(pin: .init(top: -5000, isAnchor: true))]).placements[0][0].frame
        #expect(high.minY == visible.minY + LayoutEngine.gap)
    }

    private func pinned(_ heights: [Double], minimumHeight: Double? = nil, from: Bool = false) -> [ShelfStrip.Slot] {
        heights.enumerated().map { index, height in
            ShelfStrip.Slot(cards: [ShelfStrip.Card(minimum: minimumHeight.map { ScreenSize(width: 100, height: $0) },
                                                    tabSize: ScreenSize(width: 400, height: height),
                                                    pin: .init(top: 100 + Double(index) * 50, age: index, isAnchor: index == heights.count - 1,
                                                               from: from ? 100 + Double(index) * 50 : nil))])
        }
    }

    @Test func twoPinsThatDoNotFitShrinkTogether() {
        // Two windows of 600 pt in 884 pt: both shrink by the same factor, nothing is sent back.
        let placed = layout(pinned([600, 600]))
        let a = placed.placements[0][0].frame, b = placed.placements[1][0].frame
        #expect(placed.unpinned.isEmpty && !placed.squeezed && placed.fitScaled.count == 2)
        #expect(a.height == b.height && a.height < 600 && a.height >= 300)
        #expect(a.maxY + PinnedStack.gap <= b.minY || b.maxY + PinnedStack.gap <= a.minY)
        #expect(a.minY >= visible.minY + 8 && b.maxY <= visible.maxY - 8 || a.maxY <= visible.maxY - 8 && b.minY >= visible.minY + 8)
        // The width follows in the same ratio.
        #expect(abs(a.width - 400 * a.height / 600) <= 1)
    }

    @Test func aWindowAtItsFloorStopsShrinking() {
        // The first keeps at least 500 pt (its app's minimum); the other shrinks further to make room.
        var slots = pinned([600, 600])
        slots[0].cards[0].minimum = ScreenSize(width: 100, height: 500)
        let placed = layout(slots)
        #expect(placed.placements[0][0].frame.height == 500)
        #expect(placed.placements[1][0].frame.height < 500 && placed.placements[1][0].frame.height >= 300)
        #expect(placed.unpinned.isEmpty)
    }

    @Test func whenEvenTheFloorsDoNotFitThePinIsRefused() {
        // Both keep at least 500 pt: 1008 pt do not fit 884; the older goes back (never the anchor).
        let placed = layout(pinned([600, 600], minimumHeight: 500))
        #expect(placed.unpinned == [ShelfStrip.CardIndex(slot: 0, card: 0)])
    }

    @Test func roomComingBackGrowsThemBack() {
        #expect(layout(pinned([600, 600])).fitScaled.count == 2)
        // One goes away (or the area grows): the other is at its own size again; nothing was kept.
        let alone = layout(pinned([600]))
        #expect(alone.fitScaled.isEmpty && alone.placements[0][0].frame.height == 600)
        let roomy = ShelfStrip.layout(strip: strip, side: .left, visible: ScreenRect(x: 0, y: 40, width: 1512, height: 1400), canHide: true,
                                      allBehindTabs: true, slots: pinned([600, 600]))
        #expect(roomy.fitScaled.isEmpty && roomy.placements.allSatisfy { $0[0].frame.height == 600 })
    }

    @Test func aDragKeepsTheSizes() {
        // During a drag (`from`) nothing is scaled again: windows already at 430 stay at 430.
        let hands: [ShelfStrip.Slot] = [0.0, 1.0].map { index -> ShelfStrip.Slot in
            let top: Double = 60 + index * 440
            let hand = ScreenRect(x: 60, y: top, width: 290, height: 430)
            let pin = ShelfStrip.Pin(top: top, hand: hand, age: Int(index), isAnchor: index == 1, from: top)
            return ShelfStrip.Slot(cards: [ShelfStrip.Card(tabSize: ScreenSize(width: 400, height: 600), pin: pin)])
        }
        let placed = layout(hands)
        #expect(placed.fitScaled.isEmpty && placed.placements.allSatisfy { $0[0].frame.height == 430 })
    }

    @Test func fitScaleSharesTheRoomAndRespectsTheFloors() {
        #expect(PinnedStack.fitScale(heights: [300, 300], floors: [150, 150], room: 700, gap: 8) == [300, 300])
        let both = PinnedStack.fitScale(heights: [600, 600], floors: [300, 300], room: 876 + 8, gap: 8)!
        #expect(both[0] == both[1] && both[0] <= 438 && both[0] >= 437)
        let stuck = PinnedStack.fitScale(heights: [600, 600], floors: [500, 300], room: 884, gap: 8)!
        #expect(stuck[0] == 500 && stuck[1] <= 376)
        #expect(PinnedStack.fitScale(heights: [600, 600], floors: [500, 500], room: 884, gap: 8) == nil)
    }

    @Test func aPinnedWindowSizedPastTheUsableAreaStaysPinnedInsideIt() {
        // Its bottom edge dragged under the Dock: 1000 pt in a 900 pt area (a pinned window keeps 8 pt from the edges).
        let hand = ScreenRect(x: 60, y: 40, width: 500, height: 1000)
        let slots = [ShelfStrip.Slot(cards: [ShelfStrip.Card(tabSize: hand.size, pin: .init(top: 40, hand: hand, isAnchor: true))])]
        let placed = layout(slots)
        #expect(placed.unpinned.isEmpty)
        #expect(placed.placements[0][0].frame == ScreenRect(x: 60, y: 48, width: 500, height: 884))
    }

    @Test func pinsThatFitOnlyTouchingAreSqueezed() {
        let big = ScreenSize(width: 400, height: 440)
        let slots = [0, 1].map { age in ShelfStrip.Slot(cards: [ShelfStrip.Card(tabSize: big, pin: .init(top: 48 + Double(age) * 440, age: age))]) }
        let placed = layout(slots)
        #expect(placed.unpinned.isEmpty && placed.squeezed)
        #expect(!layout([card(pin: .init(top: 40)), card(pin: .init(top: 500, age: 1))]).squeezed)
    }

    @Test func aHoverOverAPinnedWindowDoesNotFit() {
        // The pinned window fills most of the lane; the hovered one has no gap to come out in.
        let tall = ShelfStrip.Slot(cards: [ShelfStrip.Card(tabSize: ScreenSize(width: 400, height: 700), pin: .init(top: 100))])
        #expect(!layout([tall, card(hovered: true)]).hoverFits)
        #expect(layout([card(pin: .init(top: 40)), card(hovered: true)]).hoverFits)
    }
}
