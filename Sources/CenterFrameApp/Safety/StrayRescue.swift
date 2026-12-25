import AppKit
import CenterFrameCore

/// The screen guard and the windows CenterFrame no longer holds (SPEC §9): every place meant to
/// be seen is checked against the real screens; a window left in a hiding spot (after a restart
/// or a forced quit) comes back centred on the main display; a hidden window whose
/// Accessibility element was rebuilt is owed a way back, never forgotten off screen.
extension ShelfController {
    // MARK: Screen guard (SPEC §9)

    /// A place meant to be seen, checked against the real screens: on none of them, it goes to
    /// the nearest one (logged), so no window is ever put where nobody can see it.
    func onRealScreen(_ rect: ScreenRect, id: CGWindowID) -> ScreenRect {
        let placed = ScreenGuard.visiblePlace(for: rect, screens: Screens.visibleFrames)
        if placed != rect {
            Log.safety.fault("screen guard: window \(id, privacy: .public) would have gone to \(String(describing: rect), privacy: .public), on no screen; put at \(String(describing: placed), privacy: .public)")
        }
        return placed
    }

    // MARK: Restarts and lost windows

    /// Brings back every window lying in a hiding spot that CenterFrame doesn't hold (an app
    /// reopened it there after a restart, or a forced quit left it behind). It comes back centred
    /// on the main display. Windows of other apps parked off screen elsewhere are left alone.
    func rescueStrayWindows() async {
        // Not while things are under way (sleep, wake, displays): the hiding spots move with the
        // displays; the rescue runs again once things are calm.
        guard model.isTrusted, !isTerminating, transitions.isCalm else { return }
        model.refreshDisplays()
        // Records still waiting get their turn first (they know the window's place).
        if !ledger.owed.isEmpty { await resumeFromRecord() }
        let displays = model.displays.map(\.frame)
        guard let main = model.displays.first(where: { Displays.isMain($0) }) ?? model.displays.first else { return }
        let own = ProcessInfo.processInfo.processIdentifier
        for hit in WindowServer.normalWindows(excludingPID: own, for: .strayRescue) {
            guard book.shelf(of: hit.id) == nil, !ledger.isHidden(hit.id), !motion.isMoving(hit.id),
                  hit.id != draggingWindow, !ledger.isOwed(hit.id),
                  StrayWindows.isLeftInHiding(hit.frame, displays: displays),
                  let window = await worker.window(pid: hit.pid, matching: hit.frame, windowID: hit.id),
                  book.shelf(of: hit.id) == nil, !ledger.isOwed(hit.id) else { continue }
            let target = StrayWindows.rescueFrame(size: hit.frame.size, visible: main.visibleFrame)
            await worker.setFrame(window, to: onRealScreen(target, id: hit.id))
            Log.safety.notice("lost window \(hit.id, privacy: .public) brought back from a hiding spot")
        }
    }

    /// A watched window's Accessibility element was destroyed: the window closed, or (some apps
    /// rebuild a window's element while the window lives on, fact 16) it lives on. One that waited
    /// out of sight must not be forgotten there: it is owed a way back, looked up again by number.
    func windowDestroyed(_ id: CGWindowID) {
        // In sight on its shelf and still there: its element is looked up again by its number and
        // it keeps its shelf, its tab and its group; only if that fails it leaves, as closed.
        if !ledger.isHidden(id), WindowServer.bounds(of: id) != nil, let pid = member(id)?.pid, let key = book.shelf(of: id) {
            Task { await findAgain(id, pid: pid, key: key) }
            return
        }
        leaveDestroyed(id)
    }

    private func findAgain(_ id: CGWindowID, pid: pid_t, key: ShelfKey) async {
        let found = await worker.window(pid: pid, numbered: id).window
        // Left meanwhile, or watched again by something else: nothing to do.
        guard book.shelf(of: id) == key, windows.ref(of: id) == nil else { return }
        // Closed meanwhile (its close animation kept it listed a moment): it leaves.
        guard let found, WindowServer.bounds(of: id) != nil else {
            leaveDestroyed(id)
            return
        }
        windows.watch(found, id: id)
        Log.safety.notice("shelved window \(id, privacy: .public) lost its Accessibility element; found again by its number, stays on its shelf")
        scheduleLayout(key)
    }

    private func leaveDestroyed(_ id: CGWindowID) {
        let livesOn = ledger.isHidden(id) && WindowServer.bounds(of: id) != nil
        let owed = livesOn ? record(for: id) : nil
        let pid = member(id)?.pid
        forgetState(id)
        if let pid { miniPlayers?.left(window: id, pid: pid) }
        if let key = book.release(id) {
            Log.safety.notice("shelved window \(id, privacy: .public) leaves its shelf: \(livesOn ? "lost its Accessibility element while hidden" : "closed, or its element is gone", privacy: .public)")
            scheduleLayout(key)
        }
        if let owed { owe(owed, ref: nil) }
    }
}
