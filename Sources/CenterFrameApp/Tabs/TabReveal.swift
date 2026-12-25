import AppKit
import CenterFrameCore

/// A window coming out of its tab (SPEC §7): hover calls it out beside the lane, a click pins it
/// out (`TabPins`), a window on another desktop is brought over first (a hop over a second display,
/// fact 53; with the MacBook alone its app is brought, fact 183), a tab torn out of its lane gives its window back as a normal window. The keyboard
/// goes back to the app that had it when the window goes back without having been clicked.
extension ShelfController {
    /// Hover: `window` comes out of its tab (nil: the hovered window of `key` goes back).
    /// `host`: the display whose tab was used (nil or the strip's own display: the strip's own tab).
    /// One hovered window at a time per display (SPEC §7 "Hover"): another one hovered out on that
    /// display goes back first; the new one comes out only once it is fully in (`TabTraffic`,
    /// waited for in `place`). Pinned windows are never touched by a hover, on any display.
    func setRevealedWindow(_ key: ShelfKey, _ window: CGWindowID?, host: String? = nil) {
        if let window, book.shelf(of: window) != key || isPinned(key, window) { return }
        let foreign = window == nil || host == key.display ? nil : host
        let reveal = window.map { Reveal(window: $0, host: foreign) }
        guard strips[key]?.reveal != reveal else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if let old = strips[key]?.reveal, old.window != window {
            // Replaced by another window: a switch from tab to tab, so it goes back quicker,
            // and the app in front before the first one keeps its claim to the keyboard.
            traffic.startsClosing(old.window, on: old.host ?? key.display, now: now, hurried: window != nil)
            if let window {
                focusReturn.handOver(from: old.window, to: window)
            } else {
                handFocusBackSoon(old.window)
            }
        }
        if let window {
            // Coming out again: it no longer goes back.
            traffic.finished(window)
            // It came out again, so it does not go back; its claim stays for the next time.
            pendingFocusReturns.removeValue(forKey: window)?.task?.cancel()
            shelved[window]?.lastOut = now
        }
        strips[key, default: StripState()].reveal = reveal
        if let reveal { endHovers(on: reveal.host ?? key.display, except: key, for: reveal.window) }
        Log.tabs.debug("out \(window.map { "\($0)" } ?? "none", privacy: .public)")
        // From this moment on the mouse is followed, not only once the layout has run.
        onRevealChanged?()
        scheduleLayout(key)
    }

    /// A window comes out on `display`: the windows hovered out of other strips there go back
    /// first (their claim to the keyboard passes on to `window`). Pinned ones stay.
    func endHovers(on display: String, except key: ShelfKey, for window: CGWindowID) {
        let now = ProcessInfo.processInfo.systemUptime
        for (other, strip) in strips where other != key {
            guard let out = strip.reveal, (out.host ?? other.display) == display else { continue }
            traffic.startsClosing(out.window, on: display, now: now, hurried: true)
            focusReturn.handOver(from: out.window, to: window)
            strips[other]?.reveal = nil
            Log.tabs.debug("out on \(display, privacy: .public): window \(out.window, privacy: .public) goes back first")
            scheduleLayout(other)
        }
    }

    /// Waits while another window is still going back into its tab on `display` (at most
    /// `TabTraffic.maxWait`).
    func waitForTabTraffic(_ id: CGWindowID, on display: String) async {
        while traffic.mustWait(UInt32(id), on: display, now: ProcessInfo.processInfo.systemUptime) {
            try? await Task.sleep(for: .milliseconds(16))
        }
    }

    /// Ends every reveal of `key` (hovered and pinned) without going back the usual way (its
    /// display or mirror gone, focus mode off, its shelf carried away). Every such path comes
    /// through here or `endReveal`, so the next reveal starts with a clean keyboard return.
    func clearReveal(_ key: ShelfKey) {
        for id in revealedWindows(key) { endReveal(key, id) }
    }

    /// Ends the reveal of one window of `key` (hovered or pinned) the same way (torn out, its
    /// mirror gone, its window left the shelf). The other windows out stay.
    func endReveal(_ key: ShelfKey, _ id: CGWindowID) {
        if strips[key]?.reveal?.window == id { strips[key]?.reveal = nil }
        if strips[key]?.pins.removeValue(forKey: id) != nil {
            if strips[key]?.pinAnchor == id { strips[key]?.pinAnchor = nil }
        }
        stopCarry(key, id)
        strips[key]?.raised.remove(id)
        focusReturn.forget(id)
        pendingFocusReturns.removeValue(forKey: id)?.task?.cancel()
    }

    /// The revealed window `id` goes back: unless the user clicked into it (or `putAway`), the
    /// app that had the keyboard before gets it back; if that app has no window in sight any more
    /// (its window went back behind its tab meanwhile), the one before it (`FocusReturn`), never
    /// an app whose windows are all out of sight. Call while it is still out.
    func handFocusBack(_ id: CGWindowID, putAway: Bool = false, reason: String = "now") {
        guard let previous = focusReturn.takeReturn(for: id, putAway: putAway, inSight: { [self] in hasWindowInSight($0, besides: id) }),
              let pid = windows.ref(of: id)?.pid,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return }
        Log.tabs.notice("focus back: window \(id, privacy: .public) hands the keyboard to app \(previous.processIdentifier, privacy: .public) (\(reason, privacy: .public))")
        noteOwnActivation(previous.processIdentifier)
        previous.activate(from: .current)
    }

    /// Like `handFocusBack`, but only once the picture of the window covers it (`ShelfMotion.move`
    /// releases it then), or after 0.8 s at the latest. The maintainer, 2026-11-12: the picture was taken
    /// after the keyboard had gone back, so Mail never matched it coming out (inactive look in
    /// the picture, active window).
    func handFocusBackSoon(_ id: CGWindowID, putAway: Bool = false) {
        pendingFocusReturns.removeValue(forKey: id)?.task?.cancel()
        let task = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(800))
            guard !Task.isCancelled else { return }
            self?.releaseFocusReturn(id, reason: "timeout")
        }
        pendingFocusReturns[id] = PendingFocusReturn(putAway: putAway, task: task)
    }

    /// Runs the waiting keyboard return of `id`, if any (no-op otherwise, so never twice).
    func releaseFocusReturn(_ id: CGWindowID, reason: String) {
        guard let pending = pendingFocusReturns.removeValue(forKey: id) else { return }
        pending.task?.cancel()
        handFocusBack(id, putAway: pending.putAway, reason: reason)
    }

    /// A left click anywhere while windows are out of their tabs (in their window, another window of
    /// their app, another app, the desktop): the user decided where to work, so none of them hands the
    /// keyboard back when it goes back (FocusReturn). The maintainer, 2026-11-12: a click into another window
    /// of the same app lost the keyboard to the app in front before.
    func noteClickWhileOut() {
        for key in strips.keys {
            for id in revealedWindows(key) { focusReturn.noteClick(on: id) }
        }
    }

    /// Whether `app` has a window the user can see now, other than `id`: on screen, normal, and
    /// not one CenterFrame keeps behind its tab (unless it is out of it). Finder always has the
    /// desktop.
    private func hasWindowInSight(_ app: NSRunningApplication, besides id: CGWindowID) -> Bool {
        guard !app.isTerminated, !app.isHidden else { return false }
        if app.bundleIdentifier == "com.apple.finder" { return true }
        let pid = app.processIdentifier
        return WindowServer.normalWindows(excludingPID: ProcessInfo.processInfo.processIdentifier).contains { hit in
            guard hit.pid == pid, hit.id != id else { return false }
            guard ledger.isHidden(hit.id) else { return true }
            return book.shelf(of: hit.id).map { isRevealed($0, hit.id) } ?? false
        }
    }

    /// A window of the app `pid` out of its tab now (any lane), other than `id`: a window that
    /// comes out while it is in front inherits its claim (`FocusReturn.remember(after:)`).
    private func revealedWindow(of pid: pid_t, besides id: CGWindowID) -> CGWindowID? {
        for key in strips.keys {
            if let found = revealedWindows(key).first(where: { $0 != id && self.pid(of: $0) == pid }) { return found }
        }
        return nil
    }

    /// CenterFrame activates `pid` itself: its tab does not open for that (`AppOpen`).
    func noteOwnActivation(_ pid: pid_t) {
        ownActivations.note(pid, now: ProcessInfo.processInfo.systemUptime)
    }

    /// A click on a tab, or on the revealed window itself (`rememberFront`): that window becomes
    /// the active one, where it is. The app in front before is remembered (once per reveal).
    func activate(_ id: CGWindowID, rememberFront: Bool = false, byClick: Bool = true) {
        guard let ref = windows.ref(of: id) else { return }
        if byClick, book.shelf(of: id) != nil { focusReturn.noteClick(on: id) }
        if rememberFront, book.shelf(of: id) != nil, let front = NSWorkspace.shared.frontmostApplication,
           front.processIdentifier != ref.pid, front.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            focusReturn.remember(front, for: id, after: revealedWindow(of: front.processIdentifier, besides: id))
        }
        noteOwnActivation(ref.pid)
        Task {
            await worker.focus(ref)
            // Counted from when it really happens: the worker may have been busy.
            noteOwnActivation(ref.pid)
            NSRunningApplication(processIdentifier: ref.pid)?.activate(from: .current)
        }
    }

    /// One display only: no hop, windows come with their app (`AppDesktop`).
    var isAlone: Bool { model.displays.count == 1 }

    /// The window is known to be on a desktop that no display shows now.
    func isOnOtherDesktop(_ id: CGWindowID) -> Bool {
        guard !WindowServer.isOnScreen(id) else { return false }
        let here = AppDesktop.allCurrent(), desktops = AppDesktop.desktops(of: id)
        return !here.isEmpty && !desktops.isEmpty && desktops.isDisjoint(with: here)
    }

    /// A window pinned out on another desktop. It takes no room on this one, and
    /// layouts leave it where it stands.
    func isPinnedElsewhere(_ key: ShelfKey, _ id: CGWindowID) -> Bool { isPinned(key, id) && isOnOtherDesktop(id) }

    /// Only the MacBook: brings the window's app to the desktop the user is on (fact 183), unless a
    /// window the user has in sight on another desktop would come along (`AppPull`), or the user
    /// assigned the app to a desktop. Returns whether the window is here.
    private func bringAppHere(_ id: CGWindowID) async -> Bool {
        guard ledger.isHidden(id), !isTerminating, let pid = windows.ref(of: id)?.pid, let here = AppDesktop.current() else { return false }
        if AppDesktop.desktops(of: id).contains(here) { return true }
        // macOS lets no ordinary app's window into a full-screen Space (fact 183).
        guard !motion.isMoving(id), !AppDesktop.isFullScreen(), let showing = AppDesktop.showingWindows() else { return false }
        let others = WindowServer.normalWindows(excludingPID: ProcessInfo.processInfo.processIdentifier, for: .strayRescue)
            .filter { $0.pid == pid && $0.id != id }
            .map { hit in
                // A tab the user's desktop choice keeps off this desktop: its window may not
                // come here either, or it would be here without a tab (D7).
                AppPull.Window(isBehindTab: ledger.isHidden(hit.id) && !(book.shelf(of: hit.id).map { isRevealed($0, hit.id) } ?? false)
                                   && (showsTabHere?(hit.id) ?? true),
                               desktops: showing.contains(hit.id) ? AppDesktop.desktops(of: hit.id) : [])
            }
        guard AppPull.isAllowed(others: others, current: here), !AppDesktop.isAssignedByUser(pid) else {
            Log.tabs.notice("bring app: window \(id, privacy: .public) stays on its desktop: app \(pid, privacy: .public) has another window in sight there, or is assigned to a desktop")
            return false
        }
        let ok = await AppDesktop.bring(pid, to: here, checking: id)
        Log.tabs.notice("bring app: \(ok ? "ok" : "failed", privacy: .public) for window \(id, privacy: .public) of app \(pid, privacy: .public)")
        return ok
    }

    /// Brings a hidden window to the desktop the user is on, out of sight (no private API): an
    /// Accessibility move onto another display puts the window on that display's active Space, so
    /// it hops to that display's corner and back to the corner of `display`, where it lands on
    /// this display's active Space. Self-check: the window server must list it on screen now.
    /// Returns whether it worked; on failure the window simply stays where it was (hidden, tab intact).
    func hopToCurrentDesktop(_ id: CGWindowID, onto display: DisplayInfo) async -> Bool {
        if isAlone { return await bringAppHere(id) }
        // At the size it waits at (SPEC §9: never shrunk).
        guard ledger.isHidden(id), let ref = windows.ref(of: id),
              let size = WindowServer.bounds(of: id)?.size ?? shelved[id]?.card?.size,
              let route = DesktopHop.route(target: display.frame,
                                           others: model.displays.filter { $0.identity.key != display.identity.key }.map(\.frame),
                                           size: HidingSpot.parkingSize(size, display: display.frame)) else {
            Log.tabs.notice("desktop hop: failed (no route) for window \(id, privacy: .public)")
            return false
        }
        // A layout is already moving it: that move decides where it lands.
        guard !motion.isMoving(id) else { return false }
        let token = motion.begin(id)
        defer { motion.end(token, for: id) }
        await worker.park(ref, at: route.waypoint)
        // A layout that started meanwhile (it took the token), or quitting, decides where the
        // window goes now; the second half of the hop must not overtake it. The window is still
        // in another display's corner then: out of sight, its tab intact.
        guard motion.isCurrent(token, for: id), !isTerminating else { return false }
        await worker.park(ref, at: route.home)
        // The window server lists the window on this desktop a moment after the move.
        try? await Task.sleep(for: .milliseconds(120))
        let ok = WindowServer.isOnScreen(id)
        Log.tabs.notice("desktop hop: \(ok ? "ok" : "failed", privacy: .public) for window \(id, privacy: .public)")
        return ok
    }

    /// A tab dragged out of its lane (SPEC §7): the window becomes a normal window again, at its
    /// tab-window size (the standard tab size, or the size the user gave it while out; its app's
    /// minimum if larger), its top-left corner at `drop` (kept inside the usable area of the
    /// display there).
    func tearOut(_ id: CGWindowID, to drop: ScreenPoint) {
        guard let display = Displays.display(at: drop, in: model.displays) ?? model.displays.first else { return }
        let minimum = book.shelf(of: id).flatMap { outMinimum(of: id, on: $0) }
        giveBack(id, as: TabDrag.tearOutRect(drop: drop, size: tabWindowSize(of: id), minimum: minimum, visible: display.visibleFrame),
                 on: display)
    }

    /// "Put Window Back" (SPEC §7 "Right-click"): the window becomes a normal window where it
    /// comes out of that tab, beside it on the tab's own display, inside its usable area.
    func putBack(_ tab: SideTab) {
        guard let display = display(withKey: tab.host) ?? model.displays.first else { return }
        giveBack(tab.window, as: tab.out, on: display)
    }

    /// Ends a window's shelf life at `rect` on `display`. A window waiting on another desktop is
    /// brought here first, so it lands visibly where it was let go.
    private func giveBack(_ id: CGWindowID, as rect: ScreenRect, on display: DisplayInfo) {
        // A carry by its pinned tab moves it no more from here on.
        if let key = book.shelf(of: id) { stopCarry(key, id) }
        if ledger.isHidden(id), !WindowServer.isOnScreen(id) {
            Task { @MainActor in
                _ = await hopToCurrentDesktop(id, onto: display)
                giveBackHere(id, as: rect)
            }
            return
        }
        giveBackHere(id, as: rect)
    }

    private func giveBackHere(_ id: CGWindowID, as wanted: ScreenRect) {
        guard book.shelf(of: id) != nil, let ref = windows.ref(of: id) else { return }
        let rect = onRealScreen(wanted, id: id)
        // It comes back where it was let go: its card is that place now, so leaving the shelf
        // (which brings a hidden window back on screen first, or records it) puts it straight
        // there, in one move.
        shelved[id]?.card = rect
        stopAnimation(id)
        release(id)
        saveRecord()
        Log.tabs.debug("given back: window \(id, privacy: .public) to \(String(describing: rect), privacy: .public)")
        noteOwnActivation(ref.pid)
        Task {
            await worker.setFrame(ref, to: rect)
            await worker.focus(ref)
            noteOwnActivation(ref.pid)
            NSRunningApplication(processIdentifier: ref.pid)?.activate(from: .current)
        }
    }
}
