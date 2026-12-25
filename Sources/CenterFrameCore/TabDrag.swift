/// Dragging a tab (SPEC §7): up or down in its lane reorders it (like tabs in Safari or icons in
/// the Dock: the tab follows the mouse, its neighbours slide out of the way, and it swaps places
/// with a neighbour once its centre passes the neighbour's middle); away from the edge tears its
/// window out. Pure geometry.
public enum TabDrag {
    public struct Plan: Equatable, Sendable {
        /// The new order: indices into the input, top-down.
        public var order: [Int]
        /// Per input index, the top it rests at in that order. For the dragged tab, where it lands
        /// if let go now; the others have slid out of its way.
        public var tops: [Double]
        public var changed: Bool
    }

    /// `rests`: the tabs' places top-down before the drag (never overlapping). `dragged`: the
    /// index being dragged, `draggedMidY`: the middle of the dragged tab now.
    public static func reorder(rests: [ScreenRect], dragged: Int, draggedMidY: Double) -> Plan {
        let count = rests.count
        var tops = rests.map(\.minY)
        guard dragged >= 0, dragged < count else { return Plan(order: Array(0..<count), tops: tops, changed: false) }
        // Where it belongs: after every neighbour whose middle it has passed.
        let target = (0..<count).filter { $0 != dragged && rests[$0].midY < draggedMidY }.count
        var order = Array(0..<count)
        order.remove(at: dragged)
        order.insert(dragged, at: target)
        let gap = TabLane.tabGap
        if target > dragged {
            // Down: the passed neighbours move up into the vacated place, one after the other.
            var top = rests[dragged].minY
            for index in (dragged + 1)...target {
                tops[index] = top
                top += rests[index].height + gap
            }
            tops[dragged] = rests[target].maxY - rests[dragged].height
        } else if target < dragged {
            // Up: they move down, the nearest one first.
            var bottom = rests[dragged].maxY
            for index in stride(from: dragged - 1, through: target, by: -1) {
                tops[index] = bottom - rests[index].height
                bottom = tops[index] - gap
            }
            tops[dragged] = rests[target].minY
        }
        return Plan(order: order, tops: tops, changed: target != dragged)
    }

    // MARK: A pinned tab carries its window

    /// How far a pinned tab gives past where its window meets the edge of the usable area (or
    /// another pinned window that can be pushed no further): a little, like a rubber wall, and
    /// on release it stays at that limit (SPEC §7 "Pinned").
    public static let pinnedGive: Double = 24
    /// Apple's scroll-view constant: past the limit a pull of `x` moves `d·(1 − 1/(x·0.55/d + 1))`.
    static let rubberConstant: Double = 0.55

    /// `value` held inside `range` by a rubber band: past either end it gives less and less, never
    /// more than `dimension`.
    public static func rubberBand(_ value: Double, within range: ClosedRange<Double>, dimension: Double = pinnedGive) -> Double {
        func resist(_ x: Double) -> Double { dimension * (1 - 1 / (x * rubberConstant / dimension + 1)) }
        if value < range.lowerBound { return range.lowerBound - resist(range.lowerBound - value) }
        if value > range.upperBound { return range.upperBound + resist(value - range.upperBound) }
        return value
    }

    /// A tab dragged this far away from its edge (horizontally) tears its window out.
    public static let tearOutDistance: Double = 60

    /// Whether a tab drag from `startX` to `currentX` is a tear-out: away from the display's
    /// outer edge by more than `tearOutDistance`. Moving toward the edge or only up and down is not.
    public static func isTearOut(startX: Double, currentX: Double, side: ShelfSide) -> Bool {
        let away = side.outerEdgeIsLeft ? currentX - startX : startX - currentX
        return away > tearOutDistance
    }

    /// Where a torn-out window lands: its top-left corner at the drop point, at its tab-window
    /// size or its app's minimum if larger (SPEC §7; shrunk to the usable area if larger still),
    /// moved inside the usable area. With the minimum counted, an app that keeps a larger size
    /// cannot grow past the edge it was dropped near.
    public static func tearOutRect(drop: ScreenPoint, size: ScreenSize, minimum: ScreenSize? = nil, visible: ScreenRect) -> ScreenRect {
        let wanted = ScreenSize(width: max(size.width, minimum?.width ?? 0), height: max(size.height, minimum?.height ?? 0))
        let fitted = ScreenSize(width: min(wanted.width, visible.width), height: min(wanted.height, visible.height))
        return ScreenRect(origin: drop, size: fitted).movedInside(visible).alignedToPoints()
    }
}
