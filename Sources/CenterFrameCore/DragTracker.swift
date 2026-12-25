/// Tells a window *move* apart from everything else a mouse drag can be.
///
/// At mouse-down the app finds the window under the cursor and keeps its handle. On every drag
/// event it re-reads the frame of **that same window** (never "the window under the cursor",
/// which changes when a text selection crosses into another window). A drag counts as a window
/// move only once that window's position changes while its size stays the same. Resizes, text
/// selection, tab drags and drags on the desktop never qualify.
public struct DragTracker: Sendable {
    public enum Phase: Equatable, Sendable {
        case idle
        /// Mouse is down on a window that has not moved yet.
        case pending(start: ScreenRect)
        /// The window is being moved.
        case moving(start: ScreenRect)
        /// The window is being resized by an edge or corner.
        case resizing(start: ScreenRect)
        /// This drag is not a window move (resize, no window, ...). Ignored until mouse-up.
        case ignored
    }

    /// A plain click costs nothing: only after the cursor moved this far with the button down
    /// does the app look up the window (one window-server query).
    public static let startDistance: Double = 4

    /// A size change of a drag that did not start at the window's border: a zoomed or tiled
    /// window un-zooms when dragged by its title bar, and both its width and height change
    /// (more than 8 pt each). That is still a move (SPEC §4); a change of one of them
    /// only is not (an app resizing its window itself, an inner handle).
    public static func isUnzoom(from start: ScreenRect, to now: ScreenRect) -> Bool {
        abs(now.width - start.width) > 8 && abs(now.height - start.height) > 8
    }

    /// The start frame a move measures from once the window's size changed under the cursor
    /// (un-zoom, F10 restore): the window as it is now, put back by the cursor's travel since
    /// mouse-down, so `start + (cursor − down)` (sticky edges, `Snapping.detent`) predicts it right.
    public static func rebasedStart(now: ScreenRect, cursor: ScreenPoint, down: ScreenPoint) -> ScreenRect {
        ScreenRect(x: now.minX - (cursor.x - down.x), y: now.minY - (cursor.y - down.y), width: now.width, height: now.height)
    }

    public private(set) var phase: Phase = .idle
    /// Movement below this many points is treated as jitter.
    static let tolerance: Double = 1

    public init() {}

    /// `windowFrame` is the frame of the window under the cursor, or nil if there is none.
    /// A mouse-down while a drag is still active (missed mouse-up) starts over.
    public mutating func mouseDown(windowFrame: ScreenRect?) {
        phase = windowFrame.map { .pending(start: $0) } ?? .ignored
    }

    /// `windowFrame` is the current frame of the window captured at mouse-down, or nil if it
    /// could not be read this time (e.g. the app was slow to answer); nil never changes the phase.
    /// Returns true while the drag is a window move.
    @discardableResult
    public mutating func mouseDragged(windowFrame: ScreenRect?) -> Bool {
        switch phase {
        case let .pending(start):
            guard let frame = windowFrame else { return false }
            let sizeChanged = abs(frame.width - start.width) > Self.tolerance || abs(frame.height - start.height) > Self.tolerance
            let moved = abs(frame.minX - start.minX) > Self.tolerance || abs(frame.minY - start.minY) > Self.tolerance
            if sizeChanged {
                phase = .resizing(start: start)
            } else if moved {
                phase = .moving(start: start)
            }
            return isMoving
        case .moving:
            return true
        case .resizing, .idle, .ignored:
            return false
        }
    }

    /// A moving window was resized under the cursor (F10): continue the move as if it had
    /// started with `start`.
    public mutating func rebaseMove(start: ScreenRect) {
        guard case .moving = phase else { return }
        phase = .moving(start: start)
    }

    /// Whether a drag that is still undecided should be given up: the cursor travelled at least
    /// `distance` since tracking began and at least `delay` seconds passed, yet the window did not
    /// move (text selection, a slider, a tab drag ...). Measuring from where tracking began and
    /// waiting a moment matter on quick grabs: their first drag event can arrive 30 pt from the
    /// click, before the window server has moved the window.
    public static func shouldGiveUp(cursorTravel: Double, elapsed: Double, distance: Double = 20, delay: Double = 0.15) -> Bool {
        cursorTravel > distance && elapsed > delay
    }

    /// Ends the drag. Returns the window's frame at the start if it was a window move (read
    /// `resizeStart` before calling this for a resize).
    public mutating func mouseUp() -> ScreenRect? {
        defer { phase = .idle }
        if case let .moving(start) = phase { return start }
        return nil
    }

    /// Escape pressed: the rest of this drag is ignored.
    public mutating func cancel() {
        if phase != .idle { phase = .ignored }
    }

    public var isMoving: Bool {
        if case .moving = phase { return true }
        return false
    }

    /// The window's frame at mouse-down while it is being resized.
    public var resizeStart: ScreenRect? {
        if case let .resizing(start) = phase { return start }
        return nil
    }
}
