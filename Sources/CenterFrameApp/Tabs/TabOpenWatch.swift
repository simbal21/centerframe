import AppKit
import CenterFrameCore

/// After a tab came out because its app was opened from anywhere (`TabFromAnywhere`): never two
/// windows from us, and never a tab for what macOS did by itself after all. For 1.5 s the pinned
/// window goes back behind its tab the normal way (`putPinnedAway`; nothing is ever closed) when
///
/// - the app opens its own new window (a document, a large PDF, an Office file, slower than the
///   decision waited): an ordinary window in sight, not known at the activation, at least
///   200 × 120 pt, whose Accessibility subrole is `AXStandardWindow` (asked on the worker: no
///   sheet, panel, Get Info or Inspector) and that does not lie inside the pinned window's out
///   frame as CenterFrame placed it (the window server may still show it in the corner);
/// - the ordinary app in front before quits or hides meanwhile (File ▸ Quit, the Dock's Quit: a
///   slow app is still running at the decision), so macOS brought this app forward by itself.
///
/// The pin itself may come up to 3 s later (a desktop hop); the watch waits for it.
extension TabLaneController {
    /// How long after its tab came out an app's own window or the previous app leaving still count.
    private static let watchAfterOpen: Double = 1.5

    func watchAfterOpening(_ pid: pid_t, pinned tab: SideTab, known: Set<CGWindowID>, previous: pid_t?) {
        let started = ProcessInfo.processInfo.systemUptime
        let ownPID = ProcessInfo.processInfo.processIdentifier
        // Already hidden or gone when the watch starts (⌥-click on a Dock item, a Dock click right
        // after ⌘H): the user asked for this app, so only leaving DURING the watch counts.
        let previous = previous.flatMap { $0 != pid && $0 != ownPID && Self.isRegular($0) && !Self.hasLeft($0) ? $0 : nil }
        Task { @MainActor [weak self] in
            var why: String?
            var checked: Set<CGWindowID> = []
            for _ in 0..<30 {
                try? await Task.sleep(for: .milliseconds(100))
                guard let self else { return }
                let watching = ProcessInfo.processInfo.systemUptime - started <= Self.watchAfterOpen
                if why == nil, watching {
                    if let previous, Self.hasLeft(previous) {
                        why = "app \(previous) in front before quit or was hidden meanwhile"
                    } else if let found = await self.ownNewWindow(of: pid, besides: known, checked: &checked, pinned: tab.window) {
                        why = "app \(pid) opened its own window \(found)"
                    }
                }
                if let why, self.shelves.isPinned(tab.key, tab.window) {
                    Log.tabs.notice("open: \(why, privacy: .public); window \(tab.window, privacy: .public) goes back behind its tab")
                    self.shelves.putPinnedAway(tab.key, tab.window)
                    return
                }
                if why == nil, !watching { return }
            }
        }
    }

    private static func hasLeft(_ pid: pid_t) -> Bool {
        guard let app = NSRunningApplication(processIdentifier: pid) else { return true }
        return app.isTerminated || app.isHidden
    }

    private static func lies(_ inner: ScreenRect, inside outer: ScreenRect) -> Bool {
        inner.minX >= outer.minX && inner.minY >= outer.minY && inner.maxX <= outer.maxX && inner.maxY <= outer.maxY
    }

    /// A new ordinary document window of `pid`, or nil. Each candidate is asked until its subrole is read (`checked`).
    private func ownNewWindow(of pid: pid_t, besides known: Set<CGWindowID>, checked: inout Set<CGWindowID>,
                              pinned: CGWindowID) async -> CGWindowID? {
        let hidden = shelves.hiddenWindows
        let displays = model.displays.map(\.frame)
        let pinnedOut = shelves.outFrame(of: pinned) ?? shelves.shelved[pinned]?.card
        let candidates = WindowServer.normalWindows(excludingPID: ProcessInfo.processInfo.processIdentifier).filter { hit in
            hit.pid == pid && hit.id != pinned && !known.contains(hit.id) && !hidden.contains(hit.id) && !checked.contains(hit.id)
                && hit.frame.width >= 200 && hit.frame.height >= 120
                && !ScreenGuard.isOutOfSight(hit.frame, displays: displays)
                && !(pinnedOut.map { Self.lies(hit.frame, inside: $0.insetBy(dx: -2, dy: -2)) } ?? false)
        }
        for hit in candidates {
            let subrole = await shelves.worker.subrole(pid: pid, windowID: hit.id)
            // Not listed by Accessibility yet (a slow app): asked again on the next look.
            if subrole != nil { checked.insert(hit.id) }
            if subrole == "AXStandardWindow" { return hit.id }
            Log.tabs.debug("open: new window \(hit.id, privacy: .public) of app \(pid, privacy: .public) is \(subrole ?? "unknown", privacy: .public); the pinned one stays")
        }
        return nil
    }
}
