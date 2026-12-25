import Foundation
import CoreGraphics
import CenterFrameCore

/// The sizes windows had before CenterFrame resized them (F10), shared by the window worker
/// (which records) and the drag controller (which restores). The rule is `Restore.Memory`.
final class SizeMemory: @unchecked Sendable {
    static let shared = SizeMemory()
    private let lock = NSLock()
    private var memory = Restore.Memory()

    func record(_ id: CGWindowID, before: ScreenRect, after: ScreenRect) {
        lock.withLock { memory.record(id, before: before, after: after) }
    }

    func take(_ id: CGWindowID, current: ScreenRect) -> ScreenSize? {
        lock.withLock { memory.take(id, current: current) }
    }

    func peek(_ id: CGWindowID, current: ScreenRect) -> ScreenSize? {
        lock.withLock { memory.peek(id, current: current) }
    }

    func forget(_ id: CGWindowID) {
        lock.withLock { memory.forget(id) }
    }

    /// A shelf window (SPEC §6 "Leaves"): it stands at `placed` and gets `previous` (its size
    /// before the shelf) back when it is dragged away from there. Replaces what was noted before.
    func noteShelved(_ id: CGWindowID, previous: ScreenSize, placed: ScreenRect) {
        lock.withLock {
            memory.forget(id)
            memory.record(id, before: ScreenRect(x: placed.minX, y: placed.minY, width: previous.width, height: previous.height), after: placed)
        }
    }
}
