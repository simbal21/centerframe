/// A tab group's fan (SPEC §7 "Groups"): hovering a group tab slides its member tabs out of it,
/// upward, one above the other in member order (the first member on top), or downward when the
/// usable height above does not hold them. Pure geometry and the timings; the app animates.
public enum TabGroupFan {
    /// Space between the group tab and the first member, and between members.
    public static let gap: Double = TabLane.tabGap
    /// Members shrink alike down to this height when the fan does not fit at their own height.
    public static let minMember: Double = 56
    /// Each member starts this much after the one nearer the group tab (a tiny stagger).
    public static let stagger: Double = 0.025
    /// The fan closes this long after the mouse left the group tab and the fan.
    public static let closeDelay: Double = TabAutoHide.awayDelay
    /// Margin around group tab and fan inside which the mouse keeps the fan open.
    public static let margin: Double = 8

    public struct Fan: Equatable, Sendable {
        /// Whether the members stand above the group tab (else below).
        public var upward: Bool
        /// One rect per member, in member order (top-down either way).
        public var rects: [ScreenRect]

        public init(upward: Bool, rects: [ScreenRect]) {
            self.upward = upward
            self.rects = rects
        }
    }

    /// Where the members stand while the fan is open. `heights`: each member's own tab height
    /// (as a tab of its own); `area`: the usable height the fan may use (the lane's).
    /// Up when it fits above, else down when it fits below; when neither side holds it, the
    /// roomier side, with every member shrunk alike (down to `minMember`), kept inside `area`.
    public static func layout(group: ScreenRect, heights: [Double], area: ClosedRange<Double>) -> Fan {
        guard !heights.isEmpty else { return Fan(upward: true, rects: []) }
        func need(_ list: [Double]) -> Double { list.reduce(0, +) + gap * Double(list.count) }
        let above = group.minY - area.lowerBound, below = area.upperBound - group.maxY
        var sizes = heights.map { max($0, 1) }
        let upward: Bool
        if need(sizes) <= above + 0.01 {
            upward = true
        } else if need(sizes) <= below + 0.01 {
            upward = false
        } else {
            upward = above >= below
            let room = max(upward ? above : below, 0) - gap * Double(sizes.count)
            let total = sizes.reduce(0, +)
            let floor = sizes.map { min($0, minMember) }
            if total > room {
                // Shrink alike, never below the floor.
                let scale = max(room, 0) / total
                sizes = zip(sizes, floor).map { max($0 * scale, $1) }
            }
        }
        var rects: [ScreenRect] = []
        if upward {
            var bottom = group.minY - gap
            for height in sizes.reversed() {
                rects.insert(ScreenRect(x: group.minX, y: bottom - height, width: group.width, height: height), at: 0)
                bottom -= height + gap
            }
            // Never above the area: the whole fan moves down (it may then cover the group tab).
            if let top = rects.first?.minY, top < area.lowerBound {
                rects = rects.map { ScreenRect(x: $0.minX, y: $0.minY + area.lowerBound - top, width: $0.width, height: $0.height) }
            }
        } else {
            var top = group.maxY + gap
            for height in sizes {
                rects.append(ScreenRect(x: group.minX, y: top, width: group.width, height: height))
                top += height + gap
            }
            if let end = rects.last?.maxY, end > area.upperBound {
                rects = rects.map { ScreenRect(x: $0.minX, y: $0.minY - (end - area.upperBound), width: $0.width, height: $0.height) }
            }
        }
        return Fan(upward: upward, rects: rects.map { $0.alignedToPoints() })
    }

    /// Where the lane's other tabs stand while a fan is open (maintainer, 2026-11-05: the fan "must not
    /// just cover the other tabs"): a tab the fan and its group tab would cover, or come closer to
    /// than the tab gap, is pushed away from the group tab along the lane, keeping the tab gap and
    /// pushing the next one on if need be (tabs above the group tab upward, those below downward).
    /// A tab that would be pushed past the end of `area` steps aside instead (nil: it slides past
    /// the edge like a tucked tab). `others`: the lane's other tabs where they stand, any order.
    /// `anchored`: per tab, whether it never moves (a pinned window's tab stays on its window,
    /// SPEC §7 "Pinned"); the others make room around those, past them if need be.
    /// Returns one entry per input; a tab not in the way keeps its rect.
    public static func makeRoom(fan: [ScreenRect], group: ScreenRect, others: [ScreenRect], anchored: [Bool] = [],
                                area: ClosedRange<Double>) -> [ScreenRect?] {
        let span = ScreenRect.union(of: fan + [group]) ?? group
        var result: [ScreenRect?] = others
        func isAnchored(_ index: Int) -> Bool { index < anchored.count && anchored[index] }
        let fixed = others.indices.filter(isAnchored).map { others[$0] }
        func clash(_ top: Double, _ height: Double) -> ScreenRect? {
            fixed.first { $0.minY - gap < top + height - 0.01 && top < $0.maxY + gap - 0.01 }
        }
        let above = others.indices.filter { others[$0].midY < group.midY }.sorted { others[$0].maxY > others[$1].maxY }
        var limit = span.minY - gap
        for index in above {
            let rect = others[index]
            guard !isAnchored(index), rect.maxY > limit + 0.01 else {
                limit = min(limit, rect.minY - gap)
                continue
            }
            var top = limit - rect.height
            // Past a pinned window's tab, never over it.
            while let pinned = clash(top, rect.height) { top = pinned.minY - gap - rect.height }
            guard top >= area.lowerBound - 0.01 else {
                result[index] = nil
                continue
            }
            result[index] = ScreenRect(x: rect.minX, y: top, width: rect.width, height: rect.height).alignedToPoints()
            limit = top - gap
        }
        let below = others.indices.filter { others[$0].midY >= group.midY }.sorted { others[$0].minY < others[$1].minY }
        limit = span.maxY + gap
        for index in below {
            let rect = others[index]
            guard !isAnchored(index), rect.minY < limit - 0.01 else {
                limit = max(limit, rect.maxY + gap)
                continue
            }
            var top = limit
            while let pinned = clash(top, rect.height) { top = pinned.maxY + gap }
            guard top + rect.height <= area.upperBound + 0.01 else {
                result[index] = nil
                continue
            }
            result[index] = ScreenRect(x: rect.minX, y: top, width: rect.width, height: rect.height).alignedToPoints()
            limit = top + rect.height + gap
        }
        return result
    }

    /// Whether an open fan stays open: the mouse is on the group tab or the fan (plus `margin`),
    /// or the gap between them. A member's window out keeps it open as well (the app's check).
    public static func staysOpen(mouse: ScreenPoint, group: ScreenRect, fan: [ScreenRect], margin: Double = margin) -> Bool {
        let all = ScreenRect.union(of: fan + [group]) ?? group
        return all.insetBy(dx: -margin, dy: -margin).contains(mouse)
    }

    /// When member `index` starts sliding, counted from the member nearest the group tab.
    public static func delay(of index: Int, count: Int, upward: Bool) -> Double {
        let fromTab = upward ? count - 1 - index : index
        return Double(max(fromTab, 0)) * stagger
    }
}

/// Making a group by dragging (SPEC §7 "Groups"): a tab dragged onto another tab and held still
/// there arms it (like folders on the iPhone); let go while armed, the two make a group, or the
/// dragged tab joins the target's group. Pure geometry; the app runs the clock.
public enum TabGroupDrop {
    /// How long the dragged tab is held still on the target before it is armed.
    public static let holdDelay: Double = 0.5
    /// Within this distance of where the hold began, the tab counts as held still.
    public static let stillness: Double = 6
    /// Only the middle of a target counts (this share of its height is cut off at top and
    /// bottom): near its edges the drag reorders, as before.
    static let edgeShare: Double = 0.25

    /// The tab (index into `shown`: the lane's tabs where they stand now, top-down) whose middle
    /// the dragged tab's centre is over; never the dragged one, never one `allowed` refuses.
    public static func target(shown: [ScreenRect], dragged: Int, centerY: Double, allowed: (Int) -> Bool = { _ in true }) -> Int? {
        for (index, rect) in shown.enumerated() where index != dragged && allowed(index) {
            let cut = rect.height * edgeShare
            if centerY >= rect.minY + cut, centerY <= rect.maxY - cut { return index }
        }
        return nil
    }

    /// Whether the cursor is still held still since the hold began.
    public static func isHeldStill(_ cursor: ScreenPoint, since anchor: ScreenPoint) -> Bool {
        let dx = cursor.x - anchor.x, dy = cursor.y - anchor.y
        return (dx * dx + dy * dy).squareRoot() <= stillness
    }
}

extension TabLane {
    /// Per input tab of an arrangement, its group mark (nil for a tab of its own). `ids`: the
    /// user group IDs, in the order the groups were given to `arrange`.
    public static func marks(_ arranged: Arrangement, ids: [Int]) -> [TabGroupMark?] {
        var marks = [TabGroupMark?](repeating: nil, count: arranged.rects.count)
        for group in arranged.groups {
            let id: TabGroupID = group.app.map { TabGroupID.app($0) }
                ?? group.source.flatMap { $0 < ids.count ? TabGroupID.user(ids[$0]) : nil } ?? .more
            for (position, index) in group.members.enumerated() where index < marks.count && position < group.fan.rects.count {
                marks[index] = TabGroupMark(id: id, position: position, member: group.fan.rects[position], upward: group.fan.upward)
            }
        }
        return marks
    }
}
