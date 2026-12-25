import Testing
@testable import CenterFrameCore

@Suite("Dragging tabs: order and sliding aside")
struct TabReorderTests {
    // Four tabs of 100 with 6 between, then one of 60.
    private let rests = [
        ScreenRect(x: 0, y: 0, width: 48, height: 100),
        ScreenRect(x: 0, y: 106, width: 48, height: 100),
        ScreenRect(x: 0, y: 212, width: 48, height: 100),
        ScreenRect(x: 0, y: 318, width: 48, height: 60),
    ]

    private func noOverlap(_ plan: TabDrag.Plan) -> Bool {
        let placed = zip(plan.tops, rests).map { ScreenRect(x: 0, y: $0, width: 48, height: $1.height) }.sorted { $0.minY < $1.minY }
        return zip(placed, placed.dropFirst()).allSatisfy { $0.0.maxY <= $0.1.minY }
    }

    @Test func staysPutUntilTheCentrePassesTheNeighboursMiddle() {
        let near = TabDrag.reorder(rests: rests, dragged: 1, draggedMidY: 156 + 40)   // 196 < 262 (middle of tab 2)
        #expect(!near.changed && near.order == [0, 1, 2, 3] && near.tops == rests.map(\.minY))
        let up = TabDrag.reorder(rests: rests, dragged: 1, draggedMidY: 60)           // above tab 0's middle (50)? 60 > 50
        #expect(!up.changed)
    }

    @Test func swapsOnceTheCentrePassesTheMiddleDown() {
        let plan = TabDrag.reorder(rests: rests, dragged: 1, draggedMidY: 263)
        #expect(plan.changed && plan.order == [0, 2, 1, 3])
        #expect(plan.tops[2] == rests[1].minY)                       // the neighbour slid up into its place
        #expect(plan.tops[1] == rests[2].maxY - rests[1].height)     // it takes the far end
        #expect(noOverlap(plan))
    }

    @Test func swapsUpAndMovesSeveralNeighbours() {
        let plan = TabDrag.reorder(rests: rests, dragged: 3, draggedMidY: 40)
        #expect(plan.order == [3, 0, 1, 2])
        #expect(plan.tops[3] == rests[0].minY)
        #expect(plan.tops[2] == rests[3].maxY - rests[2].height)     // the nearest one moves down first
        #expect(plan.tops[1] + 100 + TabLane.tabGap == plan.tops[2])
        #expect(noOverlap(plan))
    }

    @Test func draggedPastTheEndGoesLastAndNeverOverlaps() {
        let plan = TabDrag.reorder(rests: rests, dragged: 0, draggedMidY: 5000)
        #expect(plan.order == [1, 2, 3, 0] && noOverlap(plan))
        let top = TabDrag.reorder(rests: rests, dragged: 2, draggedMidY: -5000)
        #expect(top.order == [2, 0, 1, 3] && noOverlap(top))
    }

    @Test func aTabAloneHasNothingToSwap() {
        let one = TabDrag.reorder(rests: [rests[0]], dragged: 0, draggedMidY: 300)
        #expect(!one.changed && one.order == [0])
    }

    @Test func orderValuesOfASlotAreStrictlyIncreasingAndStayBelowTheNextSlot() {
        let a = (0..<3).map { ShelfStrip.orderValue(top: 100, index: $0) }
        #expect(a == a.sorted() && Set(a).count == 3)
        #expect(a.last! < ShelfStrip.orderValue(top: 101, index: 0))
    }
}

@Suite("Tearing a tab out")
struct TabTearOutTests {
    private let mac = Fixtures.builtIn14

    @Test func tearOutNeedsMoreThanSixtyPointsAwayFromTheEdge() {
        #expect(!TabDrag.isTearOut(startX: 20, currentX: 70, side: .left))      // 50 pt
        #expect(TabDrag.isTearOut(startX: 20, currentX: 81, side: .left))       // 61 pt
        #expect(!TabDrag.isTearOut(startX: 20, currentX: -100, side: .left))    // toward the edge
        #expect(TabDrag.isTearOut(startX: 1000, currentX: 930, side: .right))
        #expect(!TabDrag.isTearOut(startX: 1000, currentX: 1100, side: .right))
    }

    @Test func tearOutLandsAtTheDropPointClampedInside() {
        let visible = mac.visibleFrame
        let size = ScreenSize(width: 800, height: 600)
        let easy = TabDrag.tearOutRect(drop: ScreenPoint(x: 300, y: 200), size: size, visible: visible)
        #expect(easy == ScreenRect(x: 300, y: 200, width: 800, height: 600))
        // Dropped near the right/bottom edge: moved in, size kept.
        let edge = TabDrag.tearOutRect(drop: ScreenPoint(x: 1400, y: 900), size: size, visible: visible)
        #expect(edge.size == size)
        #expect(edge.maxX == visible.maxX && edge.maxY == visible.maxY)
        // Above the menu bar: moved down into the usable area.
        let high = TabDrag.tearOutRect(drop: ScreenPoint(x: 300, y: 0), size: size, visible: visible)
        #expect(high.minY == visible.minY)
        // Larger than the display: shrunk to fit.
        let huge = TabDrag.tearOutRect(drop: ScreenPoint(x: 100, y: 100), size: ScreenSize(width: 3000, height: 2000), visible: visible)
        #expect(huge == visible)
    }

    // An app that keeps 900 × 700 grew past the bottom-right edge it was dropped near.
    @Test func tearOutCountsTheAppMinimum() {
        let visible = mac.visibleFrame
        let rect = TabDrag.tearOutRect(drop: ScreenPoint(x: 1400, y: 900), size: ScreenSize(width: 800, height: 600),
                                       minimum: ScreenSize(width: 900, height: 700), visible: visible)
        #expect(rect.size == ScreenSize(width: 900, height: 700))
        #expect(rect.maxX == visible.maxX && rect.maxY == visible.maxY)
    }
}

