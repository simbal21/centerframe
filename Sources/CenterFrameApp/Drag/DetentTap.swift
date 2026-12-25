import AppKit
import CenterFrameCore
import os

/// Sticky edges (SPEC §4, MACOS.md fact 41): while a window is resized or moved on a managed monitor, mouse-drag events
/// are adjusted on their way to the app so that an edge coming within a few points of a zone
/// line lands exactly on it and holds there, until the mouse is pulled past the detent. The app
/// resizes (or the window server moves) the window from the adjusted position, so nothing fights
/// over the window. Only the drag position changes; the visible pointer moves on freely.
///
/// The tap runs on its own thread (fact 161) and makes no Accessibility calls. It reads the drag
/// as the drag controller last published it (`publish`) and computes the position with Core's
/// `DragSnapshot.detent`, so a busy main thread never holds up a mouse drag on the Mac.
@MainActor
final class DetentTap {
    static let shared = DetentTap()

    /// Everything the tap thread reads or keeps, behind one lock.
    private struct Shared {
        var snapshot = DragSnapshot.idle
        /// The shift last applied to the drag, in whole points. The window server moves a dragged
        /// window by the event's movement (delta), not its position, and some apps resize from the
        /// delta too, so the detent rewrites position and delta together: the drag takes `shift`
        /// relative to the pointer and gives it back when the detent lets go. Cleared on every
        /// mouse-down and mouse-up, so it never leaks into an unrelated drag.
        var moveShift = CGPoint.zero
        var lastLog = Date.distantPast
        /// Where the tap saw the mouse go down last: a snapshot of another press is left alone
        /// (`DragSnapshot.isFor`).
        var pressedAt: ScreenPoint?
    }

    private nonisolated static let state = OSAllocatedUnfairLock<Shared>(initialState: Shared())

    /// The drag as last published and where the tap saw the mouse go down last; the key tap reads
    /// both (F3 during a move).
    nonisolated static var current: (snapshot: DragSnapshot, pressedAt: ScreenPoint?) {
        state.withLock { ($0.snapshot, $0.pressedAt) }
    }

    private lazy var tap = EventTap(name: "detent", log: Log.drag, events: [.leftMouseDragged, .leftMouseDown, .leftMouseUp],
                                    handler: Self.handle, onDisabled: { Self.state.withLock { $0.moveShift = .zero } })

    @discardableResult
    func start() -> Bool { tap.start() }
    var isRunning: Bool { tap.isRunning }
    func ensureEnabled() { tap.ensureEnabled() }
    func stop() { tap.stop(reason: "stopped") }

    /// The drag controller's gesture changed.
    func publish(_ snapshot: DragSnapshot) {
        Self.state.withLock { $0.snapshot = snapshot }
    }

    /// On the tap thread, for every mouse-down, drag and mouse-up.
    private nonisolated static func handle(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .leftMouseDown || type == .leftMouseUp {
            // A press or release ends any gesture: until the drag controller publishes the next
            // one (it sees this event later), nothing is adjusted and F3 is not a drag's.
            let location = ScreenPoint(event.location)
            state.withLock { shared in
                shared.moveShift = .zero
                shared.snapshot.gesture = nil
                shared.snapshot.tracking = false
                if type == .leftMouseDown { shared.pressedAt = location }
            }
            return Unmanaged.passUnretained(event)
        }
        guard type == .leftMouseDragged else { return Unmanaged.passUnretained(event) }
        apply(to: event)
        return Unmanaged.passUnretained(event)
    }

    /// Rewrites one drag event; see `Shared.moveShift`.
    private nonisolated static func apply(to event: CGEvent) {
        let location = event.location
        let flags = event.flags
        let (snapshot, moveShift, pressedAt) = state.withLock { ($0.snapshot, $0.moveShift, $0.pressedAt) }
        let result = snapshot.detent(cursor: ScreenPoint(location), command: flags.contains(.maskCommand),
                                     option: flags.contains(.maskAlternate), pressedAt: pressedAt)
        let shift = result.map {
            CGPoint(x: ($0.point.x - location.x).rounded(), y: ($0.point.y - location.y).rounded())
        } ?? .zero
        if shift != moveShift {
            let dx = event.getDoubleValueField(.mouseEventDeltaX) + shift.x - moveShift.x
            let dy = event.getDoubleValueField(.mouseEventDeltaY) + shift.y - moveShift.y
            event.setDoubleValueField(.mouseEventDeltaX, value: dx)
            event.setDoubleValueField(.mouseEventDeltaY, value: dy)
            event.setIntegerValueField(.mouseEventDeltaX, value: Int64(dx.rounded()))
            event.setIntegerValueField(.mouseEventDeltaY, value: Int64(dy.rounded()))
            let logNow = state.withLock { shared -> Bool in
                shared.moveShift = shift
                guard Date().timeIntervalSince(shared.lastLog) > 0.25 else { return false }
                shared.lastLog = Date()
                return true
            }
            if logNow {
                Log.drag.notice("\(result?.isMove == false ? "resize" : "move", privacy: .public) detent shift \(Int(shift.x), privacy: .public),\(Int(shift.y), privacy: .public)")
            }
        }
        if let result, result.point.cgPoint != location { event.location = result.point.cgPoint }
    }
}
