import Testing
@testable import CenterFrameCore

@Suite("Shelf beside the tab lane")
struct ShelfAreaTests {
    private let display = ScreenRect(x: -633, y: -1692, width: 3008, height: 1692)
    private let strip = ScreenRect(x: -625, y: -1646, width: 624, height: 1630)
    private let right = ScreenRect(x: 1743, y: -1646, width: 624, height: 1630)
    private let wide = ShelfStrip.Card(minimum: ScreenSize(width: 680, height: 503))

    private func place(_ slots: [ShelfStrip.Slot], side: ShelfSide = .left, anchor: Int? = nil) -> [[ShelfPlacement]] {
        ShelfStrip.place(strip: side == .left ? strip : right, side: side, visible: display, canHide: true, slots: slots, anchor: anchor)
    }

    @Test(arguments: ShelfSide.allCases)
    func windowsAndTabsNeverShareAPlace(side: ShelfSide) throws {
        let strip = side == .left ? self.strip : right
        let area = try #require(TabLane.shelfArea(strip: strip, side: side, display: display))
        let lane = TabLane.lane(strip: strip, side: side, display: display)
        #expect(area.height == strip.height)
        #expect(area.intersection(lane) == nil)
        let r = place((0..<4).map { ShelfStrip.Slot(cards: [ShelfStrip.Card()], top: -1600 + Double($0) * 300) } + [ShelfStrip.Slot(cards: [wide], top: -800)], side: side)
        for card in r.prefix(4).map({ $0[0] }) {
            #expect(!card.isBehindTab && !ShelfStrip.sticksOut(card.frame, strip: area))
        }
        #expect(r[4][0].isBehindTab && lane.insetBy(dx: -1, dy: -1).contains(r[4][0].hit.center))
        // The tab stands in the middle of the edge, where the drop box was.
        #expect(abs(r[4][0].hit.midY - strip.midY) < 1)
    }

    @Test func aWindowMayStandInTheMiddle() {
        let r = place([ShelfStrip.Slot(cards: [ShelfStrip.Card()], top: -1000)])
        #expect(!r[0][0].isBehindTab && r[0][0].frame.minY == -1000)
    }

    @Test func aTallWindowUsesTheWholeHeight() {
        let tall = ShelfStrip.Card(minimum: ScreenSize(width: 300, height: 1500))
        #expect(!place([ShelfStrip.Slot(cards: [tall], top: -1646)])[0][0].isBehindTab)
        let taller = ShelfStrip.Card(minimum: ScreenSize(width: 300, height: 1700))
        #expect(place([ShelfStrip.Slot(cards: [taller], top: -1646)])[0][0].isBehindTab)
    }

    @Test func whenTheShelfIsFullTheDroppedWindowStays() {
        let big = ShelfStrip.Card(minimum: ScreenSize(width: 300, height: 700))
        let r = place(Array(repeating: ShelfStrip.Slot(cards: [big], top: -1000), count: 3), anchor: 2)
        #expect(r.map { $0[0].isBehindTab } == [false, true, false])
    }

    @Test func aHandWidthIsCappedToTheShelf() throws {
        let area = try #require(TabLane.shelfArea(strip: strip, side: .left, display: display))
        let card = ShelfStrip.Card(shelfSize: ScreenSize(width: 1500, height: 300))
        #expect(place([ShelfStrip.Slot(cards: [card], top: -1600)])[0][0].frame.width == area.width)
    }

    @Test func aNarrowSideHoldsOnlyTabs() {
        let narrow = ScreenRect(x: -625, y: -1646, width: 200, height: 1630)
        #expect(TabLane.shelfArea(strip: narrow, side: .left, display: display) == nil)
        let r = ShelfStrip.place(strip: narrow, side: .left, visible: display, canHide: true, slots: [ShelfStrip.Slot(cards: [ShelfStrip.Card()], top: nil)])
        #expect(r[0][0].isBehindTab)
    }

    @Test func dropBoxesStandAtBothEdgesOfAMonitor() {
        let monitor = Fixtures.monitor27()
        let left = TabsOnly.dropBox(display: monitor, side: .left), right = TabsOnly.dropBox(display: monitor, side: .right)
        #expect(left.minX - monitor.frame.minX == monitor.frame.maxX - right.maxX)
        #expect(TabsOnly.isOverDropBox(ScreenPoint(x: monitor.frame.maxX - 1, y: right.midY), display: monitor, side: .right))
        #expect(!TabsOnly.isOverDropBox(right.center, display: monitor, side: .left))
        #expect(!TabsOnly.isOverDropBox(ScreenPoint(x: right.minX - 40, y: right.midY), display: monitor, side: .right))
    }
}
