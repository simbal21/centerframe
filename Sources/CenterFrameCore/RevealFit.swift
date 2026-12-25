/// The size a window really takes out of its tab (SPEC §7 "Tab-window size", "Genie funnel"). Apps
/// keep their own minimums (Calendar asked for 691 × 518 lands at 900 × 518, Spotify at 800 × 600),
/// so the picture must pour out to the size the window will really have, or it snaps at the
/// handover. Pure; the app reads the sizes.
///
/// What an app keeps at least out of its tab (its "out minimum") is learned two ways: the window is
/// asked for its out size while it still waits in the hiding corner (when it waits there at another
/// size, e.g. its card changed), before its picture pours out (the app applies its minimum at
/// once), and from where it really landed.
/// It is kept apart from the column minimum (`MinimumLearning`, fact 102): it only ever sizes a
/// window coming out of its tab, never sends a column window behind one.
public enum RevealFit {
    /// Slack when comparing a read with what was asked (rounding by the app).
    static let slack: Double = 1

    /// Per axis the larger of two floors (either may be unknown).
    public static func floor(_ a: ScreenSize?, _ b: ScreenSize?) -> ScreenSize? {
        guard let a else { return b }
        guard let b else { return a }
        return ScreenSize(width: max(a.width, b.width), height: max(a.height, b.height))
    }

    /// The size the window really has after being asked for `asked`: per axis, a read larger than
    /// asked is the app's own size; otherwise the asked one (an app still growing, or one that
    /// read a hair smaller, takes the asked size). No read: the asked size.
    public static func outSize(asked: ScreenSize, read: ScreenSize?) -> ScreenSize {
        guard let read else { return asked }
        return ScreenSize(width: read.width > asked.width + slack ? read.width : asked.width,
                          height: read.height > asked.height + slack ? read.height : asked.height)
    }

    /// No window comes out of its tab smaller than this, nor smaller than half what it was asked
    /// on either axis: such a "landing" is a frame read mid-move (or a window an older build parked
    /// shrunk, a bare title bar of 87 × 33), and teaches nothing.
    static let smallestLanding = ScreenSize(width: 160, height: 100)

    /// Whether a picture of a window at `picture` would show stretched at `shown`: the proportions
    /// differ by more than 2 %. Then it is taken again at the size the window waits at (maintainer,
    /// 2026-12-23: the first time out of a new tab the window looked distorted).
    public static func distorts(_ picture: ScreenSize, shownAt shown: ScreenSize) -> Bool {
        guard picture.width > 0, picture.height > 0, shown.width > 0, shown.height > 0 else { return true }
        return abs((shown.width / picture.width) / (shown.height / picture.height) - 1) > 0.02
    }

    /// What to remember as the out minimum once the window was asked for `asked` and has `landed`:
    /// per axis, landed larger than asked is the app's minimum; landed smaller than the floor on
    /// record proves that floor wrong (it is lowered to what the app took); else the record stays.
    /// A landing too small to be a real out size (`smallestLanding`) keeps the record as it is.
    /// nil: nothing known.
    public static func learned(asked: ScreenSize, landed: ScreenSize, known: ScreenSize?) -> ScreenSize? {
        guard landed.width >= max(smallestLanding.width, asked.width / 2),
              landed.height >= max(smallestLanding.height, asked.height / 2) else { return known }
        func axis(_ asked: Double, _ landed: Double, _ known: Double?) -> Double? {
            if landed > asked + slack { return landed }
            if let known, landed + slack < known { return landed }
            return known
        }
        let w = axis(asked.width, landed.width, known?.width)
        let h = axis(asked.height, landed.height, known?.height)
        guard w != nil || h != nil else { return nil }
        return ScreenSize(width: w ?? 0, height: h ?? 0)
    }

    /// `target` (where the layout put the window beside its lane) grown to at least `size`, the way
    /// `TabLane.reveal` places it: the edge beside the lane stays (left lane: its left edge; right
    /// lane: its right edge), vertically centred on `middle` (its tab's middle; nil: its own),
    /// never larger than the room beside the lane, inside the usable area, on whole points. So the
    /// next layout, which knows the size, puts it exactly there. Never shrinks it.
    public static func grown(_ target: ScreenRect, to size: ScreenSize, side: ShelfSide, visible: ScreenRect,
                             middle: Double? = nil) -> ScreenRect {
        let wanted = ScreenSize(width: max(target.width, size.width), height: max(target.height, size.height))
        guard wanted.width > target.width + slack || wanted.height > target.height + slack else { return target }
        let fit = TabLane.revealSize(wanted, minimum: nil, visible: visible)
        let width = max(fit.width, target.width), height = max(fit.height, target.height)
        let x = side.outerEdgeIsLeft ? target.minX : target.maxX - width
        return ScreenRect(x: x, y: (middle ?? target.midY) - height / 2, width: width, height: height).movedInside(visible).alignedToPoints()
    }
}
