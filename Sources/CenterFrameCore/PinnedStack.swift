/// Several windows pinned out of their tabs in one lane (SPEC §7 "Pinned"). Each keeps its size;
/// they stand one below the other, `gap` apart, never overlapping and never past the usable area,
/// in the order of their middles. The window placed or dragged last (the anchor) stays where it
/// was wished as far as the others still fit; the others move aside just enough, away from it
/// (like the shelf's calm placement). `fixed` ranges (windows pinned out of another display's
/// mirror tabs here) are never crossed or moved: during a drag a window stops at one as at the
/// edge (`Item.from`). Only the vertical axis counts. Pure.
public enum PinnedStack {
    /// Space between two pinned windows.
    public static let gap: Double = 8

    /// One pinned window: its height and where its top is wished. `from`: during a drag, its top
    /// when the drag began; it stays on that side of every fixed range (it stops there, as at the
    /// edge, and is never carried across). nil: the side its wished middle lies on.
    public struct Item: Equatable, Sendable {
        public var height: Double
        public var top: Double
        public var from: Double?

        public init(height: Double, top: Double, from: Double? = nil) {
            self.height = height
            self.top = top
            self.from = from
        }

        var middle: Double { top + height / 2 }
        /// The middle that decides which side of the fixed ranges it stands on.
        var side: Double { (from ?? top) + height / 2 }
    }

    /// The tops (input order), or nil when the windows do not fit at their sizes.
    public static func arrange(_ items: [Item], in area: ClosedRange<Double>, fixed: [ClosedRange<Double>] = [],
                               anchor: Int? = nil, gap: Double = gap) -> [Double]? {
        guard !items.isEmpty else { return [] }
        let segments = freeSegments(area, fixed: fixed, gap: gap)
        let sortedFixed = fixed.sorted { $0.lowerBound < $1.lowerBound }
        // Each window stays between the fixed ranges its middle lies between (during a drag: its
        // middle when the drag began).
        var groups = Array(repeating: [Int](), count: segments.count)
        for index in items.indices {
            let middle = items[index].side
            groups[sortedFixed.filter { ($0.lowerBound + $0.upperBound) / 2 < middle }.count].append(index)
        }
        var tops = items.map(\.top)
        for (segment, members) in zip(segments, groups) where !members.isEmpty {
            let order = members.sorted {
                items[$0].middle != items[$1].middle ? items[$0].middle < items[$1].middle : ($0 == anchor || ($1 != anchor && $0 < $1))
            }
            guard let packed = pack(order.map { items[$0] }, lo: segment.lo, hi: segment.hi,
                                    anchor: anchor.flatMap { order.firstIndex(of: $0) }, gap: gap) else { return nil }
            for (index, top) in zip(order, packed) { tops[index] = top }
        }
        return tops
    }

    /// The heights of windows that share `room` when they do not all fit at their own: one factor
    /// for all (found in 14 halvings), a window that reaches its floor staying there. They keep
    /// their own heights when those fit. nil when even the floors with the gaps do not fit.
    public static func fitScale(heights: [Double], floors: [Double], room: Double, gap: Double) -> [Double]? {
        guard !heights.isEmpty else { return [] }
        let gaps = gap * Double(heights.count - 1)
        let lows = zip(heights, floors).map { min($0, $1) }
        func scaled(_ factor: Double) -> [Double] { zip(heights, lows).map { max($0 * factor, $1) } }
        func total(_ factor: Double) -> Double { scaled(factor).reduce(0, +) + gaps }
        guard total(0) <= room + 0.01 else { return nil }
        if total(1) <= room + 0.01 { return heights }
        var low = 0.0, high = 1.0
        for _ in 0..<14 {
            let mid = (low + high) / 2
            if total(mid) <= room + 0.01 { low = mid } else { high = mid }
        }
        return scaled(low).map { $0.rounded(.down) }
    }

    /// What stays pinned when room runs out (a display change, the usable area shrinking, one
    /// more pin): the windows `gap` apart; else touching (`squeezed`); else, with `floors` (the
    /// least each may shrink to), all of them smaller together (`fitScale`; `heights` holds the
    /// new height of each that shrank); else the oldest (`ages`, smaller is older)
    /// goes back behind its tab, one at a time. The anchor (else the newest) never goes: alone and
    /// still without room beside the fixed ranges, it stands inside the area over them. Returns
    /// the tops of those kept (by input index) and the ones that go.
    public static func keep(_ items: [Item], ages: [Int], in area: ClosedRange<Double>, fixed: [ClosedRange<Double>] = [],
                            anchor: Int? = nil, floors: [Double]? = nil)
        -> (tops: [Int: Double], dropped: [Int], squeezed: Bool, heights: [Int: Double]) {
        var kept = Array(items.indices)
        var dropped: [Int] = []
        let keeper = anchor ?? items.indices.max { (ages[$0], $0) < (ages[$1], $1) }
        while !kept.isEmpty {
            let wanted = kept.map { items[$0] }
            let local = anchor.flatMap { kept.firstIndex(of: $0) }
            if let tops = arrange(wanted, in: area, fixed: fixed, anchor: local) {
                return (Dictionary(uniqueKeysWithValues: zip(kept, tops)), dropped, false, [:])
            }
            if let tops = arrange(wanted, in: area, fixed: fixed, anchor: local, gap: 0) {
                return (Dictionary(uniqueKeysWithValues: zip(kept, tops)), dropped, true, [:])
            }
            if let floors {
                let room = area.upperBound - area.lowerBound - fixed.reduce(0) { $0 + ($1.upperBound - $1.lowerBound) + 2 * gap }
                if let fitted = fitScale(heights: wanted.map(\.height), floors: kept.map { floors[$0] }, room: room, gap: gap) {
                    let smaller = zip(wanted, fitted).map { Item(height: $1, top: $0.top, from: $0.from) }
                    if let tops = arrange(smaller, in: area, fixed: fixed, anchor: local) {
                        let shrunk = zip(kept, zip(wanted, fitted)).filter { $1.1 < $1.0.height - 0.5 }.map { ($0, $1.1) }
                        return (Dictionary(uniqueKeysWithValues: zip(kept, tops)), dropped, false, Dictionary(uniqueKeysWithValues: shrunk))
                    }
                }
            }
            guard let goes = kept.filter({ $0 != keeper }).min(by: { (ages[$0], $0) < (ages[$1], $1) }) else { break }
            kept.removeAll { $0 == goes }
            dropped.append(goes)
        }
        guard let keeper else { return ([:], dropped, false, [:]) }
        let item = items[keeper]
        let top = max(min(item.top, area.upperBound - item.height), area.lowerBound)
        return ([keeper: top], dropped, true, [:])
    }

    /// Where a window may come out on hover while others are pinned (SPEC §7, maintainer 2026-11-05):
    /// only in the free gap its wished middle lies in, moved within that gap as needed, never
    /// pushing anything. nil: no such gap holds it.
    public static func inGap(height: Double, top: Double, occupied: [ClosedRange<Double>], in area: ClosedRange<Double>) -> Double? {
        let middle = top + height / 2
        guard let segment = freeSegments(area, fixed: occupied, gap: gap).first(where: { $0.lo <= middle && middle <= $0.hi }),
              segment.hi - segment.lo >= height - 0.01 else { return nil }
        return min(max(top, segment.lo), segment.hi - height)
    }

    /// A pinned window's tab: centred on its window, inside the lane.
    public static func tab(centredOn window: ScreenRect, height: Double, lane: ScreenRect) -> ScreenRect {
        let h = min(height, lane.height)
        let top = min(max(window.midY - h / 2, lane.minY), lane.maxY - h)
        return ScreenRect(x: lane.minX, y: top, width: lane.width, height: h).alignedToPoints()
    }

    /// The height of a pinned window's tab: the height every tab has (`TabLane.maxTab`), never taller than its window.
    public static func tabHeight(window height: Double) -> Double {
        min(max(height, TabLane.minTab), TabLane.maxTab)
    }

    // MARK: Inside

    private struct Segment {
        var lo: Double
        var hi: Double
    }

    /// The area without the fixed ranges (each kept `gap` away), top-down; empty ones too, so
    /// there is one segment more than fixed ranges.
    private static func freeSegments(_ area: ClosedRange<Double>, fixed: [ClosedRange<Double>], gap: Double) -> [Segment] {
        var result: [Segment] = []
        var cursor = area.lowerBound
        for range in fixed.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            result.append(Segment(lo: cursor, hi: max(cursor, min(range.lowerBound - gap, area.upperBound))))
            cursor = max(cursor, range.upperBound + gap)
        }
        result.append(Segment(lo: min(cursor, area.upperBound), hi: area.upperBound))
        return result
    }

    /// Tops for windows in this order inside `lo…hi`: the anchor where wished (held in so the
    /// others fit above and below it), the others pushed away from it just enough; then all
    /// pulled inside from the bottom and from the top. nil when they do not fit.
    private static func pack(_ items: [Item], lo: Double, hi: Double, anchor: Int?, gap: Double) -> [Double]? {
        let heights = items.map(\.height)
        let need = heights.reduce(0, +) + gap * Double(items.count - 1)
        guard need <= hi - lo + 0.01 else { return nil }
        var tops = items.map(\.top)
        if let anchor {
            let above = heights[..<anchor].reduce(0, +) + gap * Double(anchor)
            let below = heights[(anchor + 1)...].reduce(0, +) + gap * Double(items.count - 1 - anchor)
            tops[anchor] = min(max(tops[anchor], lo + above), hi - below - heights[anchor])
            var cursor = tops[anchor] + heights[anchor] + gap
            for index in (anchor + 1)..<items.count {
                tops[index] = max(tops[index], cursor)
                cursor = tops[index] + heights[index] + gap
            }
            cursor = tops[anchor] - gap
            for index in (0..<anchor).reversed() {
                tops[index] = min(tops[index], cursor - heights[index])
                cursor = tops[index] - gap
            }
        } else {
            var cursor = -Double.infinity
            for index in items.indices {
                tops[index] = max(tops[index], cursor)
                cursor = tops[index] + heights[index] + gap
            }
        }
        var limit = hi
        for index in items.indices.reversed() {
            tops[index] = min(tops[index], limit - heights[index])
            limit = tops[index] - gap
        }
        var floor = lo
        for index in items.indices {
            tops[index] = max(tops[index], floor)
            floor = tops[index] + heights[index] + gap
        }
        return tops
    }
}
