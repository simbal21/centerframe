import Testing
@testable import CenterFrameCore

@Suite("F3")
struct FrameCommandsTests {
    private let frame = ScreenRect(x: 3, y: -1475, width: 1735, height: 1085)
    private let macBook = ScreenRect(x: 0, y: 33, width: 1728, height: 1008)

    /// Frame → MacBook → frame: the way back asks for the whole frame, exactly as the first
    /// time (the frame is wider than the MacBook; the app must not be left at the MacBook's width).
    @Test func f3RoundTripAsksForTheFullFrameAgain() {
        let start = ScreenRect(x: 123, y: -1355, width: 1375, height: 725)
        guard case let .toFrame(first) = FrameCommands.f3(window: start, frame: frame, builtInVisible: macBook) else {
            Issue.record("first F3 should go into the frame"); return
        }
        #expect(first == frame)
        guard case let .toBuiltIn(almost) = FrameCommands.f3(window: first, frame: frame, builtInVisible: macBook, placedByF3: first) else {
            Issue.record("second F3 should go to the MacBook"); return
        }
        #expect(almost.width < macBook.width)
        #expect(FrameCommands.f3(window: almost, frame: frame, builtInVisible: macBook) == .toFrame(frame))
        #expect(frame.width > macBook.width)
    }

    @Test func f3SendsAnyOtherWindowIntoTheFrame() {
        let onMacBook = ScreenRect(x: 100, y: 100, width: 800, height: 600)
        #expect(FrameCommands.f3(window: onMacBook, frame: frame, builtInVisible: macBook) == .toFrame(frame))
        let inSideZone = ScreenRect(x: -625, y: -1654, width: 620, height: 800)
        #expect(FrameCommands.f3(window: inSideZone, frame: frame, builtInVisible: macBook) == .toFrame(frame))
    }

    @Test func f3OnAFilledFrameGoesToTheMacBookAlmostMaximized() {
        let filled = ScreenRect(x: 4, y: -1474, width: 1734, height: 1084)
        let expected = FrameCommands.almostMaximized(in: macBook)
        #expect(FrameCommands.f3(window: filled, frame: frame, builtInVisible: macBook) == .toBuiltIn(expected))
        // 90 % of the MacBook's usable area, centered.
        #expect(abs(expected.width - 1728 * 0.9) <= 1)
        #expect(abs(expected.midX - macBook.midX) <= 1)
    }

    @Test func f3NeverLoopsWhenTheMacBookTargetIsTheFrame() {
        let almost = FrameCommands.almostMaximized(in: macBook)
        #expect(FrameCommands.f3(window: almost, frame: almost, builtInVisible: macBook) == .restore)
    }

    @Test func f3TogglesAWindowThatCouldNotFillTheFrame() {
        // QuickTime keeps 16:9, so after F3 it is narrower than the frame.
        let placed = ScreenRect(x: 3, y: -1475, width: 1735, height: 976)
        let almost = FrameCommands.almostMaximized(in: macBook)
        #expect(FrameCommands.f3(window: placed, frame: frame, builtInVisible: macBook, placedByF3: placed) == .toBuiltIn(almost))
        // Without the memory it would only go into the frame again.
        #expect(FrameCommands.f3(window: placed, frame: frame, builtInVisible: macBook) == .toFrame(frame))
        // Moved away since (more than 4 pt): it is no longer "in the frame".
        let moved = ScreenRect(x: 103, y: -1475, width: 1735, height: 976)
        #expect(FrameCommands.f3(window: moved, frame: frame, builtInVisible: macBook, placedByF3: placed) == .toFrame(frame))
    }

    @Test func f3InClamshellRestores() {
        #expect(FrameCommands.f3(window: frame, frame: frame, builtInVisible: nil) == .restore)
    }

}

@Suite("Halves and centring")
struct HalvesTests {
    private func r(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> ScreenRect {
        ScreenRect(x: x, y: y, width: w, height: h)
    }

    @Test func screenHalvesAreFlush() {
        let book = Fixtures.builtIn14.visibleFrame   // 1512 x 944 at y 38
        #expect(FrameCommands.half(.left, of: book) == r(0, 38, 756, 944))
        #expect(FrameCommands.half(.right, of: book) == r(756, 38, 756, 944))
    }

    @Test func frameHalvesAreFlushWithTheFrameAndSeparatedByTheGap() {
        let frame = r(10, 10, 1000, 800)
        let left = FrameCommands.half(.left, of: frame, gap: 8), right = FrameCommands.half(.right, of: frame, gap: 8)
        #expect(left == r(10, 10, 496, 800))
        #expect(right == r(514, 10, 496, 800))
        #expect(right.minX - left.maxX == 8 && right.maxX == frame.maxX)
    }

    @Test func oddWidthsNeverOverlap() {
        for area in [r(0, 0, 1001, 777), r(-633, -1662, 3007, 1662), r(3.5, 0, 1735, 1085)] {
            let left = FrameCommands.half(.left, of: area, gap: 8), right = FrameCommands.half(.right, of: area, gap: 8)
            #expect(left.maxX <= right.minX)
            #expect(left.minX >= area.minX.rounded(.down) && right.maxX <= area.maxX)
        }
        // Nonsense gaps count as none.
        #expect(FrameCommands.half(.left, of: r(0, 0, 1000, 800), gap: .nan) == r(0, 0, 500, 800))
        #expect(FrameCommands.half(.left, of: r(0, 0, 1000, 800), gap: -5) == r(0, 0, 500, 800))
    }

    @Test func halvesWithoutAFrameSplitTheAlmostMaximizedArea() {
        let visible = r(0, 0, 1000, 800)
        let left = FrameCommands.almostMaximizedHalf(.left, in: visible, gap: 8)
        let right = FrameCommands.almostMaximizedHalf(.right, in: visible, gap: 8)
        #expect(left == r(50, 40, 446, 720))
        #expect(right == r(504, 40, 446, 720))
        #expect(right.maxX == FrameCommands.almostMaximized(in: visible).maxX)
    }

    // ⌃⌥→ then ⌃⌥↑: the upper right corner.
    @Test func upperAndLowerHalfKeepTheWidth() {
        let area = FrameCommands.almostMaximized(in: r(0, 0, 1000, 800))   // 50, 40, 900 x 720
        let right = FrameCommands.half(.right, of: area, gap: 8)
        let top = FrameCommands.verticalHalf(.top, of: area, keeping: right, gap: 8)
        #expect(top == r(504, 40, 446, 356))
        let bottom = FrameCommands.verticalHalf(.bottom, of: area, keeping: top, gap: 8)
        #expect(bottom == r(504, 404, 446, 356))
        #expect(bottom.maxY == area.maxY && bottom.minY - top.maxY == 8)
        // A window of any width, anywhere, keeps both.
        let free = FrameCommands.verticalHalf(.top, of: area, keeping: r(12, 300, 333, 200), gap: 8)
        #expect(free == r(12, 40, 333, 356))
    }

    // Mail takes no less than 942 pt; half of the MacBook's 90 % area is 774. Centred on its half it
    // ran out of the area to the edges of the screen (log 2026-12-23: 783 … 1725 of 1728).
    @Test func aWindowWiderThanTheHalfStaysInTheArea() {
        let visible = r(0, 33, 1728, 1009)
        let area = FrameCommands.almostMaximized(in: visible)
        let mail = ScreenSize(width: 942, height: area.height)
        let right = Snapping.placement(of: mail, in: FrameCommands.half(.right, of: area, gap: 8), within: area)
        #expect(right.maxX == area.maxX && right.minX == area.maxX - 942)
        let left = Snapping.placement(of: mail, in: FrameCommands.half(.left, of: area, gap: 8), within: area)
        #expect(left.minX == area.minX && left.width == 942)
        // Too tall for the lower half: up from the area's lower edge, its place from left to right kept.
        let low = FrameCommands.verticalHalf(.bottom, of: area, keeping: r(12, 100, 500, 700), gap: 8)
        let tall = Snapping.placement(of: ScreenSize(width: 500, height: 600), in: low,
                                      within: FrameCommands.verticalHalfBounds(of: area, in: visible))
        #expect(tall.minX == 12 && tall.maxY == area.maxY)
    }

    @Test func almostMaximizedIsNinetyPercentCentred() {
        #expect(FrameCommands.almostMaximized(in: r(0, 0, 1000, 800)) == r(50, 40, 900, 720))
    }

    @Test func centringShrinksOnlyWhatDoesNotFit() {
        let area = r(0, 0, 1000, 600)
        #expect(FrameCommands.centered(ScreenSize(width: 400, height: 300), in: area) == r(300, 150, 400, 300))
        #expect(FrameCommands.centered(ScreenSize(width: 1400, height: 300), in: area) == r(0, 150, 1000, 300))
    }
}

@Suite("macOS edge tiling")
struct EdgeTilingTests {
    @Test func screenEdgeOnlyAtTheVeryEdge() {
        let screen = ScreenRect(x: 0, y: 0, width: 1728, height: 1117)
        #expect(EdgeTiling.isAtScreenEdge(ScreenPoint(x: 1, y: 500), of: screen))
        #expect(EdgeTiling.isAtScreenEdge(ScreenPoint(x: 900, y: 1116), of: screen))
        #expect(!EdgeTiling.isAtScreenEdge(ScreenPoint(x: 40, y: 500), of: screen))
        #expect(!EdgeTiling.isAtScreenEdge(ScreenPoint(x: -5, y: 500), of: screen))
    }

    @Test func edgeSharedWithAnotherDisplayDoesNotCount() {
        let laptop = ScreenRect(x: 0, y: 0, width: 1728, height: 1117)
        let above = ScreenRect(x: -633, y: -1692, width: 3008, height: 1692)
        #expect(!EdgeTiling.isAtScreenEdge(ScreenPoint(x: 900, y: 0), of: laptop, neighbours: [above]))
        #expect(EdgeTiling.isAtScreenEdge(ScreenPoint(x: 900, y: 1116), of: laptop, neighbours: [above]))
    }
}

@Suite("F3: which display's frame")
struct F3TargetTests {
    private let mac = Fixtures.builtIn14
    private let ext = Fixtures.monitor27()
    private let ext2 = Fixtures.monitor27(x: 4072, serial: 0x9999)

    @Test func f3PrefersAnExternalFrame() {
        // Both managed: from the MacBook, back to the external; from the external, itself.
        #expect(FrameCommands.f3Target(from: mac, managed: [mac, ext], lastUsedKey: mac.identity.key)?.identity == ext.identity)
        #expect(FrameCommands.f3Target(from: ext, managed: [mac, ext], lastUsedKey: nil)?.identity == ext.identity)
        // Two externals: the one used last.
        #expect(FrameCommands.f3Target(from: mac, managed: [mac, ext, ext2], lastUsedKey: ext2.identity.key)?.identity == ext2.identity)
        // The MacBook alone: its own frame.
        #expect(FrameCommands.f3Target(from: mac, managed: [mac], lastUsedKey: nil)?.identity == mac.identity)
        // Nothing managed.
        #expect(FrameCommands.f3Target(from: mac, managed: [], lastUsedKey: nil) == nil)
    }
}
