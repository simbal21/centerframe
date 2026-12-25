import Testing
@testable import CenterFrameCore

@Suite("Genie warp")
struct GenieWarpTests {
    let window = ScreenRect(x: 500, y: 100, width: 800, height: 600)

    func tab(_ side: ShelfSide) -> ScreenRect {
        side == .left ? ScreenRect(x: 6, y: 300, width: 150, height: 34) : ScreenRect(x: 1764, y: 300, width: 150, height: 34)
    }

    @Test(arguments: ShelfSide.allCases) func startsAsTheWindow(side: ShelfSide) {
        let strips = GenieWarp.strips(window: window, tab: tab(side), side: side, count: 10, progress: 0)
        #expect(strips.count == 10)
        #expect(strips.first!.minX == window.minX)
        #expect(abs(strips.last!.maxX - window.maxX) < 1e-9)
        for strip in strips {
            #expect(strip.minY == window.minY && strip.height == window.height)
            #expect(abs(strip.width - window.width / 10) < 1e-9)
        }
    }

    @Test(arguments: ShelfSide.allCases) func endsInsideTheTab(side: ShelfSide) {
        let t = tab(side)
        for strip in GenieWarp.strips(window: window, tab: t, side: side, count: 10, progress: 1) {
            #expect(strip.minX >= t.minX - 1e-9 && strip.maxX <= t.maxX + 1e-9)
            #expect(strip.minY >= t.minY - 1e-9 && strip.maxY <= t.maxY + 1e-9)
        }
    }

    @Test(arguments: ShelfSide.allCases) func nearestEdgeGoesFirst(side: ShelfSide) {
        let strips = GenieWarp.strips(window: window, tab: tab(side), side: side, count: 10, progress: 0.3)
        let heights = strips.map(\.height)
        let ordered = side == .left ? heights : heights.reversed()
        // Heights shrink towards the tab: the strip nearest the tab is never taller than a further one.
        for (a, b) in zip(ordered, ordered.dropFirst()) { #expect(a <= b + 1e-9) }
        #expect(ordered.first! < ordered.last!)
    }

    @Test(arguments: ShelfSide.allCases) func monotonicOverTime(side: ShelfSide) {
        let t = tab(side)
        var previous = GenieWarp.strips(window: window, tab: t, side: side, count: 8, progress: 0)
        for step in 1...20 {
            let now = GenieWarp.strips(window: window, tab: t, side: side, count: 8, progress: Double(step) / 20)
            for (a, b) in zip(previous, now) { #expect(b.height <= a.height + 1e-9) }
            previous = now
        }
    }

    @Test func easesInAndOut() {
        #expect(GenieWarp.ease(0) == 0 && GenieWarp.ease(1) == 1)
        #expect(GenieWarp.ease(0.1) < 0.1 && GenieWarp.ease(0.9) > 0.9)
    }

    func deviation(_ side: ShelfSide, _ progress: Double) -> Double {
        let rest = GenieWarp.strips(window: window, tab: tab(side), side: side, count: 64, progress: 0)
        let now = GenieWarp.strips(window: window, tab: tab(side), side: side, count: 64, progress: progress)
        return zip(now, rest).map { n, r in
            max(abs(n.minX - r.minX), abs(n.maxX - r.maxX), abs(n.minY - r.minY), abs(n.maxY - r.maxY))
        }.max() ?? 0
    }

    @Test(arguments: ShelfSide.allCases) func coveringProgressKeepsStripsWithinTolerance(side: ShelfSide) {
        let p = GenieWarp.coveringProgress(window: window, tab: tab(side), side: side, count: 64, tolerance: 4)
        #expect(p > 0 && p < 1)
        #expect(deviation(side, p) <= 4 + 1e-6)
        #expect(deviation(side, p + 0.01) > 4)
    }

    @Test(arguments: ShelfSide.allCases) func coveringProgressGrowsWithTolerance(side: ShelfSide) {
        var previous = -1.0
        for tolerance in [0.0, 1, 4, 16, 64] {
            let p = GenieWarp.coveringProgress(window: window, tab: tab(side), side: side, count: 64, tolerance: tolerance)
            #expect(p >= previous)
            previous = p
        }
        #expect(GenieWarp.coveringProgress(window: window, tab: tab(side), side: side, count: 64, tolerance: 0) < 1e-3)
    }

    @Test(arguments: ShelfSide.allCases) func handoverStartWithALinearCurve(side: ShelfSide) {
        let duration = 0.25
        let p = GenieWarp.coveringProgress(window: window, tab: tab(side), side: side, count: 64, tolerance: 4)
        let covered = (1 - p) * duration
        let start = GenieWarp.handoverStart(window: window, tab: tab(side), side: side, count: 64, duration: duration,
                                            tolerance: 4, lead: 0.01, eased: { $0 / duration })
        #expect(start >= 0.5 * duration && start <= duration)
        #expect(abs(start - max(covered - 0.01, 0.5 * duration)) < 1e-6)
        let late = GenieWarp.handoverStart(window: window, tab: tab(side), side: side, count: 64, duration: duration,
                                           tolerance: 4, lead: 10, eased: { $0 / duration })
        #expect(abs(late - 0.5 * duration) < 1e-9)
        #expect(GenieWarp.handoverStart(window: window, tab: tab(side), side: side, count: 64, duration: 0,
                                        tolerance: 4, lead: 0, eased: { $0 }) == 0)
    }

    @Test func clampsAndHandlesEmpty() {
        #expect(GenieWarp.strips(window: window, tab: tab(.left), side: .left, count: 0, progress: 0.5).isEmpty)
        let over = GenieWarp.strips(window: window, tab: tab(.left), side: .left, count: 4, progress: 3)
        let one = GenieWarp.strips(window: window, tab: tab(.left), side: .left, count: 4, progress: 1)
        #expect(over == one)
    }
}

@Suite("Genie warp: no gaps")
struct GenieWarpGapTests {
    @Test(arguments: ShelfSide.allCases) func stripsAlwaysTouch(side: ShelfSide) {
        let window = ScreenRect(x: 500, y: 100, width: 800, height: 600)
        let tab = side == .left ? ScreenRect(x: 6, y: 300, width: 48, height: 140) : ScreenRect(x: 1864, y: 300, width: 48, height: 140)
        for step in 0...20 {
            let strips = GenieWarp.strips(window: window, tab: tab, side: side, count: 28, progress: Double(step) / 20)
            for (a, b) in zip(strips, strips.dropFirst()) {
                #expect(abs(a.maxX - b.minX) < 1e-9)   // shared edge: no gap, no overlap
                #expect(a.width >= 0)
            }
        }
    }
}
