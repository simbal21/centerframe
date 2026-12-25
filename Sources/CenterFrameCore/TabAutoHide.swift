/// Tabs that get out of the way like the Dock (SPEC §7 "Auto-hide"): when an ordinary window covers
/// the tab lane, the tabs slide out past the display's outer edge (or fade where another display
/// lies beyond); the mouse resting at that edge brings them back. Pure geometry and the SPEC
/// timings; the app runs the clock and the sliding.
public enum TabAutoHide {
    /// The mouse rests this long in the edge band before the tabs come back.
    public static let edgeRest: Double = 0.15
    /// Tabs called back (or a group's open fan) go away once the mouse is away this long.
    public static let awayDelay: Double = 0.3
    /// A window covers the lane when it overlaps it by at least this much in each direction.
    static let minOverlapX: Double = 24
    static let minOverlapY: Double = 40
    /// The strip along the outer edge where the mouse calls the tabs back.
    static let edgeWidth: Double = 2
    /// Tabs called back stay in while the mouse is within this margin of the lane.
    public static let leaveMargin: Double = 24

    /// Whether any of `windows` (normal windows, not shelf windows, on screen) covers `lane`.
    public static func isCovered(lane: ScreenRect, by windows: [ScreenRect]) -> Bool {
        guard !lane.isEmpty else { return false }
        return windows.contains { window in
            guard let overlap = lane.intersection(window) else { return false }
            return overlap.width >= minOverlapX && overlap.height >= minOverlapY
        }
    }

    /// The tab moved fully past the outer edge of its display.
    static func hiddenOrigin(for tab: ScreenRect, side: ShelfSide, display: ScreenRect) -> ScreenRect {
        let x = side.outerEdgeIsLeft ? display.minX - tab.width : display.maxX
        return ScreenRect(x: x, y: tab.minY, width: tab.width, height: tab.height)
    }

    /// How a tucked tab goes out of sight (Dock behaviour: nothing stays visible, the mouse at the
    /// edge calls it back).
    public enum Tuck: Equatable, Sendable {
        /// Slides entirely past the display's outer edge, to this rectangle.
        case slideOut(ScreenRect)
        /// Another display lies beyond that edge, where the tab would show up: it stays where it
        /// is and fades to nothing (and takes no clicks) instead.
        case fadeInPlace
    }

    /// How `tab` tucks on `display`: past the edge when nothing lies there, else a fade in place.
    public static func tuck(for tab: ScreenRect, side: ShelfSide, display: ScreenRect, otherDisplays: [ScreenRect]) -> Tuck {
        let past = hiddenOrigin(for: tab, side: side, display: display)
        let shows = otherDisplays.contains { past.overlaps($0) }
        return shows ? .fadeInPlace : .slideOut(past)
    }

    /// The thin band at the outer edge, along `strip`.
    static func edgeBand(display: ScreenRect, side: ShelfSide, strip: ScreenRect) -> ScreenRect {
        let x = side.outerEdgeIsLeft ? display.minX : display.maxX - edgeWidth
        return ScreenRect(x: x, y: strip.minY, width: edgeWidth, height: strip.height)
    }

    /// A usable area inset this far (or more) from the display's edge has a Dock standing there;
    /// less is the few points macOS keeps for a Dock that hides itself (MACOS.md fact 128).
    static let dockInset: Double = 10

    /// The band the mouse rests in to call the tabs back: the display's outer edge along the
    /// usable height (`visible`: without the menu bar), not only beside the tabs (like the Dock:
    /// anywhere along the edge). Where the Dock stands on that side, the band runs along the
    /// Dock's inner edge instead, so the mouse on the Dock never calls the tabs.
    public static func edgeTrigger(display: ScreenRect, visible: ScreenRect, side: ShelfSide) -> ScreenRect {
        let inset = side.outerEdgeIsLeft ? visible.minX - display.minX : display.maxX - visible.maxX
        let edge = inset >= dockInset ? visible : display
        return edgeBand(display: edge, side: side, strip: ScreenRect(x: edge.minX, y: visible.minY, width: edge.width, height: visible.height))
    }

    /// Where the mouse may be while tabs called back stay in: the lane plus a margin.
    public static func stayArea(lane: ScreenRect, margin: Double = leaveMargin) -> ScreenRect {
        lane.insetBy(dx: -margin, dy: -margin)
    }
}
