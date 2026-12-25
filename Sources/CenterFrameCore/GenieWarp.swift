/// The geometry of the Genie funnel (SPEC §7): a still picture of a window cut into vertical strips
/// that pour into its tab (going behind it) or out of it (coming out). Pure; the app draws the strips.
public enum GenieWarp {
    /// How much later the strip furthest from the tab starts (a share of the whole movement).
    static let lag = 0.45

    /// Smooth start and end.
    public static func ease(_ t: Double) -> Double {
        let x = min(max(t, 0), 1)
        return x * x * (3 - 2 * x)
    }

    /// The frame of each of the `count` strips (left to right in the picture), in the same
    /// top-left space as `window` and `tab`. At `progress` 0 the strips tile the window; at 1
    /// every strip lies inside the tab. The strips nearest the tab (its outer edge) go first,
    /// the far ones follow; each strip eases in and out.
    public static func strips(window: ScreenRect, tab: ScreenRect, side: ShelfSide, count: Int, progress: Double) -> [ScreenRect] {
        guard count > 0 else { return [] }
        let p = min(max(progress, 0), 1)
        let n = Double(count)
        // How far along a point is, by its place across the window (0 = the tab's side).
        func local(_ position: Double) -> Double {
            let far = side.outerEdgeIsLeft ? position : 1 - position
            return ease((p - far * lag) / (1 - lag))
        }
        // The strips share their edges, so the picture never splits into gaps: each edge moves on
        // its own schedule, and a strip always spans from one edge to the next.
        let edges = (0...count).map { index -> Double in
            let t = local(Double(index) / n)
            let fromX = window.minX + window.width * Double(index) / n
            let toX = tab.minX + tab.width * Double(index) / n
            return fromX + (toX - fromX) * t
        }
        return (0..<count).map { index in
            let t = local((Double(index) + 0.5) / n)
            let height = window.height + (tab.height - window.height) * t
            let midY = window.midY + (tab.midY - window.midY) * t
            return ScreenRect(x: edges[index], y: midY - height / 2, width: edges[index + 1] - edges[index], height: height)
        }
    }

    /// The largest progress (0 = the window's end) at which every strip still lies within
    /// `tolerance` points of its place in the window: each of its four edges at most that far
    /// from where it is at progress 0. Found by bisection (the strips only move away as progress grows).
    public static func coveringProgress(window: ScreenRect, tab: ScreenRect, side: ShelfSide, count: Int, tolerance: Double) -> Double {
        guard count > 0 else { return 1 }
        let rest = strips(window: window, tab: tab, side: side, count: count, progress: 0)
        func deviation(_ progress: Double) -> Double {
            var worst = 0.0
            for (now, was) in zip(strips(window: window, tab: tab, side: side, count: count, progress: progress), rest) {
                worst = max(worst, abs(now.minX - was.minX), abs(now.maxX - was.maxX), abs(now.minY - was.minY), abs(now.maxY - was.maxY))
            }
            return worst
        }
        if deviation(1) <= tolerance { return 1 }
        var low = 0.0, high = 1.0
        for _ in 0..<40 {
            let mid = (low + high) / 2
            if deviation(mid) <= tolerance { low = mid } else { high = mid }
        }
        return low
    }

    /// When the real window may be put under a picture coming OUT of its tab, in seconds from the
    /// motion's start: the moment the picture is within `tolerance` of the window (`coveringProgress`),
    /// less `lead` (the time an Accessibility move takes to show), never before `minShare` of the
    /// motion and never after its end. `eased(t)` (0 → 1, non-decreasing over 0…duration) is the
    /// motion's curve; the picture's progress at t is `1 - eased(t)`.
    public static func handoverStart(window: ScreenRect, tab: ScreenRect, side: ShelfSide, count: Int, duration: Double,
                                     tolerance: Double, lead: Double, minShare: Double = 0.5,
                                     eased: (Double) -> Double) -> Double {
        guard duration > 0 else { return 0 }
        let covering = coveringProgress(window: window, tab: tab, side: side, count: count, tolerance: tolerance)
        var low = 0.0, high = duration
        if 1 - eased(0) <= covering {
            high = 0
        } else {
            for _ in 0..<40 {
                let mid = (low + high) / 2
                if 1 - eased(mid) <= covering { high = mid } else { low = mid }
            }
        }
        return min(max(high - lead, duration * minShare), duration)
    }
}
