import Testing
@testable import CenterFrameCore

@Suite("Snapping")
struct SnappingTests {
    let zones = try! LayoutEngine.layout(profile: MonitorProfile(), display: Fixtures.monitor27(), builtIn: Fixtures.reference14).get().zones

    @Test func zoneUnderCursor() {
        #expect(Snapping.zone(at: ScreenPoint(x: 2792, y: 700), in: zones)?.id == .center)
        #expect(Snapping.zone(at: ScreenPoint(x: 1600, y: 700), in: zones)?.id == .left)
        #expect(Snapping.zone(at: ScreenPoint(x: 4000, y: 100), in: zones)?.id == .right)
    }

    @Test func gapsAreNotZones() {
        // Between left zone (ends 2028) and frame (starts 2036).
        #expect(Snapping.zone(at: ScreenPoint(x: 2030, y: 700), in: zones) == nil)
        // Above the frame (starts at 260.5) but between side zones.
        #expect(Snapping.zone(at: ScreenPoint(x: 2792, y: 100), in: zones) == nil)
    }

    @Test func constrainedWindowIsCenteredInZone() {
        let zone = ScreenRect(x: 100, y: 100, width: 1000, height: 800)
        let bounds = ScreenRect(x: 0, y: 0, width: 2000, height: 2000)
        let placed = Snapping.placement(of: ScreenSize(width: 601, height: 800), in: zone, within: bounds)
        #expect(placed == ScreenRect(x: 299, y: 100, width: 601, height: 800))
    }

    @Test func oversizedWindowStaysOnItsMonitor() throws {
        // An app with an 800 pt minimum width dropped into the 508 pt left zone.
        let display = Fixtures.monitor27()
        let left = try #require(zones.first { $0.id == .left }).rect
        let placed = Snapping.placement(of: ScreenSize(width: 800, height: 600), in: left, within: display.visibleFrame)
        #expect(placed.minX == display.visibleFrame.minX)
        #expect(placed.width == 800)
    }

    @Test func matchesWithinTolerance() {
        let target = ScreenRect(x: 10, y: 10, width: 100, height: 100)
        #expect(Snapping.matches(ScreenRect(x: 10.8, y: 9.2, width: 100.5, height: 99), target))
        #expect(!Snapping.matches(ScreenRect(x: 12, y: 10, width: 100, height: 100), target))
    }
}

@Suite("Drag tracking")
struct DragTrackerTests {
    let start = ScreenRect(x: 100, y: 100, width: 800, height: 600)

    @Test func anF10RebaseContinuesTheMoveWithTheRestoredSize() {
        var t = DragTracker()
        t.mouseDown(windowFrame: start)
        t.mouseDragged(windowFrame: ScreenRect(x: 140, y: 120, width: 800, height: 600))
        let restored = ScreenRect(x: 140, y: 120, width: 1200, height: 900)
        t.rebaseMove(start: restored)
        // Still a move (the size change is CenterFrame's own), and the drop sees the new start.
        let moving = t.mouseDragged(windowFrame: ScreenRect(x: 180, y: 140, width: 1200, height: 900))
        let dropped = t.mouseUp()
        #expect(moving && dropped == restored)
        // Not moving: nothing to rebase.
        var pending = DragTracker()
        pending.mouseDown(windowFrame: start)
        pending.rebaseMove(start: restored)
        #expect(pending.phase == .pending(start: start))
    }

    @Test func moveIsDetected() {
        var t = DragTracker()
        t.mouseDown(windowFrame: start)
        do { let moving = t.mouseDragged(windowFrame: start); #expect(!moving) }
        do { let moving = t.mouseDragged(windowFrame: ScreenRect(x: 140, y: 120, width: 800, height: 600)); #expect(moving) }
        do { let result = t.mouseUp(); #expect(result == start) }
        #expect(t.phase == .idle)
    }

    @Test func resizeIsTrackedForTheWholeDrag() {
        var t = DragTracker()
        t.mouseDown(windowFrame: start)
        do { let moving = t.mouseDragged(windowFrame: ScreenRect(x: 100, y: 100, width: 850, height: 600)); #expect(!moving) }
        #expect(t.resizeStart == start)
        // Even if the frame later only moves (resizing from the left edge), it stays a resize.
        do { let moving = t.mouseDragged(windowFrame: ScreenRect(x: 50, y: 100, width: 850, height: 600)); #expect(!moving) }
        #expect(t.resizeStart == start)
        do { let result = t.mouseUp(); #expect(result == nil) }
        #expect(t.resizeStart == nil)
    }

    @Test func dragWithoutWindowIsIgnored() {
        var t = DragTracker()
        t.mouseDown(windowFrame: nil)
        do { let moving = t.mouseDragged(windowFrame: start); #expect(!moving) }
        do { let result = t.mouseUp(); #expect(result == nil) }
    }

    @Test func jitterIsNotAMove() {
        var t = DragTracker()
        t.mouseDown(windowFrame: start)
        do { let moving = t.mouseDragged(windowFrame: ScreenRect(x: 100.5, y: 99.5, width: 800, height: 600)); #expect(!moving) }
        do { let result = t.mouseUp(); #expect(result == nil) }
    }

    @Test func unreadableFrameWhilePendingKeepsWaiting() {
        var t = DragTracker()
        t.mouseDown(windowFrame: start)
        do { let moving = t.mouseDragged(windowFrame: nil); #expect(!moving) }
        #expect(t.phase == .pending(start: start))
        do { let moving = t.mouseDragged(windowFrame: ScreenRect(x: 300, y: 100, width: 800, height: 600)); #expect(moving) }
    }

    @Test func mouseDownDuringMoveStartsOver() {
        var t = DragTracker()
        t.mouseDown(windowFrame: start)
        t.mouseDragged(windowFrame: ScreenRect(x: 200, y: 100, width: 800, height: 600))
        let other = ScreenRect(x: 0, y: 0, width: 300, height: 300)
        t.mouseDown(windowFrame: other)
        #expect(t.phase == .pending(start: other))
    }

    @Test func cancelStopsMove() {
        var t = DragTracker()
        t.mouseDown(windowFrame: start)
        t.mouseDragged(windowFrame: ScreenRect(x: 200, y: 100, width: 800, height: 600))
        t.cancel()
        #expect(!t.isMoving)
        do { let result = t.mouseUp(); #expect(result == nil) }
    }

    @Test func movingStaysMovingEvenIfFrameReadFails() {
        var t = DragTracker()
        t.mouseDown(windowFrame: start)
        t.mouseDragged(windowFrame: ScreenRect(x: 200, y: 100, width: 800, height: 600))
        do { let moving = t.mouseDragged(windowFrame: nil); #expect(moving) }
    }
}

@Suite("Resize placement")
struct ResizePlacementTests {
    @Test func resizedEdgeSticksToNearbyZoneEdge() {
        let frame = Zone(id: .center, rect: ScreenRect(x: 100, y: 0, width: 400, height: 300))
        let start = ScreenRect(x: 150, y: 50, width: 200, height: 100)
        // Right edge dragged to 490: within 18 pt of the frame's right edge (500).
        let current = ScreenRect(x: 150, y: 50, width: 340, height: 100)
        let r = Snapping.resizePlacement(start: start, current: current, zones: [frame])
        #expect(r == ScreenRect(x: 150, y: 50, width: 350, height: 100))
    }

    @Test func unmovedAndFarEdgesStayPut() {
        let frame = Zone(id: .center, rect: ScreenRect(x: 100, y: 0, width: 400, height: 300))
        // Left edge sits 10 pt from the frame edge but was not moved; bottom moved far from any line.
        let start = ScreenRect(x: 110, y: 50, width: 200, height: 100)
        let current = ScreenRect(x: 110, y: 50, width: 200, height: 160)
        #expect(Snapping.resizePlacement(start: start, current: current, zones: [frame]) == current)
    }
}

@Suite("Dock drops and sticky resize")
struct DockAndResizeTests {
    private let frame = Zone(id: .center, rect: ScreenRect(x: 400, y: 100, width: 800, height: 500))
    private let side = Zone(id: .left, rect: ScreenRect(x: 0, y: 0, width: 392, height: 700))
    private var zones: [Zone] { [frame, side] }

    @Test func farFromLinesNothingChanges() {
        let w = ScreenRect(x: 500, y: 200, width: 300, height: 200)
        #expect(Snapping.dockPlacement(window: w, lines: zones) == w)
    }

    @Test func nearEdgeDocksWithoutResizing() {
        // Left edge 12 pt right of the frame's left line, top 9 pt below its top line.
        let w = ScreenRect(x: 412, y: 109, width: 300, height: 200)
        let r = Snapping.dockPlacement(window: w, lines: zones)
        #expect(r == ScreenRect(x: 400, y: 100, width: 300, height: 200))
    }

    @Test func sizeIsNeverChangedEvenWhenLargerThanTheZone() {
        let w = ScreenRect(x: 390, y: 40, width: 1000, height: 900)
        let r = Snapping.dockPlacement(window: w, lines: zones)
        #expect(r.size == w.size)
    }

    @Test func overhangIsNotPushedInside() {
        // Sticks out 150 pt to the right of the frame; no line within 20 pt: stays put.
        let w = ScreenRect(x: 900, y: 300, width: 450, height: 200)
        #expect(Snapping.dockPlacement(window: w, lines: zones) == w)
    }

    @Test func choosesTheSmallestShiftPerAxis() {
        // Right edge 1195: 5 pt from the frame's right line (1200). Left edge 395: 3 pt from the
        // side zone's right line (392) and 5 pt from the frame's left line (400). Smallest wins.
        let w = ScreenRect(x: 395, y: 300, width: 800, height: 100)
        #expect(Snapping.dockPlacement(window: w, lines: zones).minX == 392)
    }

    @Test func resizeOvershootPastALineStillSticks() {
        // The maintainer's case: left edge dragged 48 pt past the frame's left line.
        let start = ScreenRect(x: 400, y: 100, width: 800, height: 300)
        let current = ScreenRect(x: 352, y: 100, width: 848, height: 300)
        let r = Snapping.resizePlacement(start: start, current: current, zones: zones)
        // Nearest line: the side zone's right edge at 392 (40 pt), within the 60 pt magnet.
        #expect(r.minX == 392)
        #expect(Snapping.resizeTargetZone(start: start, current: current, zones: zones)?.id == .left)
    }

    @Test func noTargetZoneWhenFree() {
        let start = ScreenRect(x: 400, y: 100, width: 800, height: 300)
        let current = ScreenRect(x: 400, y: 100, width: 800, height: 400)   // bottom at 500, lines at 600/700
        #expect(Snapping.resizeTargetZone(start: start, current: current, zones: zones) == nil)
    }

    @Test func resizeSticksWithinThirtyPoints() {
        let start = ScreenRect(x: 400, y: 100, width: 800, height: 300)
        // Bottom edge dragged to 572, 28 pt above the frame's bottom line (600).
        let current = ScreenRect(x: 400, y: 100, width: 800, height: 472)
        let r = Snapping.resizePlacement(start: start, current: current, zones: zones)
        #expect(r.maxY == 600)
        #expect(r.minY == 100)
    }

    @Test func resizeFarFromLinesStaysFree() {
        let start = ScreenRect(x: 400, y: 100, width: 800, height: 300)
        let current = ScreenRect(x: 400, y: 100, width: 800, height: 400)   // bottom 500: 100 pt from 600
        #expect(Snapping.resizePlacement(start: start, current: current, zones: zones) == current)
    }
}

@Suite("Giving up on undecided drags")
struct GiveUpTests {
    @Test func quickGrabIsNotGivenUpTooEarly() {
        // The maintainer's log: 30.8 pt after 7 ms, window not moved yet — keep waiting.
        #expect(!DragTracker.shouldGiveUp(cursorTravel: 30.8, elapsed: 0.007))
    }

    @Test func textSelectionIsGivenUpAfterTheDelay() {
        #expect(DragTracker.shouldGiveUp(cursorTravel: 40, elapsed: 0.3))
    }

    @Test func shortDragsAreNeverGivenUp() {
        #expect(!DragTracker.shouldGiveUp(cursorTravel: 12, elapsed: 2))
    }
}

@Suite("Sticky edges while dragging")
struct DetentTests {
    private let frame = Zone(id: .center, rect: ScreenRect(x: 400, y: 100, width: 800, height: 500))
    private let side = Zone(id: .left, rect: ScreenRect(x: 0, y: 0, width: 392, height: 700))
    private var zones: [Zone] { [frame, side] }
    private let start = ScreenRect(x: 500, y: 200, width: 500, height: 300)   // right edge 1000

    @Test func edgesFromWhereTheDragStarted() {
        #expect(Snapping.resizeEdges(down: ScreenPoint(x: 1001, y: 350), start: start) == .right)
        #expect(Snapping.resizeEdges(down: ScreenPoint(x: 499, y: 201), start: start) == [.left, .top])
        #expect(Snapping.resizeEdges(down: ScreenPoint(x: 750, y: 501), start: start) == .bottom)
    }

    @Test func rightEdgeHoldsOnTheLine() {
        let down = ScreenPoint(x: 1001, y: 350)
        // Edge would be at 1192: 8 pt short of the frame's right line (1200). The app sees the
        // cursor 8 pt further, so the edge lands on 1200.
        let p = Snapping.detent(cursor: ScreenPoint(x: 1193, y: 352), down: down, start: start, edges: .right, isMove: false, zones: zones)
        #expect(p.x == 1201)
        #expect(p.y == 352)   // the other axis is untouched
        // Pulled on past the detent: free again.
        let free = Snapping.detent(cursor: ScreenPoint(x: 1215, y: 352), down: down, start: start, edges: .right, isMove: false, zones: zones)
        #expect(free.x == 1215)
    }

    @Test func overshootWithinTheDetentAlsoHolds() {
        let down = ScreenPoint(x: 1001, y: 350)
        let p = Snapping.detent(cursor: ScreenPoint(x: 1207, y: 350), down: down, start: start, edges: .right, isMove: false, zones: zones)
        #expect(p.x == 1201)   // edge would be 1206, held at 1200
    }

    @Test func cornerSticksOnBothAxes() {
        let down = ScreenPoint(x: 1001, y: 501)
        let p = Snapping.detent(cursor: ScreenPoint(x: 1195, y: 596), down: down, start: start, edges: [.right, .bottom], isMove: false, zones: zones)
        #expect(p.x == 1201 && p.y == 601)
    }

    @Test func moveSticksTheCloserSide() {
        // Window moved so its left edge is 6 pt right of the frame's left line.
        let down = ScreenPoint(x: 700, y: 210)
        let p = Snapping.detent(cursor: ScreenPoint(x: 606, y: 300), down: down, start: start, edges: [], isMove: true, zones: zones)
        #expect(p.x == 600)   // left edge 406 → 400
    }

    @Test func farFromLinesNothingChanges() {
        let down = ScreenPoint(x: 1001, y: 350)
        let cursor = ScreenPoint(x: 1100, y: 350)
        #expect(Snapping.detent(cursor: cursor, down: down, start: start, edges: .right, isMove: false, zones: zones) == cursor)
    }
}

@Suite("Where a resize starts")
struct ResizeBorderTests {
    let frame = ScreenRect(x: 100, y: 100, width: 800, height: 600)

    @Test func onlyTheBandAroundTheBorderStartsAResize() {
        #expect(Snapping.isOnResizeBorder(ScreenPoint(x: 105, y: 400), of: frame))      // just inside the left edge
        #expect(Snapping.isOnResizeBorder(ScreenPoint(x: 95, y: 400), of: frame))       // just outside it
        #expect(Snapping.isOnResizeBorder(ScreenPoint(x: 500, y: 695), of: frame))      // the bottom edge
        #expect(!Snapping.isOnResizeBorder(ScreenPoint(x: 500, y: 400), of: frame))     // the middle
        #expect(!Snapping.isOnResizeBorder(ScreenPoint(x: 80, y: 400), of: frame))      // too far outside
    }
}

@Suite("Title-bar drag that un-zooms")
struct UnzoomDragTests {
    // An un-zooming title-bar drag is a move; a one-sided size change is not.
    @Test func bothSidesChangingIsAnUnzoom() {
        let zoomed = ScreenRect(x: 0, y: 25, width: 2560, height: 1415)
        #expect(DragTracker.isUnzoom(from: zoomed, to: ScreenRect(x: 900, y: 30, width: 1200, height: 800)))
        #expect(!DragTracker.isUnzoom(from: zoomed, to: ScreenRect(x: 0, y: 25, width: 2000, height: 1415)))
        #expect(!DragTracker.isUnzoom(from: zoomed, to: ScreenRect(x: 0, y: 25, width: 2554, height: 1409)))
    }

    // After the un-zoom the move restarted from the live frame but kept the old mouse-down, so
    // the sticky-edge prediction was off by the cursor travel up to the un-zoom.
    @Test func theRestartedMovePredictsTheLiveFrame() {
        let down = ScreenPoint(x: 1280, y: 35)
        let cursor = ScreenPoint(x: 1330, y: 95)
        let now = ScreenRect(x: 900, y: 80, width: 1200, height: 800)
        let start = DragTracker.rebasedStart(now: now, cursor: cursor, down: down)
        #expect(start == ScreenRect(x: 850, y: 20, width: 1200, height: 800))
        // No line near: the detent leaves the cursor alone, and start + travel is the live frame.
        let point = Snapping.detent(cursor: cursor, down: down, start: start, edges: [], isMove: true, zones: [])
        #expect(point == cursor)
        #expect(start.minX + (cursor.x - down.x) == now.minX && start.minY + (cursor.y - down.y) == now.minY)
    }
}
