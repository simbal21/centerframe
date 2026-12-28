/// The MacBook on its own (SPEC §3, §11): "tabs only, left". On the built-in display without a
/// frame, every shelved window waits behind a tab at the left edge; there are no visible strips.
/// The left "strip" is a narrow virtual zone (the tab lane plus the gap to a window out of its
/// tab). While a window is moved, a drop box at the left edge says "release here and it becomes a
/// tab". Pure geometry.
public enum TabsOnly {
    /// The virtual strip: tab lane inset (6) + lane (48) + gap (10).
    static let stripWidth: Double = TabLane.laneInset + TabLane.laneWidth + TabLane.laneGap

    /// The zone the built-in display's left shelf stands for: full usable height at the left edge.
    public static func strip(display: DisplayInfo) -> ScreenRect {
        ScreenRect(x: display.visibleFrame.minX, y: display.visibleFrame.minY,
                   width: stripWidth, height: display.visibleFrame.height)
    }

    /// The layout of a display without a frame: one side zone (left), nothing else. `frameSize`
    /// is zero and `frame` is nil, so nothing takes it for a place to fill.
    public static func layout(display: DisplayInfo) -> LayoutResult {
        LayoutResult(zones: [Zone(id: .left, rect: strip(display: display).alignedToPoints())],
                     frameSize: ScreenSize(width: 0, height: 0))
    }

    // MARK: Drop box (while a window is moved)

    public static let dropBoxSize = ScreenSize(width: 64, height: 160)
    /// Gap between the display's left edge and the box.
    static let dropBoxMargin: Double = 8
    /// The box grows by this much when the cursor is in it (10 %).
    public static let dropBoxHighlightScale: Double = 1.1
    /// How far beyond the box the cursor still counts as in it (easier to hit than to see).
    static let dropBoxReach: Double = 12
    /// With macOS edge tiling on, a release in the box waits this long before parking, so macOS
    /// doesn't tile the window at the same time.
    public static let edgeTilingWait: Double = 0.45

    /// The box: at the outer edge of the usable area (beside a Dock there, never over it),
    /// vertically centred in it. The MacBook has one on the left, a monitor one per side zone.
    public static func dropBox(display: DisplayInfo, side: ShelfSide = .left) -> ScreenRect {
        let v = display.visibleFrame
        return ScreenRect(x: side.outerEdgeIsLeft ? v.minX + dropBoxMargin : v.maxX - dropBoxMargin - dropBoxSize.width, y: v.midY - dropBoxSize.height / 2,
                          width: dropBoxSize.width, height: dropBoxSize.height).alignedToPoints()
    }

    /// Whether a release at `point` lands in the box: the box plus `dropBoxReach`, reaching to
    /// the display's edge on its side (a cursor pushed against the edge still counts).
    public static func isOverDropBox(_ point: ScreenPoint, display: DisplayInfo, side: ShelfSide = .left) -> Bool {
        let box = dropBox(display: display, side: side)
        let minX = side.outerEdgeIsLeft ? display.frame.minX : box.minX - dropBoxReach
        let maxX = side.outerEdgeIsLeft ? box.maxX + dropBoxReach : display.frame.maxX
        let reach = ScreenRect(x: minX, y: box.minY - dropBoxReach, width: maxX - minX, height: box.height + 2 * dropBoxReach)
        return reach.contains(point)
    }

    // MARK: Mini player

    /// Where a music app's mini player stands on the MacBook alone (SPEC §10): a real window just
    /// right of the tab lane, near the top of the usable area, inside it. No tab.
    public static func miniPlayerFrame(size: ScreenSize, visible: ScreenRect) -> ScreenRect {
        ScreenRect(x: visible.minX + stripWidth + 8, y: visible.minY + 12, width: size.width, height: size.height)
            .movedInside(visible).alignedToPoints()
    }
}
