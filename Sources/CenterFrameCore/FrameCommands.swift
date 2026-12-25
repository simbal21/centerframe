/// The keyboard placements (SPEC §5): F3 between the frame and the MacBook, and the left and
/// right half of the frame. Pure functions; the app supplies frames in global top-left coordinates.

/// What F3 does with the focused window.
public enum F3Decision: Equatable, Sendable {
    /// Fill the frame of the managed monitor.
    case toFrame(ScreenRect)
    /// The window already fills the frame: send it to the MacBook's display, almost maximized.
    case toBuiltIn(ScreenRect)
    /// Already in the frame and there is no built-in display (clamshell): put it back where it was
    /// before F3 (nothing remembered: `almostMaximized` on its display).
    case restore
}

/// Left or right half (⌃⌥← / ⌃⌥→).
public enum Half: Sendable, Equatable {
    case left, right
}

/// Upper or lower half (⌃⌥↑ / ⌃⌥↓).
public enum VerticalHalf: Sendable, Equatable {
    case top, bottom
}

public enum FrameCommands {
    /// How far a window may be off a frame and still count as filling it.
    static let fillTolerance: Double = 2
    /// How far a window may have drifted from where F3 put it and still count as "in the frame".
    static let placedTolerance: Double = 4
    /// Share of the usable area "almost maximized" fills.
    static let almostMaximizeScale: Double = 0.9

    /// The managed display F3 sends a window to from `display`. An external monitor always wins
    /// over the built-in one, so F3 keeps toggling between the external frame and the MacBook
    /// even when the MacBook has a frame too: from a managed external, that external; otherwise
    /// the external used last, else the first managed external. The MacBook's own frame only
    /// when it is the only display with a frame. `managed`: the displays that have a frame.
    public static func f3Target(from display: DisplayInfo, managed: [DisplayInfo], lastUsedKey: String?) -> DisplayInfo? {
        let externals = managed.filter { !$0.isBuiltIn }
        if !display.isBuiltIn, externals.contains(where: { $0.identity == display.identity }) { return display }
        if !externals.isEmpty {
            return externals.first { $0.identity.key == lastUsedKey } ?? externals.first
        }
        return managed.first { $0.identity == display.identity } ?? managed.first
    }

    /// F3: anything that does not fill the frame goes into the frame; a window that fills it goes
    /// to the built-in display almost maximized (or back where it was, in clamshell mode).
    ///
    /// `placedByF3`: the frame the window actually took when F3 last put it into the frame, if
    /// known. Apps that keep an aspect ratio or have size limits (QuickTime Player, ...) never fill
    /// the frame exactly; if the window is still where F3 left it, it counts as in the frame.
    public static func f3(window: ScreenRect, frame: ScreenRect, builtInVisible: ScreenRect?, placedByF3: ScreenRect? = nil) -> F3Decision {
        let inFrame = Snapping.matches(window, frame, tolerance: fillTolerance)
            || placedByF3.map { Snapping.matches(window, $0, tolerance: placedTolerance) } == true
        guard inFrame else { return .toFrame(frame) }
        guard let builtInVisible else { return .restore }
        let almost = almostMaximized(in: builtInVisible)
        // Never a loop: if "the MacBook, almost maximized" is the frame itself, restore instead.
        if Snapping.matches(almost, frame, tolerance: fillTolerance) { return .restore }
        return .toBuiltIn(almost)
    }

    /// 90 % of the usable area, centred, on whole points.
    public static func almostMaximized(in visible: ScreenRect) -> ScreenRect {
        let s = almostMaximizeScale
        return ScreenRect(x: visible.midX - visible.width * s / 2, y: visible.midY - visible.height * s / 2,
                          width: visible.width * s, height: visible.height * s).alignedToPoints()
    }

    /// ⌃⌥← / ⌃⌥→ on a display without a frame: the left or right half of the almost-maximized
    /// area (maintainer, 2026-11-06: not edge to edge, macOS' own Fill already does the whole screen),
    /// `gap` between the two halves, so ⌃⌥⌫ and the two halves share one outline.
    public static func almostMaximizedHalf(_ half: Half, in visible: ScreenRect, gap: Double) -> ScreenRect {
        Self.half(half, of: almostMaximized(in: visible), gap: gap)
    }

    /// The left or right half of `area`, full height, `gap` between the two halves and none at
    /// the outer edges. In a frame the gap is `LayoutEngine.gap`; on a display without a frame
    /// see `almostMaximizedHalf`. Edges are floored to whole points, so the
    /// two halves never overlap.
    public static func half(_ half: Half, of area: ScreenRect, gap: Double = 0) -> ScreenRect {
        let g = gap.isFinite ? max(0, gap) : 0
        let width = max(0, (area.width - g) / 2)
        let x = half == .left ? area.minX : area.minX + width + g
        return ScreenRect(x: x, y: area.minY, width: width, height: area.height).alignedToPoints()
    }

    /// ⌃⌥↑ / ⌃⌥↓: the upper or lower half of `area`'s height, `gap` between the two. Only the
    /// height changes: `window` keeps its left edge and width (maintainer, 2026-12-23: "don't change the
    /// width … so I can do right and then up for the upper right corner").
    public static func verticalHalf(_ half: VerticalHalf, of area: ScreenRect, keeping window: ScreenRect, gap: Double = 0) -> ScreenRect {
        let g = gap.isFinite ? max(0, gap) : 0
        let height = max(0, (area.height - g) / 2)
        let y = half == .top ? area.minY : area.minY + height + g
        let rows = ScreenRect(x: area.minX, y: y, width: area.width, height: height).alignedToPoints()
        return ScreenRect(x: window.minX, y: rows.minY, width: window.width, height: rows.height)
    }

    /// Where a window its app keeps taller than such a half must stay: in the rows of `area`, and
    /// from left to right anywhere on the display, where it already is.
    public static func verticalHalfBounds(of area: ScreenRect, in visible: ScreenRect) -> ScreenRect {
        ScreenRect(x: visible.minX, y: area.minY, width: visible.width, height: area.height)
    }

    /// The window centred in `area`, keeping its size where it fits and shrinking where not
    /// (a shelf or tab window coming into the frame at its earlier size).
    public static func centered(_ size: ScreenSize, in area: ScreenRect) -> ScreenRect {
        let w = min(size.width, area.width), h = min(size.height, area.height)
        return ScreenRect(x: area.midX - w / 2, y: area.midY - h / 2, width: w, height: h).alignedToPoints()
    }
}
