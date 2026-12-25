/// The F10 rule (SPEC §13): a window CenterFrame resized (F3, halves, shelf, zone fill, a dock
/// that resized it) gets the size it had before back the moment the user starts dragging it away,
/// under the cursor, as macOS does with its own tiles. Memory only.
public enum Restore {
    /// What CenterFrame did to each window: the frame it left it in, and the size it had before
    /// CenterFrame first resized it. Successive placements keep the first size, as long as nothing
    /// else changed the window in between.
    public struct Memory: Sendable, Equatable {
        public struct Entry: Sendable, Equatable {
            public var placed: ScreenRect
            public var previous: ScreenSize
        }

        public private(set) var entries: [UInt32: Entry] = [:]
        private var order: [UInt32] = []
        public static let capacity = 64
        static let tolerance = 3.0

        public init() {}

        /// CenterFrame changed a window from `before` to `after`.
        public mutating func record(_ id: UInt32, before: ScreenRect, after: ScreenRect) {
            if var entry = entries[id], Snapping.matches(before, entry.placed, tolerance: Self.tolerance) {
                entry.placed = after
                entries[id] = entry
                return
            }
            let resized = abs(before.width - after.width) > 2 || abs(before.height - after.height) > 2
            guard resized else {
                forget(id)
                return
            }
            if entries[id] == nil { order.append(id) }
            entries[id] = Entry(placed: after, previous: before.size)
            if order.count > Self.capacity { entries[order.removeFirst()] = nil }
        }

        /// The size to restore when the user starts dragging the window, now at `current`: only
        /// when it is still where CenterFrame left it and that size differs. The entry is used up.
        public mutating func take(_ id: UInt32, current: ScreenRect) -> ScreenSize? {
            guard let entry = entries[id] else { return nil }
            forget(id)
            guard Snapping.matches(current, entry.placed, tolerance: Self.tolerance),
                  abs(entry.previous.width - current.width) > 2 || abs(entry.previous.height - current.height) > 2 else { return nil }
            return entry.previous
        }

        /// The size from before CenterFrame's first placement, without using it up: for a
        /// window sent on to the shelf while it still stands where CenterFrame left it (SPEC §13).
        /// nil when it was moved or resized since, or nothing is remembered.
        public func peek(_ id: UInt32, current: ScreenRect) -> ScreenSize? {
            guard let entry = entries[id], Snapping.matches(current, entry.placed, tolerance: Self.tolerance) else { return nil }
            return entry.previous
        }

        public mutating func forget(_ id: UInt32) {
            entries[id] = nil
            order.removeAll { $0 == id }
        }
    }

    /// Where the window goes when it gets `previous` back under the cursor: the cursor keeps its
    /// relative place along the title bar, and the top edge stays.
    public static func dragOutRect(current: ScreenRect, previous: ScreenSize, cursor: ScreenPoint) -> ScreenRect {
        let ratio = current.width > 0 ? min(max((cursor.x - current.minX) / current.width, 0), 1) : 0.5
        let x = cursor.x - ratio * previous.width
        return ScreenRect(x: x.rounded(), y: current.minY, width: previous.width, height: previous.height)
    }
}
