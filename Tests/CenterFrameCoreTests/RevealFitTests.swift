import Testing
@testable import CenterFrameCore

@Suite("Reveal fit")
struct RevealFitTests {
    // A window dropped at 1200 × 750 and shown at the standard 691 × 518 looked squeezed.
    @Test func aPictureOfOtherProportionsDistorts() {
        #expect(RevealFit.distorts(ScreenSize(width: 1200, height: 750), shownAt: ScreenSize(width: 691, height: 518)))
        #expect(!RevealFit.distorts(ScreenSize(width: 1200, height: 750), shownAt: ScreenSize(width: 1200, height: 750)))
        #expect(!RevealFit.distorts(ScreenSize(width: 1200, height: 750), shownAt: ScreenSize(width: 600, height: 375)))
        #expect(RevealFit.distorts(ScreenSize(width: 0, height: 750), shownAt: ScreenSize(width: 600, height: 375)))
    }

    func size(_ w: Double, _ h: Double) -> ScreenSize { ScreenSize(width: w, height: h) }
    let standard = ScreenSize(width: 691, height: 518)
    let visible = ScreenRect(x: 0, y: 38, width: 3008, height: 1654)

    @Test func floorsCombinePerAxis() {
        #expect(RevealFit.floor(nil, nil) == nil)
        #expect(RevealFit.floor(size(900, 0), nil) == size(900, 0))
        #expect(RevealFit.floor(nil, size(800, 600)) == size(800, 600))
        #expect(RevealFit.floor(size(900, 400), size(800, 600)) == size(900, 600))
    }

    @Test func theAppsOwnSizeWinsOnlyWhereItIsLarger() {
        // Calendar: asked 691 × 518 in the corner, it keeps 900 wide.
        #expect(RevealFit.outSize(asked: standard, read: size(900, 518)) == size(900, 518))
        // Spotify: larger on both axes.
        #expect(RevealFit.outSize(asked: standard, read: size(800, 600)) == size(800, 600))
        // Still growing (an animated resize) or a hair smaller: the asked size.
        #expect(RevealFit.outSize(asked: standard, read: size(300, 200)) == standard)
        #expect(RevealFit.outSize(asked: standard, read: size(691.5, 517.6)) == standard)
        #expect(RevealFit.outSize(asked: standard, read: nil) == standard)
    }

    @Test func aLargerLandingIsLearned() {
        #expect(RevealFit.learned(asked: standard, landed: size(900, 518), known: nil) == size(900, 0))
        #expect(RevealFit.learned(asked: standard, landed: size(800, 600), known: nil) == size(800, 600))
        // Landing as asked teaches nothing new.
        #expect(RevealFit.learned(asked: standard, landed: standard, known: nil) == nil)
        #expect(RevealFit.learned(asked: size(900, 518), landed: size(900, 518), known: size(900, 0)) == size(900, 0))
    }

    @Test func aSmallerLandingLowersAWrongFloor() {
        // Asked at the floor of 900, the app took 700: the floor was wrong.
        #expect(RevealFit.learned(asked: size(900, 518), landed: size(700, 518), known: size(900, 0)) == size(700, 0))
    }

    @Test func aParkedOrHalfwayReadTeachesNothing() {
        let known = size(900, 0)
        // A window parked shrunk by an older build (its app's minimum, or 1 × 1 asked).
        #expect(RevealFit.learned(asked: standard, landed: size(87, 33), known: known) == known)
        #expect(RevealFit.learned(asked: standard, landed: size(1, 1), known: nil) == nil)
        // Less than half what was asked on one axis: a frame read mid-move.
        #expect(RevealFit.learned(asked: size(900, 518), landed: size(900, 200), known: known) == known)
        // A real smaller landing still lowers a wrong floor.
        #expect(RevealFit.learned(asked: size(900, 518), landed: size(700, 518), known: known) == size(700, 0))
    }

    @Test func growingKeepsTheEdgeBesideTheLaneAndTheMiddle() {
        let left = ScreenRect(x: 70, y: 400, width: 691, height: 518)
        let grown = RevealFit.grown(left, to: size(900, 600), side: .left, visible: visible)
        #expect(grown == ScreenRect(x: 70, y: 359, width: 900, height: 600))
        // A right lane: the right edge stays.
        let right = ScreenRect(x: 2000, y: 400, width: 691, height: 518)
        let fromRight = RevealFit.grown(right, to: size(900, 518), side: .right, visible: visible)
        #expect(fromRight.maxX == right.maxX)
        #expect(fromRight.width == 900)
        #expect(fromRight.minY == right.minY)
    }

    @Test func grownLandsWhereTheNextLayoutPutsIt() {
        // A tab near the bottom: the standard rect was pushed up inside the usable area; grown
        // around the tab's middle it matches what the layout computes once it knows the size.
        let lane = ScreenRect(x: 6, y: 38, width: 48, height: 1654)
        let tab = ScreenRect(x: 6, y: 1500, width: 48, height: 140)
        let standard = TabLane.reveal(tab: tab, size: self.standard, lane: lane, side: .left, visible: visible)
        let known = TabLane.reveal(tab: tab, size: size(900, 600), lane: lane, side: .left, visible: visible)
        #expect(RevealFit.grown(standard, to: size(900, 600), side: .left, visible: visible, middle: tab.midY) == known)
        let rightLane = ScreenRect(x: 2954, y: 38, width: 48, height: 1654)
        let rightTab = ScreenRect(x: 2954, y: 300, width: 48, height: 140)
        let fromRight = TabLane.reveal(tab: rightTab, size: self.standard, lane: rightLane, side: .right, visible: visible)
        #expect(RevealFit.grown(fromRight, to: size(900, 518), side: .right, visible: visible, middle: rightTab.midY)
                == TabLane.reveal(tab: rightTab, size: size(900, 518), lane: rightLane, side: .right, visible: visible))
    }

    @Test func growingNeverShrinksAndStaysInside() {
        let target = ScreenRect(x: 70, y: 400, width: 691, height: 518)
        #expect(RevealFit.grown(target, to: size(500, 300), side: .left, visible: visible) == target)
        // Taller than the usable area: cut to it, inside it.
        let tall = RevealFit.grown(target, to: size(700, 5000), side: .left, visible: visible)
        #expect(tall.height == visible.height)
        #expect(tall.minY == visible.minY)
    }

    @Test func theLayoutComesOutAtTheLearnedSize() {
        // A window behind its tab with an out minimum comes out at that size, but stays in the
        // column when the column minimum (not the out minimum) fits the strip.
        let strip = ScreenRect(x: 16, y: 38, width: 604, height: 1630)
        let card = ShelfStrip.Card(outMinimum: size(900, 600))
        let behind = ShelfStrip.place(strip: strip, side: .left, visible: visible, canHide: true, allBehindTabs: true,
                                      slots: [ShelfStrip.Slot(cards: [card], top: nil)])
        #expect(behind[0][0].isBehindTab)
        #expect(behind[0][0].frame.size == size(900, 600))
        let column = ShelfStrip.place(strip: strip, side: .left, visible: visible, canHide: true,
                                      slots: [ShelfStrip.Slot(cards: [card], top: nil)])
        #expect(!column[0][0].isBehindTab)
    }
}
