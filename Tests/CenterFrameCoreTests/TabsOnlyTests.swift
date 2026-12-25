import Testing
@testable import CenterFrameCore

@Suite("MacBook: tabs only, left")
struct TabsOnlyTests {
    private let mac = Fixtures.builtIn14

    @Test func layoutIsOneNarrowLeftZoneWithoutAFrame() {
        let layout = TabsOnly.layout(display: mac)
        #expect(layout.zones.count == 1)
        #expect(layout.zones[0].id == .left)
        #expect(layout.frame == nil)
        let strip = layout.zones[0].rect
        #expect(strip.minX == mac.visibleFrame.minX)
        #expect(strip.width == TabsOnly.stripWidth)
        #expect(strip.height == mac.visibleFrame.height)
        // The shelf machinery finds exactly the left strip.
        #expect(Set(ShelfStrip.strips(zones: layout.zones).keys) == [.left])
    }

    @Test func laneAndRevealFitTheStrip() {
        let strip = TabsOnly.strip(display: mac)
        let lane = TabLane.lane(strip: strip, side: .left, display: mac.visibleFrame)
        #expect(lane.maxX + TabLane.laneGap == strip.maxX)
        let size = TabLane.revealSize(ScreenSize(width: 800, height: 600), minimum: nil, visible: mac.visibleFrame)
        let tab = ScreenRect(x: lane.minX, y: 400, width: lane.width, height: 100)
        let out = TabLane.reveal(tab: tab, size: size, lane: lane, side: .left, visible: mac.visibleFrame)
        #expect(out.minX == lane.maxX + TabLane.laneGap)
        #expect(mac.visibleFrame.intersection(out) == out)
    }

    @Test func dropBoxSitsAtTheLeftEdgeCentred() {
        let box = TabsOnly.dropBox(display: mac)
        #expect(box.width == 64 && box.height == 160)
        #expect(box.minX == mac.visibleFrame.minX + TabsOnly.dropBoxMargin)
        #expect(abs(box.midY - mac.visibleFrame.midY) <= 0.5)
    }

    @Test func dropBoxAndLaneStandBesideALeftDock() {
        let docked = DisplayInfo(identity: mac.identity, isBuiltIn: true, frame: mac.frame,
                                 visibleFrame: ScreenRect(x: mac.frame.minX + 70, y: mac.visibleFrame.minY,
                                                          width: mac.frame.width - 70, height: mac.visibleFrame.height))
        #expect(TabsOnly.dropBox(display: docked).minX == docked.visibleFrame.minX + TabsOnly.dropBoxMargin)
        let lane = TabLane.lane(strip: TabsOnly.strip(display: docked), side: .left, display: docked.visibleFrame)
        #expect(lane.minX == docked.visibleFrame.minX + TabLane.laneInset)
    }

    @Test func dropBoxHitTest() {
        let box = TabsOnly.dropBox(display: mac)
        #expect(TabsOnly.isOverDropBox(box.center, display: mac))
        // Against the very edge still counts; just outside the reach does not.
        #expect(TabsOnly.isOverDropBox(ScreenPoint(x: 0, y: box.midY), display: mac))
        #expect(TabsOnly.isOverDropBox(ScreenPoint(x: box.maxX + 5, y: box.midY), display: mac))
        #expect(!TabsOnly.isOverDropBox(ScreenPoint(x: box.maxX + 40, y: box.midY), display: mac))
        #expect(!TabsOnly.isOverDropBox(ScreenPoint(x: box.midX, y: box.minY - 40), display: mac))
        #expect(!TabsOnly.isOverDropBox(ScreenPoint(x: box.midX, y: box.maxY + 40), display: mac))
    }

    @Test func miniPlayerStandsJustRightOfTheLane() {
        let visible = mac.visibleFrame
        let frame = TabsOnly.miniPlayerFrame(size: ScreenSize(width: 300, height: 120), visible: visible)
        #expect(frame == ScreenRect(x: TabsOnly.stripWidth + 8, y: visible.minY + 12, width: 300, height: 120))
        // Kept inside the usable area.
        let big = TabsOnly.miniPlayerFrame(size: ScreenSize(width: 1500, height: 120), visible: visible)
        #expect(big.maxX <= visible.maxX)
    }
}
