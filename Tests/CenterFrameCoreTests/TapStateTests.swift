import Testing
@testable import CenterFrameCore

@Suite("Taps off the main thread: the drag as the detent sees it")
struct DragSnapshotTests {
    private let monitor = Fixtures.monitor27()
    private let frame = Zone(id: .center, rect: ScreenRect(x: 1912, y: 100, width: 800, height: 500))
    private let start = ScreenRect(x: 2012, y: 200, width: 500, height: 300)   // right edge 2512

    private func snapshot(_ gesture: DragSnapshot.Gesture?, tracking: Bool = true, down: ScreenPoint,
                          tiling: Bool = false, zones: Bool = true) -> DragSnapshot {
        DragSnapshot(gesture: gesture, tracking: tracking, down: down, displays: [Fixtures.builtIn14, monitor],
                     zones: zones ? [monitor.identity.key: [frame]] : [:], edgeTilingIsOn: tiling)
    }

    @Test func resizeHoldsOnTheLineLikeSnapping() {
        let down = ScreenPoint(x: 2513, y: 350)
        let s = snapshot(.resizing(start: start), down: down)
        let cursor = ScreenPoint(x: 2705, y: 352)
        let expected = Snapping.detent(cursor: cursor, down: down, start: start,
                                       edges: Snapping.resizeEdges(down: down, start: start), isMove: false, zones: [frame])
        let result = s.detent(cursor: cursor, command: false, option: false)
        #expect(result?.point == expected)
        #expect(result?.isMove == false)
        #expect(expected.x == 2713)   // the edge lands on the frame's right line (2712)
    }

    @Test func commandTurnsItOffOptionOnlyForMoves() {
        let down = ScreenPoint(x: 2513, y: 350)
        let cursor = ScreenPoint(x: 2705, y: 352)
        #expect(snapshot(.resizing(start: start), down: down).detent(cursor: cursor, command: true, option: false) == nil)
        #expect(snapshot(.resizing(start: start), down: down).detent(cursor: cursor, command: false, option: true) != nil)
        #expect(snapshot(.moving(start: start), down: down).detent(cursor: cursor, command: false, option: true) == nil)
    }

    @Test func nothingWithoutAGestureTrackingOrZones() {
        let down = ScreenPoint(x: 2513, y: 350)
        let cursor = ScreenPoint(x: 2705, y: 352)
        #expect(snapshot(nil, down: down).detent(cursor: cursor, command: false, option: false) == nil)
        #expect(snapshot(.resizing(start: start), tracking: false, down: down).detent(cursor: cursor, command: false, option: false) == nil)
        #expect(snapshot(.resizing(start: start), down: down, zones: false).detent(cursor: cursor, command: false, option: false) == nil)
        // On the MacBook (no zones there): left alone.
        #expect(snapshot(.moving(start: start), down: down).detent(cursor: ScreenPoint(x: 700, y: 400), command: false, option: false) == nil)
        #expect(DragSnapshot.idle.detent(cursor: cursor, command: false, option: false) == nil)
    }

    @Test func movesStepAsideAtTheScreenEdgeWhenMacOSTiles() {
        let down = ScreenPoint(x: 2200, y: 210)
        let edge = ScreenPoint(x: 4070, y: 400)   // monitor's right edge is 4072, no neighbour there
        #expect(snapshot(.moving(start: start), down: down, tiling: true).detent(cursor: edge, command: false, option: false) == nil)
        #expect(snapshot(.moving(start: start), down: down, tiling: false).detent(cursor: edge, command: false, option: false) != nil)
    }

    @Test func aSnapshotFromAnotherPressIsLeftAlone() {
        let down = ScreenPoint(x: 2513, y: 350)
        let cursor = ScreenPoint(x: 2705, y: 352)
        let s = snapshot(.resizing(start: start), down: down)
        #expect(s.detent(cursor: cursor, command: false, option: false, pressedAt: down) != nil)
        #expect(s.detent(cursor: cursor, command: false, option: false, pressedAt: ScreenPoint(x: 100, y: 100)) == nil)
        let move = snapshot(.moving(start: start), down: ScreenPoint(x: 2200, y: 210))
        #expect(move.takesF3(at: ScreenPoint(x: 2300, y: 300), pressedAt: ScreenPoint(x: 2200, y: 210)))
        #expect(!move.takesF3(at: ScreenPoint(x: 2300, y: 300), pressedAt: ScreenPoint(x: 2201, y: 210)))
        // Unknown press (the detent tap is not running): the snapshot decides alone.
        #expect(move.takesF3(at: ScreenPoint(x: 2300, y: 300), pressedAt: nil))
    }

    @Test func f3BelongsToAMoveOverAZone() {
        let down = ScreenPoint(x: 2200, y: 210)
        let inFrame = ScreenPoint(x: 2300, y: 300)
        #expect(snapshot(.moving(start: start), down: down).takesF3(at: inFrame))
        #expect(!snapshot(.resizing(start: start), down: down).takesF3(at: inFrame))
        #expect(!snapshot(nil, down: down).takesF3(at: inFrame))
        #expect(!snapshot(.moving(start: start), down: down).takesF3(at: ScreenPoint(x: 3900, y: 1300)))
        #expect(!snapshot(.moving(start: start), down: down, zones: false).takesF3(at: inFrame))
    }
}

@Suite("Taps off the main thread: the key tap's decision")
struct KeyTapDecisionTests {
    private let ready = KeyTapContext(trusted: true, hasFrameDisplay: true, hasActiveDisplay: true, canToggleFocusMode: true)

    private func decide(_ action: HotKeyAction, _ context: KeyTapContext, drag: Bool = false,
                        missionControl: Bool = false, front: Bool = true) -> KeyTapDecision {
        KeyTapDecision.decide(action, context: context, dragTakesF3: drag,
                              missionControlShowing: { missionControl }, frontAppOwnsTop: { front })
    }

    @Test func takesF3OnlyWhenItCanAct() {
        #expect(decide(.frameToggle, ready) == .run(.frameToggle))
        #expect(decide(.frameToggle, ready, front: false) == .pass)
        #expect(decide(.frameToggle, ready, missionControl: true) == .pass)
        var noFrame = ready
        noFrame.hasFrameDisplay = false
        #expect(decide(.frameToggle, noFrame) == .pass)
        #expect(decide(.toShelf, noFrame) == .run(.toShelf))
        var noDisplay = noFrame
        noDisplay.hasActiveDisplay = false
        #expect(decide(.toShelf, noDisplay) == .pass)
    }

    @Test func focusModeNeedsSomethingToTuckAway() {
        var none = ready
        none.canToggleFocusMode = false
        #expect(decide(.focusMode, none) == .pass)
        // ⌃⇧F3 does not ask about the front window.
        #expect(decide(.focusMode, ready, front: false) == .run(.focusMode))
    }

    @Test func untrustedOrPausedPassesButADragStillTakesF3() {
        #expect(decide(.frameToggle, KeyTapContext()) == .pass)
        var paused = ready
        paused.pausedForSetup = true
        #expect(decide(.frameToggle, paused) == .pass)
        #expect(decide(.frameToggle, KeyTapContext(), drag: true) == .dragFill)
        #expect(decide(.toShelf, ready, drag: true) == .run(.toShelf))
    }

    @Test func windowServerIsAskedOnlyWhenNeeded() {
        var asked = 0
        _ = KeyTapDecision.decide(.frameToggle, context: KeyTapContext(), dragTakesF3: false,
                                  missionControlShowing: { asked += 1; return false }, frontAppOwnsTop: { asked += 1; return true })
        #expect(asked == 0)
        _ = KeyTapDecision.decide(.focusMode, context: ready, dragTakesF3: false,
                                  missionControlShowing: { asked += 1; return false }, frontAppOwnsTop: { asked += 10; return true })
        #expect(asked == 1)
        #expect(KeyTapDecision.pass.swallows == false && KeyTapDecision.dragFill.swallows)
    }
}

@Suite("Taps off the main thread: swallowed key pairs")
struct SwallowedKeysTests {
    @Test func aSwallowedPressTakesItsReleaseAndRepeats() {
        var keys = SwallowedKeys()
        keys.pressed(160, swallowed: true)
        #expect(keys.repeats(160))
        let first = keys.released(160), second = keys.released(160)
        #expect(first)
        #expect(!second)   // only once
        #expect(!keys.repeats(160))
    }

    @Test func aPassedPressLetsItsReleasePass() {
        var keys = SwallowedKeys()
        keys.pressed(99, swallowed: true)
        keys.pressed(99, swallowed: false)   // pressed again, now not ours (⌘F3)
        let released = keys.released(99)
        #expect(!released)
    }

    @Test func forgettingDropsEverything() {
        var keys = SwallowedKeys()
        keys.pressed(160, swallowed: true)
        keys.pressed(99, swallowed: true)
        keys.forget()
        let a = keys.released(160), b = keys.released(99)
        #expect(!a && !b)
    }
}
