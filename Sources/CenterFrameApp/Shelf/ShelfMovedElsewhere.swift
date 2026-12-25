import AppKit
import CenterFrameCore

/// A shelf window moved or resized by something other than CenterFrame or the user's drag (macOS
/// tiling, its own app, another tool) leaves its shelf where it is (SPEC §6 "Leaves", D5): it is
/// noticed through Accessibility at once, not at the next layout, and hover never grows it back
/// over its old slot in the meantime. Its app only settling its size in place (larger than asked
/// too) is not that: the window stays and is laid out again (SPEC §6 "Always inside the strip").
extension ShelfController {
    /// Accessibility told of a move or resize. CenterFrame's own moves, the user's drag and its
    /// strip's layouts are left to their own rules; once they are done (looked at 0.5 s later,
    /// and again while they still run) whatever is left was something else.
    func windowMoved(_ id: CGWindowID) {
        guard shelved[id] != nil, shelved[id]?.movedCheckPending != true else { return }
        shelved[id]?.movedCheckPending = true
        Task { [weak self] in await self?.checkMovedElsewhere(id, triesLeft: 6) }
    }

    private func checkMovedElsewhere(_ id: CGWindowID, triesLeft: Int) async {
        try? await Task.sleep(for: .milliseconds(500))
        guard let key = book.shelf(of: id), shelved[id] != nil else { return }
        // The user's drag: the drop decides.
        guard id != draggingWindow else {
            shelved[id]?.movedCheckPending = false
            return
        }
        if motion.isMoving(id) || strips[key]?.isRunning == true || NSEvent.pressedMouseButtons != 0 {
            guard triesLeft > 0 else {
                shelved[id]?.movedCheckPending = false
                return
            }
            await checkMovedElsewhere(id, triesLeft: triesLeft - 1)
            return
        }
        shelved[id]?.movedCheckPending = false
        // Sleep, wake or a display coming and going: macOS moves windows between displays then.
        // That is not "moved by something else"; the layout once things are calm puts it back.
        guard transitions.isCalm else { return }
        // Out of its tab and made full screen by its app (the green button, ⌃⌘F): it keeps that
        // and leaves its shelf (D5); any other move of it is the user's (`handPlaced`).
        if shelved[id]?.tab != nil, isRevealed(key, id), let frame = WindowServer.bounds(of: id) {
            leavesIfFullScreen(id, at: frame)
            return
        }
        // Only a window standing in the column: one behind or out of its tab has its own rules.
        guard let window = shelved[id], window.tab == nil, !ledger.isHidden(id), let placed = window.placed,
              let zone = zone(for: key), let frame = WindowServer.bounds(of: id),
              !Snapping.matches(frame, placed, tolerance: 4) else { return }
        let sincePlaced = ProcessInfo.processInfo.systemUptime - (window.placedAt ?? -.infinity)
        guard ShelfStrip.movedByOthers(frame, placed: placed, strip: zone.rect, side: key.side, sincePlaced: sincePlaced) else {
            // Its app settled its size in place (SPEC §6 "Always inside the strip"): larger than
            // the strip, it is laid out again, which learns its minimum and keeps it inside the
            // strip or puts it behind a tab.
            if ShelfStrip.sticksOut(frame, strip: zone.rect, part: shelfPart(of: placed, on: key)) {
                Log.shelf.notice("window \(id, privacy: .public) was made larger than asked by its app; laid out again")
                scheduleLayout(key)
            }
            return
        }
        Log.shelf.notice("window \(id, privacy: .public) was moved by something else; it leaves its shelf where it is")
        release(id)
    }

    /// Whether a column window stands where CenterFrame last put it (±4 pt), or is on its way
    /// there. Hover and the column's mouse code touch only such a window; any other is looked
    /// at (`windowMoved`) instead.
    func standsWherePlaced(_ id: CGWindowID, bounds: ScreenRect? = nil) -> Bool {
        if motion.isMoving(id) { return true }
        guard let placed = shelved[id]?.placed, let frame = bounds ?? WindowServer.bounds(of: id),
              Snapping.matches(frame, placed, tolerance: 4) else {
            windowMoved(id)
            return false
        }
        return true
    }
}
