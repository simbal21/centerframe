import AppKit
import CenterFrameCore

/// No window is ever lost (SPEC §9, DECISIONS D7): the ways back on screen for a window out of
/// sight while CenterFrame runs — leaving its shelf, the watchdog, "Bring All Windows Back".
/// Quitting and power-off are in `QuitReturns`, the screen guard and the stray rescue in
/// `StrayRescue`. Every place meant to be seen is checked against the real screens first.
///
/// A hidden window that leaves its shelf is owed a way back: it goes into the ledger's owed list
/// (and the record file) at once, and the worker brings it back (`resumeFromRecord`). It leaves
/// that list only once it is back on screen or gone. Accessibility never runs on the main thread
/// here.
extension ShelfController {
    /// Whether CenterFrame still holds or owes a window that is out of sight.
    var hasWindowsOutOfSight: Bool { !ledger.isEmpty }

    /// The card of a window waiting off screen, nil for any other window.
    func hiddenCard(of id: CGWindowID) -> ScreenRect? {
        ledger.isHidden(id) ? shelved[id]?.card : nil
    }

    /// Where a hidden window without a card comes back (it cannot happen: every hidden window has
    /// one; if it does, the window is not dropped): centred on its display, at least 720 × 520
    /// (`StrayWindows.rescueFrame`). nil for a window with a card, or not hidden.
    func fallbackCard(of id: CGWindowID) -> ScreenRect? {
        guard ledger.isHidden(id), shelved[id]?.card == nil,
              let display = ledger.hidden[id].flatMap({ display(withKey: $0.display) })
                ?? model.displays.first(where: { Displays.isMain($0) }) ?? model.displays.first else { return nil }
        let size = WindowServer.bounds(of: id)?.size ?? ScreenSize(width: 0, height: 0)
        return StrayWindows.rescueFrame(size: size, visible: display.visibleFrame)
    }

    // MARK: Leaving while out of sight

    /// Hidden windows leaving together come back one title bar apart per lane (SPEC §9 "staggered").
    func staggeredReturns(_ ids: [CGWindowID]) -> [CGWindowID: ScreenRect] {
        let hidden = ids.compactMap { id in (hiddenCard(of: id) ?? fallbackCard(of: id)).map { (id: id, card: $0) } }
        let lanes = Dictionary(grouping: hidden) { ledger.hidden[$0.id] }
        var result: [CGWindowID: ScreenRect] = [:]
        for lane in lanes.values {
            let ordered = lane.sorted { ($0.card.minY, $0.id) < ($1.card.minY, $1.id) }
            for (entry, card) in zip(ordered, HidingSpot.staggered(ordered.map(\.card), step: ShelfStrip.stackOffset)) {
                result[entry.id] = card
            }
        }
        return result
    }

    /// These windows leave their shelf together (unwatched, staggered); the book is the caller's.
    func unwatchTogether(_ ids: [CGWindowID]) {
        let places = staggeredReturns(ids)
        for id in ids { unwatch(id, comingBackAt: places[id]) }
    }

    /// Notes that a window out of sight must come back (bring-back only) and starts a pass.
    /// `ref`: its element, when known (a rebuilt element is looked up again by window number).
    func owe(_ record: ShelfRecord, ref: WindowRef?) {
        ledger.owe(record, ref: ref)
        saveRecord()
        Task { await resumeFromRecord() }
    }

    // MARK: The one way back

    /// The place a window out of sight comes back to: its card (with its real size) inside the
    /// usable area of `display` (else the display the card is on, else the first), checked
    /// against the real screens.
    func comeBackFrame(card: ScreenRect, id: CGWindowID, preferring display: DisplayInfo?) -> ScreenRect? {
        let present = display.flatMap { wanted in model.displays.first { $0.identity.key == wanted.identity.key } }
        guard let visible = present?.visibleFrame
                ?? Displays.display(for: card, in: model.displays)?.visibleFrame
                ?? model.displays.first?.visibleFrame else { return nil }
        return onRealScreen(card.movedInside(visible), id: id)
    }

    /// Brings a window out of sight back on screen, on the worker. Returns whether it is on
    /// screen now (already there counts). Whether it is out of sight is the app's own frame
    /// (Accessibility), never one window-server read: that can be transformed for seconds and
    /// show a hidden window in sight (fact 166).
    func bringOnScreen(_ window: WindowRef, id: CGWindowID, card: ScreenRect, preferring display: DisplayInfo?) async -> Bool {
        guard let frame = comeBackFrame(card: card, id: id, preferring: display) else { return false }
        let displays = model.displays.map(\.frame)
        guard let now = await worker.bringOnScreen(window, to: frame, unlessSeenOn: displays) else {
            Log.safety.notice("window \(id, privacy: .public) back on screen at \(String(describing: frame), privacy: .public): failed (no answer)")
            return false
        }
        guard now.moved else { return true }
        let ok = !ScreenGuard.isOutOfSight(now.frame, displays: displays)
        Log.safety.notice("window \(id, privacy: .public) back on screen at \(String(describing: frame), privacy: .public): \(ok ? "ok" : "failed", privacy: .public)")
        return ok
    }

    // MARK: Watchdog (the hard rule)

    func resetHiddenWatchdog() { watchdog = HiddenWindowWatchdog() }

    /// Things are under way (SPEC §9): nothing is released. While only displays change the
    /// clocks pause and add up across the calm moments in between (a cable that blinks every few
    /// seconds must not keep the hard rule off); sleep, lock, another session and
    /// the settle time after them start the clocks over.
    func holdHiddenWatchdog() {
        if transitions.isDisplayOnlyUnrest {
            watchdog.pause(now: ProcessInfo.processInfo.systemUptime)
        } else {
            resetHiddenWatchdog()
        }
    }

    /// The hard rule (D7): a window is out of sight only while a tab for it is reachable. Windows
    /// hidden without one for longer than the grace (1.5 s) leave their shelf and come back.
    /// Runs while the setup assistant is open too: it only ever brings windows back.
    func checkHiddenInvariant(visibleTabs: Set<CGWindowID>) {
        // Without Accessibility nothing can come back; the clocks start once it is there again,
        // so the tabs get their grace to reappear first.
        guard model.isTrusted else {
            resetHiddenWatchdog()
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        let orphans = watchdog.orphans(hidden: ledger.hiddenIDs, withVisibleTab: visibleTabs, now: now)
            .filter { !motion.isMoving($0) }
        guard !orphans.isEmpty, !isTerminating else { return }
        for id in orphans {
            Log.safety.fault("invariant: window \(id, privacy: .public) was hidden without a visible tab; brought back")
        }
        // Off the shelf as well: a tab that can't show would otherwise hide it again. A return
        // that fails stays owed and is retried, backing off.
        releaseTogether(orphans)
        saveRecord()
    }

    /// Safety net: every hidden or tabbed window leaves its shelf and comes back on screen now,
    /// and every window still owed comes back too, only ever on screen.
    func bringEverythingBack(reason: String) {
        Log.safety.notice("bring everything back (\(reason, privacy: .public)): \(self.ledger.hidden.count, privacy: .public) hidden, \(self.ledger.owed.entries.count, privacy: .public) owed")
        releaseTogether(ledger.hiddenIDs.union(shelved.filter { $0.value.tab != nil }.keys).sorted())
        ledger.makeBringBackOnly()
        saveRecord()
        onChange?()
        Task { await resumeFromRecord(force: true) }
    }

    /// Takes these windows off their shelves together; hidden ones come back staggered.
    func releaseTogether(_ ids: [CGWindowID]) {
        let places = staggeredReturns(ids)
        for id in ids {
            if book.shelf(of: id) != nil {
                release(id, comingBackAt: places[id])
            } else {
                unwatch(id, comingBackAt: places[id])
            }
        }
    }
}
