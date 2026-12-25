/// Drag-to-snap decisions on a managed monitor (SPEC §4). Pure functions over zones; no window
/// access. A "line" is any edge of any zone.
public enum Snapping {
    /// How close a moved window's edge must come to a zone line to dock to it on drop.
    public static let moveMagnet: Double = 20
    /// How close a resized edge must come to a zone line to stick to it on release. Generous on
    /// purpose: an edge dragged a little past a line (overshoot) still lands on it.
    public static let resizeMagnet: Double = 60
    /// How close a dragged edge must come to a zone line to hold on it while dragging.
    public static let detentDistance: Double = 10
    /// How close to the window's border a drag must start to count as a resize.
    public static let resizeBand: Double = 10

    /// The zone under the cursor, if any.
    public static func zone(at point: ScreenPoint, in zones: [Zone]) -> Zone? {
        zones.first { $0.rect.contains(point) }
    }

    /// Where a moved window lands on drop: same size, same place, except that on each axis the
    /// edge closest to a zone line (within `magnet`) is shifted onto it. Only a translation; the
    /// window is never pushed inside or resized.
    public static func dockPlacement(window: ScreenRect, lines zones: [Zone], magnet: Double = moveMagnet) -> ScreenRect {
        var rect = window
        rect.origin.x += smallestShift(low: window.minX, high: window.maxX, lines: xLines(zones), within: magnet)
        rect.origin.y += smallestShift(low: window.minY, high: window.maxY, lines: yLines(zones), within: magnet)
        return rect
    }

    /// Which edges of a window a drag moves.
    public struct DragEdges: OptionSet, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let left = DragEdges(rawValue: 1)
        public static let right = DragEdges(rawValue: 2)
        public static let top = DragEdges(rawValue: 4)
        public static let bottom = DragEdges(rawValue: 8)
    }

    /// Whether `point` is on a window's border, within `band` inside or outside it: where a drag
    /// starts a resize.
    public static func isOnResizeBorder(_ point: ScreenPoint, of frame: ScreenRect, band: Double = resizeBand) -> Bool {
        guard frame.insetBy(dx: -band, dy: -band).contains(point) else { return false }
        return point.x - frame.minX <= band || frame.maxX - point.x <= band
            || point.y - frame.minY <= band || frame.maxY - point.y <= band
    }

    /// The edges a resize that started at `down` moves: those within `band` of it.
    public static func resizeEdges(down: ScreenPoint, start: ScreenRect, band: Double = resizeBand) -> DragEdges {
        var edges: DragEdges = []
        if abs(down.x - start.minX) <= band { edges.insert(.left) } else if abs(down.x - start.maxX) <= band { edges.insert(.right) }
        if abs(down.y - start.minY) <= band { edges.insert(.top) } else if abs(down.y - start.maxY) <= band { edges.insert(.bottom) }
        return edges
    }

    /// Sticky edges: the drag position to hand to the app so that a dragged edge within
    /// `distance` of a zone line lands exactly on it. A move shifts the whole window (either side
    /// may stick, the closer one wins); a resize moves only `edges`. Beyond the distance the
    /// position is returned unchanged, so the edge breaks free as soon as the mouse is pulled on.
    /// The app must rewrite the event's delta too: the window server moves a dragged window by
    /// the deltas, not the location (MACOS.md fact 41).
    public static func detent(cursor: ScreenPoint, down: ScreenPoint, start: ScreenRect, edges: DragEdges, isMove: Bool,
                              zones: [Zone], distance: Double = detentDistance) -> ScreenPoint {
        let xs = xLines(zones), ys = yLines(zones)
        let dx = cursor.x - down.x, dy = cursor.y - down.y
        func nearest(_ value: Double, _ lines: [Double]) -> Double {
            guard let line = lines.min(by: { abs($0 - value) < abs($1 - value) }), abs(line - value) <= distance else { return 0 }
            return line - value
        }
        var shift = ScreenPoint(x: 0, y: 0)
        if isMove {
            shift.x = smallestShift(low: start.minX + dx, high: start.maxX + dx, lines: xs, within: distance)
            shift.y = smallestShift(low: start.minY + dy, high: start.maxY + dy, lines: ys, within: distance)
        } else {
            if edges.contains(.left) { shift.x = nearest(start.minX + dx, xs) } else if edges.contains(.right) { shift.x = nearest(start.maxX + dx, xs) }
            if edges.contains(.top) { shift.y = nearest(start.minY + dy, ys) } else if edges.contains(.bottom) { shift.y = nearest(start.maxY + dy, ys) }
        }
        return ScreenPoint(x: cursor.x + shift.x, y: cursor.y + shift.y)
    }

    /// The zone whose line a resize will stick to (the first one with an edge a moved edge snaps
    /// to), so the overlay can draw it stronger while the user is still dragging.
    public static func resizeTargetZone(start: ScreenRect, current: ScreenRect, zones: [Zone], magnet: Double = resizeMagnet) -> Zone? {
        let placed = resizePlacement(start: start, current: current, zones: zones, magnet: magnet)
        func snapped(_ placedValue: Double, _ currentValue: Double, _ lines: (ScreenRect) -> [Double]) -> Zone? {
            guard placedValue != currentValue else { return nil }
            return zones.first { lines($0.rect).contains { abs($0 - placedValue) < 0.5 } }
        }
        return snapped(placed.minX, current.minX) { [$0.minX, $0.maxX] }
            ?? snapped(placed.maxX, current.maxX) { [$0.minX, $0.maxX] }
            ?? snapped(placed.minY, current.minY) { [$0.minY, $0.maxY] }
            ?? snapped(placed.maxY, current.maxY) { [$0.minY, $0.maxY] }
    }

    /// Where a window lands after the user resized it by an edge or corner: each edge that moved
    /// sticks to the nearest zone line within `magnet` points; edges that did not move stay put.
    public static func resizePlacement(start: ScreenRect, current: ScreenRect, zones: [Zone], magnet: Double = resizeMagnet) -> ScreenRect {
        let xs = xLines(zones), ys = yLines(zones)
        func stick(_ value: Double, _ lines: [Double]) -> Double {
            guard let best = lines.min(by: { abs($0 - value) < abs($1 - value) }), abs(best - value) <= magnet else { return value }
            return best
        }
        let tol = 0.5
        var minX = current.minX, maxX = current.maxX, minY = current.minY, maxY = current.maxY
        if abs(current.minX - start.minX) > tol { minX = stick(minX, xs) }
        if abs(current.maxX - start.maxX) > tol { maxX = stick(maxX, xs) }
        if abs(current.minY - start.minY) > tol { minY = stick(minY, ys) }
        if abs(current.maxY - start.maxY) > tol { maxY = stick(maxY, ys) }
        guard maxX - minX >= 1, maxY - minY >= 1 else { return current }
        return ScreenRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// Where a window ends up when the app does not accept the zone's exact size (minimum or
    /// maximum sizes, size increments): centred in the zone with the size the app accepted,
    /// moved back inside `bounds` (the monitor's usable area) if it would stick out, on whole points.
    public static func placement(of actualSize: ScreenSize, in zone: ScreenRect, within bounds: ScreenRect) -> ScreenRect {
        let centered = ScreenRect(
            x: (zone.midX - actualSize.width / 2).rounded(.down),
            y: (zone.midY - actualSize.height / 2).rounded(.down),
            width: actualSize.width,
            height: actualSize.height
        )
        return centered.movedInside(bounds)
    }

    /// Whether a window frame matches a target within `tolerance` points on every edge.
    public static func matches(_ frame: ScreenRect, _ target: ScreenRect, tolerance: Double = 1) -> Bool {
        abs(frame.minX - target.minX) <= tolerance && abs(frame.minY - target.minY) <= tolerance
            && abs(frame.width - target.width) <= tolerance && abs(frame.height - target.height) <= tolerance
    }

    /// Distance from a point to the closest point of a rectangle (0 if inside).
    public static func distance(from p: ScreenPoint, to r: ScreenRect) -> Double {
        let dx = max(r.minX - p.x, 0, p.x - r.maxX)
        let dy = max(r.minY - p.y, 0, p.y - r.maxY)
        return (dx * dx + dy * dy).squareRoot()
    }

    // MARK: Helpers

    private static func xLines(_ zones: [Zone]) -> [Double] { zones.flatMap { [$0.rect.minX, $0.rect.maxX] } }
    private static func yLines(_ zones: [Zone]) -> [Double] { zones.flatMap { [$0.rect.minY, $0.rect.maxY] } }

    /// The smallest shift that puts `low` or `high` on one of `lines`, if at most `within`; else 0.
    private static func smallestShift(low: Double, high: Double, lines: [Double], within: Double) -> Double {
        var best: Double?
        for line in lines {
            for shift in [line - low, line - high] where abs(shift) <= within && abs(shift) < abs(best ?? .infinity) {
                best = shift
            }
        }
        return best ?? 0
    }
}

/// macOS' own edge tiling (drag a window to the very screen edge) is never fought: there,
/// CenterFrame steps aside (SPEC §4).
public enum EdgeTiling {
    /// How close to the screen's edge the cursor must be for macOS edge tiling to take over.
    public static let screenEdgeMargin = 3.0

    /// True if the cursor is at the very edge of the screen, where macOS's drag tiling acts.
    /// Edges shared with another display don't count: the cursor just crosses over there.
    public static func isAtScreenEdge(_ point: ScreenPoint, of screen: ScreenRect, neighbours: [ScreenRect] = [],
                                      margin: Double = screenEdgeMargin) -> Bool {
        guard screen.contains(point) else { return false }
        func open(_ beyond: ScreenPoint) -> Bool { !neighbours.contains { $0.contains(beyond) } }
        return (point.x - screen.minX <= margin && open(ScreenPoint(x: screen.minX - 1, y: point.y)))
            || (screen.maxX - point.x <= margin && open(ScreenPoint(x: screen.maxX + 1, y: point.y)))
            || (point.y - screen.minY <= margin && open(ScreenPoint(x: point.x, y: screen.minY - 1)))
            || (screen.maxY - point.y <= margin && open(ScreenPoint(x: point.x, y: screen.maxY + 1)))
    }
}
