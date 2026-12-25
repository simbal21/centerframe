import AppKit
import CenterFrameCore

/// App minimums learned in the column (MinimumLearning, fact 102) and keeping a column window
/// its app made larger inside its strip (SPEC §6 "Always inside the strip").
extension ShelfController {
    /// Reads back what a window placed in the column really took; a window kept larger than its
    /// slot teaches its app's minimum (MinimumLearning, fact 102). Returns whether the record
    /// changed (the column is packed again: the window then stands at that size inside the strip,
    /// or goes behind a tab). While the app settles, and when nothing is learned, the window is
    /// kept inside its strip (`settle`): on a right strip never past the screen edge.
    func learnMinimum(_ window: WindowRef, id: CGWindowID, key: ShelfKey, target: ScreenRect, strip: ScreenRect) async -> Bool {
        func stillHere() -> Bool { book.shelf(of: id) == key && !motion.isMoving(id) && id != draggingWindow }
        func tooBig(_ size: ScreenSize?) -> Bool {
            guard let size else { return false }
            return size.width > target.width + 1 || size.height > target.height + 1
        }
        try? await Task.sleep(for: .milliseconds(100))
        guard stillHere() else { return false }
        var first = await worker.reportedFrame(of: window)?.size
        var second: ScreenSize?
        // Too big? Apps like Safari shrink with an animation: ask once more and give it time to
        // settle before calling anything the app's minimum.
        if tooBig(first) {
            await worker.setFrame(window, to: target)
            _ = await settle(window, id: id, key: key, strip: strip, vertical: shelfPart(of: target, on: key) ?? strip)
            try? await Task.sleep(for: .milliseconds(450))
            guard stillHere() else { return false }
            second = await worker.reportedFrame(of: window)?.size
            // Still changing, and still too big: once more, so it is never left undecided.
            if MinimumLearning.needsAnotherRead(target: target.size, first: first, second: second) {
                _ = await settle(window, id: id, key: key, strip: strip, vertical: shelfPart(of: target, on: key) ?? strip)
                try? await Task.sleep(for: .milliseconds(450))
                guard stillHere() else { return false }
                first = second
                second = await worker.reportedFrame(of: window)?.size
            }
        }
        // Released (or moved on) while it was read: nothing may be learned for a shelf it has left.
        guard stillHere() else { return false }
        let decision = MinimumLearning.decide(target: target.size, first: first, second: second,
                                              known: minimums.size(of: id, on: key))
        let changed = minimums.apply(decision, window: id, on: key)
        switch decision {
        case .forget where changed:
            Log.shelf.notice("window \(id, privacy: .public) is smaller than its learned minimum; forgotten")
        case .learn(let minimum) where changed:
            Log.shelf.notice("window \(id, privacy: .public) keeps at least \(Int(minimum.width), privacy: .public)×\(Int(minimum.height), privacy: .public)")
            // Packed again at once: contained at that size, or behind its tab from where it stands.
            return true
        default:
            break
        }
        // Contained in its part of the strip (above or below the tab band). Still taller than that
        // part after a pause: its app keeps it so; that size is its minimum, and it goes behind a tab.
        let part = shelfPart(of: target, on: key) ?? strip
        let now = await settle(window, id: id, key: key, strip: strip, vertical: part)
        if let now, ShelfStrip.sticksOut(now, strip: strip, part: part), now.height > part.height + 2 {
            try? await Task.sleep(for: .milliseconds(450))
            guard stillHere(), let again = await worker.reportedFrame(of: window), again.height > part.height + 2,
                  minimums.apply(.learn(again.size), window: id, on: key) else { return changed }
            Log.shelf.notice("window \(id, privacy: .public) stays taller than its part of the strip; it goes behind a tab")
            return true
        }
        return changed
    }

    /// Keeps a column window that its app made larger than asked inside its strip (SPEC §6
    /// "Always inside the strip"): at its real size, flush with the strip's outer edge (a right
    /// strip: x = strip.maxX − its width), inside `vertical`. Notes where it stands then
    /// (Accessibility read, fact 2) and returns it; nil when the app did not answer.
    func settle(_ window: WindowRef, id: CGWindowID, key: ShelfKey, strip: ScreenRect, vertical: ScreenRect) async -> ScreenRect? {
        guard let actual = await worker.reportedFrame(of: window) else { return nil }
        guard book.shelf(of: id) == key, shelved[id]?.tab == nil, !ledger.isHidden(id), id != draggingWindow else { return actual }
        let inside = ShelfStrip.contained(actual, strip: strip, side: key.side, vertical: vertical)
        guard !Snapping.matches(inside, actual, tolerance: 2), !motion.isMoving(id) else {
            notePlaced(id, at: actual)
            return actual
        }
        let token = motion.begin(id)
        defer { motion.end(token, for: id) }
        Log.shelf.notice("window \(id, privacy: .public) stands at \(String(describing: actual), privacy: .public), larger than asked; kept inside its strip at \(String(describing: inside), privacy: .public)")
        await worker.setFrame(window, to: onRealScreen(inside, id: id))
        let now = await worker.reportedFrame(of: window) ?? inside
        if motion.isCurrent(token, for: id) { notePlaced(id, at: now) }
        return now
    }
}
