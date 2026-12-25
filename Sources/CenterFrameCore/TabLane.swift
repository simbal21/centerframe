/// Tabs at the screen edge (SPEC §7): a window that waits out of sight is shown by a
/// tab in a lane near the display's outer edge. Every tab of a lane is the same height (140 pt, shrunk alike when the lane is short),
/// in the windows' order; hovering one brings its window out beside the lane at its tab-window size. The
/// lane is NOT reserved (SPEC §7): shelf windows use the full strip, and tabs
/// stand over the strip's outer margin at heights where no window is; with no such height left
/// the last ones go into an automatic "More" group (`TabGroupFan`). Pure geometry.
public enum TabLane {
    /// The lane's distance from the display's outer edge, its width, and the space to the column.
    static let laneInset: Double = 6
    public static let laneWidth: Double = 48
    static let laneGap: Double = 10
    static let tabGap: Double = 6
    /// Tab heights: never shorter than this (icon plus a bit), never taller than that.
    public static let minTab: Double = 72
    public static let maxTab: Double = 140
    /// The tab band on a monitor (SPEC §6): this share of a strip's height, centred in it.
    public static let bandShare: Double = 1.0 / 3
    /// A shelf part shorter than this holds no window.
    public static let minShelfPart: Double = 160

    /// The tab band of a strip: where unpinned tabs stand and no shelf window ever does. The whole
    /// strip with `allBehindTabs` (focus mode, the MacBook alone); otherwise a third of it, at
    /// least three tabs tall, centred.
    public static func tabBand(strip: ScreenRect, allBehindTabs: Bool) -> ScreenRect {
        guard !allBehindTabs else { return strip }
        let height = min(strip.height, max(strip.height * bandShare, 3 * minTab + 2 * tabGap))
        return ScreenRect(x: strip.minX, y: strip.midY - height / 2, width: strip.width, height: height)
    }

    /// The parts of a strip left for shelf windows: above and below the band, a `LayoutEngine.gap`
    /// away from it; a part shorter than `minShelfPart` is left out.
    public static func shelfParts(strip: ScreenRect, band: ScreenRect) -> [ScreenRect] {
        let upper = ScreenRect(x: strip.minX, y: strip.minY, width: strip.width, height: band.minY - LayoutEngine.gap - strip.minY)
        let lower = ScreenRect(x: strip.minX, y: band.maxY + LayoutEngine.gap, width: strip.width, height: strip.maxY - band.maxY - LayoutEngine.gap)
        return [upper, lower].filter { $0.height >= minShelfPart }
    }

    /// The part a frame belongs to: the one nearest its middle (the first on a tie); nil without parts.
    public static func part(of frame: ScreenRect, in parts: [ScreenRect]) -> ScreenRect? {
        func distance(_ part: ScreenRect) -> Double { max(part.minY - frame.midY, frame.midY - part.maxY, 0) }
        return parts.min { distance($0) < distance($1) }
    }

    /// The lane: a narrow column near the outer edge along the strip. `display` is the display's
    /// usable area (its visible frame), so a Dock standing on that side is never covered.
    public static func lane(strip: ScreenRect, side: ShelfSide, display: ScreenRect) -> ScreenRect {
        let x = side.outerEdgeIsLeft ? display.minX + laneInset : display.maxX - laneInset - laneWidth
        return ScreenRect(x: x, y: strip.minY, width: laneWidth, height: strip.height)
    }

    /// The tab heights of a lane: every tab the same height (`maxTab`), all shrunk alike when the lane is too short for them; the window's height does not matter (SPEC §7).
    static func tabHeights(lane: ScreenRect, heights: [Double]) -> [Double] {
        guard !heights.isEmpty else { return [] }
        let room = max(lane.height - tabGap * Double(heights.count - 1), 0)
        let each = min(maxTab, room / Double(heights.count))
        return heights.map { _ in each }
    }

    // MARK: Free placement and groups

    /// A group tab squeezed into a small free band may shrink down to this height.
    static let groupMinTab: Double = 56

    /// Where a set of tabs stands in a lane.
    public struct Arrangement: Equatable, Sendable {
        /// One rectangle per input tab (input order): its own tab, or its group's tab (every
        /// member of a group has the group tab's rectangle).
        public var rects: [ScreenRect]
        /// Every group in the lane: one the user made, or the automatic "More" group.
        public var groups: [Group]
        /// True only when not even a squeezed "More" group fits at a free height: it then stands
        /// over a window (the one unavoidable overlap). For the tests of that rule.
        var overWindow: Bool

        public struct Group: Equatable, Sendable {
            /// Indices into the input, in member order.
            public var members: [Int]
            /// The index of the input group it is; nil: an automatic group.
            public var source: Int?
            /// An automatic group of one app's tabs (its name); nil: a user group or "More".
            public var app: String?
            /// The group tab.
            public var rect: ScreenRect
            /// Where the members stand while the fan is open (member order).
            public var fan: TabGroupFan.Fan
        }

        /// The group a tab is in (index into `groups`) and its place there; nil when it stands alone.
        public func group(of index: Int) -> (group: Int, position: Int)? {
            for (number, group) in groups.enumerated() {
                if let position = group.members.firstIndex(of: index) { return (number, position) }
            }
            return nil
        }
    }

    /// The free heights of a lane: what is left between `blocked` ranges (shelf windows, other
    /// tabs), a tab gap kept from each. Top-down, as (low, high) extents a tab may occupy.
    static func freeBands(lane: ScreenRect, blocked: [ClosedRange<Double>]) -> [ClosedRange<Double>] {
        var free: [ClosedRange<Double>] = []
        var cursor = lane.minY
        for range in blocked.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            if range.lowerBound - tabGap > cursor { free.append(cursor...(range.lowerBound - tabGap)) }
            cursor = max(cursor, range.upperBound + tabGap)
        }
        if lane.maxY > cursor { free.append(cursor...lane.maxY) }
        return free
    }

    /// One tab in the lane's order: a single tab, or a group (members in member order).
    private struct Unit: Equatable {
        var members: [Int]
        var source: Int?
        var app: String?
    }

    /// Tabs as a group, centred on the lane's middle, in the order of `tops` (a tab without one
    /// comes after those with one, in input order). They stand at heights where no shelf window is
    /// (`avoiding`) and never on top of each other; when the lane is crowded they first shrink
    /// toward `minTab`. A group the user made (`groups`: indices in member order) is one tab, as
    /// tall as its tallest member's tab, where its first member in the order stands. As the one
    /// automatic case, when the tabs can't fit even at the minimum height, the last ones go into
    /// one automatic "More" group (see `Arrangement`). `heightsAreTabs`: the heights are tab
    /// heights already (mirrors), not window heights to scale.
    static func arrange(lane: ScreenRect, heights: [Double], tops: [Double?], avoiding blocked: [ClosedRange<Double>],
                        groups: [[Int]] = [], heightsAreTabs: Bool = false, fanArea: ClosedRange<Double>? = nil,
                        apps: [String?]? = nil, groupFirst: [Bool]? = nil) -> Arrangement {
        let count = heights.count
        guard count > 0 else { return Arrangement(rects: [], groups: [], overWindow: false) }
        var nominal: [Double] = heightsAreTabs ? heights.map { min(max($0, 1), lane.height) } : tabHeights(lane: lane, heights: heights)
        let bands = freeBands(lane: lane, blocked: blocked)
        var units = self.units(count: count, tops: tops, groups: groups)

        // Crowded (the tabs would not all fit at their minimum heights): first the tabs of one app
        // become a group of their own, `groupFirst` ones (mirrors) before the rest; only then "More".
        if let apps {
            let wanted = heightsAreTabs ? heights.map { min(max($0, 1), lane.height) } : heights.map { _ in maxTab }
            func crowded(_ list: [Unit]) -> Bool {
                placeUnits(list.map { unit in unit.members.map { min(wanted[$0], unit.members.count > 1 ? groupMinTab : minTab) }.max() ?? 0 },
                           lane: lane, bands: bands) == nil
            }
            var merged = false
            while crowded(units), let next = mergeByApp(units, apps: apps, first: groupFirst ?? []) {
                units = next
                merged = true
            }
            if merged {
                // Measured again: one tab per unit, as tall as its tallest member's.
                let unitHeights = units.map { $0.members.map { heights[$0] }.max() ?? 0 }
                let each = heightsAreTabs ? unitHeights.map { min(max($0, 1), lane.height) } : tabHeights(lane: lane, heights: unitHeights)
                for (unit, height) in zip(units, each) { for member in unit.members { nominal[member] = height } }
            }
        }

        func size(_ index: Int, grouped: Bool, _ scale: Double) -> Double {
            let hi = nominal[index], lo = min(hi, grouped ? groupMinTab : minTab)
            return lo + (hi - lo) * scale
        }
        /// A unit's tab height: a single tab's own; a group's tallest member's.
        func footprint(_ unit: Unit, _ scale: Double) -> Double {
            unit.members.map { size($0, grouped: unit.members.count > 1, scale) }.max() ?? 0
        }
        func place(_ list: [Unit], _ scale: Double) -> [Double]? {
            placeUnits(list.map { footprint($0, scale) }, lane: lane, bands: bands)
        }
        /// The last units as one "More" group (one unit alone stays what it was).
        func more(_ tail: ArraySlice<Unit>) -> Unit {
            tail.count == 1 ? tail[tail.startIndex] : Unit(members: tail.flatMap(\.members), source: nil)
        }

        var chosen = units
        var scale = 1.0
        var placed: [Double]?
        var overWindow = false
        if let fit = place(units, 1) {
            placed = fit
        } else if place(units, 0) != nil {
            var low = 0.0, high = 1.0
            for _ in 0..<14 {
                let mid = (low + high) / 2
                if place(units, mid) != nil { low = mid } else { high = mid }
            }
            scale = low
            placed = place(units, scale)
        } else {
            // Not even at the minimum: the last tabs go into "More", as few as possible.
            scale = 0
            for keep in stride(from: units.count - 2, through: 0, by: -1) {
                let candidate = Array(units[0..<keep]) + [more(units[keep...])]
                if let fit = place(candidate, 0) { chosen = candidate; placed = fit; break }
            }
            if placed == nil {
                // Nothing free is big enough: everything in one group, over a window.
                chosen = [more(units[...])]
                overWindow = true
                let print = footprint(chosen[0], 0)
                placed = [min(max(lane.midY - print / 2, lane.minY), max(lane.maxY - print, lane.minY))]
            }
        }

        var rects = Array(repeating: ScreenRect(x: lane.minX, y: lane.minY, width: lane.width, height: 0), count: count)
        var result: [Arrangement.Group] = []
        for (unit, top) in zip(chosen, placed ?? []) {
            let rect = ScreenRect(x: lane.minX, y: top, width: lane.width, height: footprint(unit, scale)).alignedToPoints()
            for index in unit.members { rects[index] = rect }
            guard unit.members.count > 1 else { continue }
            let fan = TabGroupFan.layout(group: rect, heights: unit.members.map { nominal[$0] }, area: fanArea ?? lane.minY...lane.maxY)
            result.append(Arrangement.Group(members: unit.members, source: unit.source, app: unit.app, rect: rect, fan: fan))
        }
        return Arrangement(rects: rects, groups: result, overWindow: overWindow)
    }

    /// The units with the tabs of one app made a group: the app with the most single tabs (two at
    /// least; a tab in a user group or a group already is none), among the `first` ones, else among
    /// all. The group stands where its first member stood. nil: nothing to merge.
    private static func mergeByApp(_ units: [Unit], apps: [String?], first: [Bool]) -> [Unit]? {
        for onlyFirst in [true, false] {
            func name(_ unit: Unit) -> String? {
                guard unit.members.count == 1, unit.source == nil, unit.app == nil, let index = unit.members.first, index < apps.count,
                      !onlyFirst || (index < first.count && first[index]) else { return nil }
                return apps[index]
            }
            var count: [String: Int] = [:]
            var order: [String] = []
            for unit in units {
                guard let app = name(unit) else { continue }
                if count[app] == nil { order.append(app) }
                count[app, default: 0] += 1
            }
            var best: String?
            for app in order where count[app]! >= 2 && (best == nil || count[app]! > count[best!]!) { best = app }
            guard let best else { continue }
            let members = units.filter { name($0) == best }.flatMap(\.members)
            var result: [Unit] = []
            var placed = false
            for unit in units {
                if name(unit) == best {
                    if !placed { result.append(Unit(members: members, source: nil, app: best)) }
                    placed = true
                } else {
                    result.append(unit)
                }
            }
            return result
        }
        return nil
    }

    /// The tabs as units in the lane's order: by the wished tops, the rest after them in input
    /// order; a user group (two members at least) is one unit where its first member comes.
    private static func units(count: Int, tops: [Double?], groups: [[Int]]) -> [Unit] {
        let order = Array(0..<count).sorted { a, b in
            let ka = (a < tops.count ? tops[a] : nil) ?? .infinity, kb = (b < tops.count ? tops[b] : nil) ?? .infinity
            return ka != kb ? ka < kb : a < b
        }
        var groupOf: [Int: Int] = [:]
        var cleaned: [Unit] = []
        for (source, group) in groups.enumerated() {
            var members: [Int] = []
            for member in group where member >= 0 && member < count && groupOf[member] == nil && !members.contains(member) {
                members.append(member)
            }
            guard members.count > 1 else { continue }
            for member in members { groupOf[member] = cleaned.count }
            cleaned.append(Unit(members: members, source: source))
        }
        var units: [Unit] = []
        var emitted: Set<Int> = []
        for index in order {
            if let group = groupOf[index] {
                if emitted.insert(group).inserted { units.append(cleaned[group]) }
            } else {
                units.append(Unit(members: [index], source: nil))
            }
        }
        return units
    }

    /// Tops for tabs of these heights (`prints`, in order): centred as a group, pushed around
    /// the blocked heights (`bands` are the free ones), order kept; nil when they can't fit.
    private static func placeUnits(_ prints: [Double], lane: ScreenRect, bands: [ClosedRange<Double>]) -> [Double]? {
        guard !bands.isEmpty else { return nil }
        // The latest legal top of each unit (packing from the bottom): the room the others need.
        var latest = Array(repeating: 0.0, count: prints.count)
        var band = bands.count - 1
        var limit = bands[band].upperBound
        for index in prints.indices.reversed() {
            while true {
                let candidate = limit - prints[index]
                if candidate >= bands[band].lowerBound - 0.01 { latest[index] = candidate; limit = candidate - tabGap; break }
                band -= 1
                if band < 0 { return nil }
                limit = bands[band].upperBound
            }
        }
        let total = prints.reduce(0, +) + tabGap * Double(prints.count - 1)
        var ideal = lane.midY - total / 2
        var result: [Double] = []
        var previousEnd = -Double.infinity
        for index in prints.indices {
            var best: Double?
            for band in bands {
                let low = max(band.lowerBound, previousEnd + tabGap), high = min(band.upperBound - prints[index], latest[index])
                guard low <= high + 0.01 else { continue }
                let candidate = min(max(ideal, low), max(high, low))
                if best == nil || abs(candidate - ideal) < abs(best! - ideal) { best = candidate }
            }
            let top = best ?? latest[index]
            result.append(top)
            previousEnd = top + prints[index]
            ideal += prints[index] + tabGap
        }
        return result
    }

    /// Tabs of windows from other displays that stand in this lane as well (every tab is reachable
    /// from every display): placed like the native ones, around the shelf windows and the native
    /// tabs already there, so nothing moves.
    public static func arrangeForeign(lane: ScreenRect, heights: [Double], tops: [Double?], windows: [ClosedRange<Double>],
                                      nativeTabs: [ScreenRect], groups: [[Int]] = [], fanArea: ClosedRange<Double>? = nil,
                                      apps: [String?]? = nil) -> Arrangement {
        // `heights` are the tabs' own heights (the native tabs of those windows): same size, same look.
        arrange(lane: lane, heights: heights, tops: tops, avoiding: windows + nativeTabs.map { $0.minY...$0.maxY },
                groups: groups, heightsAreTabs: true, fanArea: fanArea, apps: apps, groupFirst: apps.map { $0.map { _ in true } })
    }

    /// Vertical ranges of shelf windows that cross the lane (their frames, any card of a stack).
    public static func blockedRanges(lane: ScreenRect, windows: [ScreenRect]) -> [ClosedRange<Double>] {
        windows.filter { $0.minX < lane.maxX && $0.maxX > lane.minX && !$0.isEmpty }.map { $0.minY...$0.maxY }
    }

    /// The standard tab size (SPEC §7 "Tab-window size"): the MacBook preset, 40 % of the
    /// MacBook screen's width (480–960 pt) at 4:3. The same absolute size on every display.
    public static func standardSize(macBookWidth: Double) -> ScreenSize {
        let width = min(max((macBookWidth * standardShare).rounded(.down), standardWidths.lowerBound), standardWidths.upperBound)
        return ScreenSize(width: width, height: (width * ShelfStrip.aspect).rounded(.down))
    }
    static let standardShare: Double = 0.4
    static let standardWidths: ClosedRange<Double> = 480...960
    /// The MacBook width used while none was ever measured (the 16-inch preset).
    public static let defaultMacBookWidth: Double = 1728

    /// The size a window comes out of its tab at (SPEC §7 "Tab-window size"): its tab-window size
    /// (`size`: the standard tab size, or the size the user gave it while out), raised to its
    /// app's minimum, never larger than the usable area beside the lane.
    public static func revealSize(_ size: ScreenSize, minimum: ScreenSize?, visible: ScreenRect) -> ScreenSize {
        let room = ScreenSize(width: max(visible.width - laneInset - laneWidth - laneGap, 0), height: visible.height)
        return ScreenSize(width: min(max(size.width, minimum?.width ?? 0), room.width),
                          height: min(max(size.height, minimum?.height ?? 0), room.height))
    }

    /// The band a window out of its tab stands in, hovered or pinned: the usable area, `LayoutEngine.gap`
    /// from its top and bottom edges (menu bar, Dock). One bound for both, so a window hovered at the
    /// very top lands where it stays when pinned (maintainer, 2026-11-12: the top tab's window snapped
    /// down when pinned). Horizontally it is the usable area as it is.
    public static func outArea(visible: ScreenRect) -> ScreenRect {
        visible.insetBy(dx: 0, dy: LayoutEngine.gap)
    }

    /// Where a window comes out from its tab: beside the lane (`laneGap`), vertically centred on
    /// the tab, inside the usable area (`visible`; callers pass `outArea` for the vertical bound).
    public static func reveal(tab: ScreenRect, size: ScreenSize, lane: ScreenRect, side: ShelfSide, visible: ScreenRect) -> ScreenRect {
        let x = side.outerEdgeIsLeft ? lane.maxX + laneGap : lane.minX - laneGap - size.width
        let rect = ScreenRect(x: x, y: tab.midY - size.height / 2, width: size.width, height: size.height)
        return rect.movedInside(visible).alignedToPoints()
    }
}
