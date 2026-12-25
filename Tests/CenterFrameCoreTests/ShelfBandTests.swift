import Testing
@testable import CenterFrameCore

@Suite("Shelf: tab band and shelf parts")
struct ShelfBandTests {
    private let display = ScreenRect(x: -633, y: -1692, width: 3008, height: 1692)
    private let strip = ScreenRect(x: -617, y: -1646, width: 604, height: 1630)
    private let wide = ShelfStrip.Card(minimum: ScreenSize(width: 680, height: 503))

    private func place(_ slots: [ShelfStrip.Slot]) -> [[ShelfPlacement]] {
        ShelfStrip.place(strip: strip, side: .left, visible: display, canHide: true, slots: slots, anchor: nil)
    }

    @Test func shelfWindowsNeverEnterTheTabBand() {
        let band = TabLane.tabBand(strip: strip, allBehindTabs: false)
        let slots = (0..<5).map { ShelfStrip.Slot(cards: [ShelfStrip.Card()], top: -1100 + Double($0) * 120) } + [ShelfStrip.Slot(cards: [wide], top: -800)]
        let r = place(slots)
        for card in r.prefix(5).map({ $0[0] }) where !card.isBehindTab {
            #expect(card.frame.maxY <= band.minY || card.frame.minY >= band.maxY)
        }
        // The tab of the wide one stands in the band.
        #expect(r[5][0].hit.minY >= band.minY - 1 && r[5][0].hit.maxY <= band.maxY + 1)
    }

    @Test func aWindowDroppedLowGoesToTheBottomPart() {
        let band = TabLane.tabBand(strip: strip, allBehindTabs: false)
        let r = place([ShelfStrip.Slot(cards: [ShelfStrip.Card()], top: -300)])
        #expect(!r[0][0].isBehindTab && r[0][0].frame.minY >= band.maxY && r[0][0].frame.maxY <= strip.maxY)
        let high = place([ShelfStrip.Slot(cards: [ShelfStrip.Card()], top: -1600)])
        #expect(high[0][0].frame.maxY <= band.minY)
    }

    @Test func aWindowTooTallForEitherPartGoesBehindATab() {
        let tall = ShelfStrip.Card(minimum: ScreenSize(width: 300, height: 700))
        let r = place([ShelfStrip.Slot(cards: [tall], top: -1646)])
        #expect(r[0][0].isBehindTab)
    }

    @Test func aHandWidthIsCappedToTheStrip() {
        let card = ShelfStrip.Card(shelfSize: ScreenSize(width: 1500, height: 300))
        let r = place([ShelfStrip.Slot(cards: [card], top: -1600)])
        #expect(r[0][0].frame.width == 604)
    }

    @Test func focusModeUsesTheWholeStripForTabs() {
        let slots = (0..<8).map { _ in ShelfStrip.Slot(cards: [ShelfStrip.Card()], top: nil) }
        let r = ShelfStrip.place(strip: strip, side: .left, visible: display, canHide: true, allBehindTabs: true, slots: slots)
        #expect(r.allSatisfy { $0[0].isBehindTab })
        #expect(TabLane.tabBand(strip: strip, allBehindTabs: true) == strip)
        // Eight tabs at the minimum height (8 × 72 + 7 × 6) fit the strip, but not a third of it.
        #expect(r.allSatisfy { $0[0].group == nil })
    }
}
