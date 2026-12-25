import AppKit
import CenterFrameCore

/// The shelf record on disk (`shelf-stash.json`, SPEC §9 "Record"): every shelved window, visible
/// or behind a tab, and every window still owed a way back (the ledger's owed list), written after every
/// layout and before anything goes out of sight, so a relaunch, crash or forced quit loses none.
/// Read once at launch (same boot only).
extension ShelfController {
    private var recordURL: URL { model.supportDirectory.appendingPathComponent(ShelfRecordCodec.fileName) }

    /// The one way a record is made (the file, window sets and windows owed a way back all use
    /// it, so none lacks the app or the size before the shelf).
    static func makeRecord(window id: CGWindowID, pid: pid_t, card: ScreenRect, key: ShelfKey, sizeBefore: ScreenSize?,
                           top: Double, behindTab: Bool, tabSize: ScreenSize? = nil, tabTop: Double? = nil,
                           carriedFrom: ShelfRecord.CarriedFrom? = nil, minimum: ScreenSize? = nil,
                           returnedOnQuit: ScreenRect? = nil, asTab: Bool = false) -> ShelfRecord {
        ShelfRecord(window: id, pid: pid, bundleID: NSRunningApplication(processIdentifier: pid)?.bundleIdentifier,
                    card: card, sizeBefore: sizeBefore, display: key.display, side: key.side, top: top, behindTab: behindTab,
                    tabSize: tabSize, tabTop: tabTop, carriedFrom: carriedFrom, minimum: minimum, returnedOnQuit: returnedOnQuit,
                    asTab: asTab ? true : nil)
    }

    /// A window's record as it stands now: shelved, or hidden and just leaving its shelf. nil
    /// when CenterFrame knows too little about it (no card, no shelf, no process).
    /// A hidden window without a card (it cannot happen) still gets one: centred on its display
    /// (`fallbackCard`), so it is never left out of the file.
    func record(for id: CGWindowID) -> ShelfRecord? {
        let window = shelved[id]
        guard let card = window?.card ?? fallbackCard(of: id), let key = book.shelf(of: id) ?? ledger.hidden[id],
              let pid = member(id)?.pid ?? windows.ref(of: id)?.pid else { return nil }
        let top = window?.columnTop ?? window?.tabTop ?? card.minY
        // A carried window is behind its tab whatever its column would do (`ShelfStrip.Card.staysBehindTab`),
        // also between its carry and the host's layout that makes its tab.
        return Self.makeRecord(window: id, pid: pid, card: card, key: key, sizeBefore: member(id)?.size, top: top,
                               behindTab: window?.tab != nil || ledger.isHidden(id) || window?.carriedFrom != nil,
                               tabSize: window?.tabSize, tabTop: window?.tabTop, carriedFrom: window?.carriedFrom,
                               minimum: minimums.size(of: id, on: key),
                               // Only while it is on screen: a window hidden again stands nowhere it was left.
                               returnedOnQuit: ledger.isHidden(id) ? nil : window?.returnedOnQuit,
                               asTab: window?.asTab ?? false)
    }

    /// Every shelved window as it stands now (visible or behind a tab). For the record on disk and
    /// for window sets (SPEC §12: windows behind tabs come from here, not from the screen).
    func currentRecords() -> [ShelfRecord] {
        book.allMembers.compactMap { record(for: $0.window) }.sorted { $0.window < $1.window }
    }

    /// Keeps every shelved and every owed window on disk, so a relaunch, crash or forced quit
    /// loses none. Written after every layout and before anything goes out of sight (fact 75).
    func saveRecord() {
        guard recordLoaded else { return }
        var records = currentRecords()
        records += ledger.owed.records.filter { record in !records.contains { $0.window == record.window } }
        if records.isEmpty {
            try? FileManager.default.removeItem(at: recordURL)
            return
        }
        guard let data = try? ShelfRecordCodec.encode(records) else { return }
        try? FileManager.default.createDirectory(at: model.supportDirectory, withIntermediateDirectories: true)
        try? data.write(to: recordURL, options: .atomic)
    }

    /// One pass over the records: the last run's (same boot only) and the windows owed a way
    /// back. Hidden windows that still exist go back to their shelf (behind their tab again if
    /// they belong there), visible ones standing on their shelf (or exactly where quitting left
    /// them) rejoin it; a window whose shelf is not there now, or that already left it, comes back
    /// on screen; a window in sight on another desktop waits until the user is there; the rest is
    /// forgotten (`ShelfRelaunch`). Every decision is logged, one line per window (a wait once per
    /// reason). Returns true when nothing is left to do.
    ///
    /// Passes run one after another; a call made while one runs gets the next one, so a record
    /// added meanwhile is never skipped. `force` (launch, the user, quitting, a desktop change)
    /// tries every record now and a failed lookup to rejoin sets no back-off; otherwise a failed
    /// return waits its back-off (`PendingRecords.retryDelay`).
    @discardableResult
    func resumeFromRecord(force: Bool = false) async -> Bool {
        if force { forceNextPass = true }
        return await withCheckedContinuation { continuation in
            passWaiters.append(continuation)
            guard !passRunning else { return }
            passRunning = true
            Task { await self.runPasses() }
        }
    }

    /// The user came to another desktop: records waiting there can be reached now. Once more a
    /// second later, in case the window server or Accessibility still described the desktop being
    /// left (the 5 s backstop catches anything later). Both passes try every record (`force`): a
    /// lookup that failed in the first, too early, sets no back-off that would skip the second.
    func desktopChanged() {
        // Windows pinned out count on their own desktop only, so the lane is laid out for this one (twice: the window server can still describe the desktop left, fact 32).
        if model.isTrusted {
            for (key, strip) in strips where !strip.pins.isEmpty {
                for delay in [0.35, 1.2] {
                    DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                        MainActor.assumeIsolated { self?.scheduleLayout(key) }
                    }
                }
            }
        }
        // Windows back from the record that waited on another desktop: laid out now and once
        // more a second later (the window server may still describe the desktop left, fact 32).
        let waiting = Set(shelved.filter { $0.value.rejoined }.compactMap { book.shelf(of: $0.key) })
        if !waiting.isEmpty, model.isTrusted {
            for key in waiting { scheduleLayout(key) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                MainActor.assumeIsolated {
                    for key in waiting { self?.scheduleLayout(key) }
                }
            }
        }
        guard !ledger.owed.isEmpty, model.isTrusted else { return }
        Task { await resumeFromRecord(force: true) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, !self.ledger.owed.isEmpty else { return }
                Task { await self.resumeFromRecord(force: true) }
            }
        }
    }

    /// The record's display when it is the MacBook, not switched on, that held this tab (taken in
    /// for tabs, in memory only, SPEC §11) and can hide windows now: it is taken in again for a
    /// window that rejoins, or the tab would be lost on a relaunch. nil otherwise.
    private func macBookToTakeIn(for record: ShelfRecord) -> DisplayInfo? {
        guard record.behindTab, !record.bringBackOnly, record.side == .left, let display = display(withKey: record.display),
              display.isBuiltIn, !model.isManaged(display), canHideTabs(on: display) else { return nil }
        return display
    }

    /// Logs a record's decision. A wait is logged once per reason, the rest always (they end it).
    private func note(_ id: CGWindowID, _ text: String, waiting: Bool = false) {
        if waiting {
            guard recordWaitNotes[id] != text else { return }
            recordWaitNotes[id] = text
        } else {
            recordWaitNotes[id] = nil
        }
        Log.safety.notice("record: window \(id, privacy: .public) \(text, privacy: .public)")
    }

    private func runPasses() async {
        while !passWaiters.isEmpty {
            let waiters = passWaiters
            passWaiters = []
            let force = forceNextPass
            forceNextPass = false
            let done = await resumePass(force: force)
            for waiter in waiters { waiter.resume(returning: done) }
        }
        passRunning = false
    }

    private func resumePass(force: Bool) async -> Bool {
        if !recordLoaded {
            recordLoaded = true
            if let data = try? Data(contentsOf: recordURL) {
                let records = ShelfRecordCodec.decode(data)
                for record in records { ledger.load(record) }
                Log.safety.notice("record: \(records.count, privacy: .public) window(s) from the last run")
            }
        }
        guard model.isTrusted else { return ledger.owed.isEmpty }
        let displays = model.displays.map(\.frame)
        var resolved: Set<Int> = []
        var touched: Set<ShelfKey> = []
        var failedPIDs: Set<pid_t> = []
        let now = ProcessInfo.processInfo.systemUptime
        for entry in ledger.owed.due(now: now, force: force) {
            let record = entry.record
            let id = CGWindowID(record.window)
            // Taken off or replaced meanwhile (it joined a shelf again, or went out again).
            guard ledger.owed.entries.contains(where: { $0.serial == entry.serial }) else { continue }
            if book.shelf(of: id) != nil {
                note(id, "is on a shelf again (put there meanwhile)")
                resolved.insert(entry.serial)
                continue
            }
            // An app that did not answer for one window will not answer for the next (fact 7).
            if failedPIDs.contains(record.pid) {
                ledger.returnFailed(serial: entry.serial, now: now)
                note(id, "waits: its app did not answer for another window", waiting: true)
                continue
            }
            let app = NSRunningApplication(processIdentifier: record.pid)
            let running = app != nil && (record.bundleID == nil || app?.bundleIdentifier == record.bundleID)
            let key = ShelfKey(display: record.display, side: record.side)
            // A MacBook not switched on is judged by the strip it would have once taken in again,
            // and taken in only when the window really rejoins (a window that waits holds nothing).
            let macBook = macBookToTakeIn(for: record)
            let strip = zone(for: key)?.rect ?? macBook.flatMap { ShelfStrip.strips(zones: TabsOnly.layout(display: $0).zones)[.left] }
            // Where it stands is the app's own frame wherever Accessibility reaches the window: the
            // window server's bounds can be transformed for seconds (fact 166) and once made three
            // windows still in their hiding spot look moved, so their tabs were forgotten.
            let served = WindowServer.bounds(of: id)
            let onActiveDesktop = WindowServer.isOnScreen(id)
            // Asked only on the desktop the user is on (from another one Accessibility rarely hands
            // the window out, fact 140), and only by its own window number.
            var reached: WindowRef?
            var appAnswered = false
            var frame = served
            if served != nil, running, onActiveDesktop {
                let lookup = await worker.window(pid: record.pid, numbered: id)
                appAnswered = lookup.answered
                if let window = lookup.window {
                    reached = window
                    frame = await worker.reportedFrame(of: window) ?? served
                }
            }
            var decision = ShelfRelaunch.decide(record, windowFrame: frame, appRunning: running, strip: strip, displays: displays,
                                                onActiveDesktop: onActiveDesktop)
            // Not reached: never forgotten from the window server's view alone, unless that view
            // stood still on this desktop for `unconfirmedSettle` (a transformed one changes
            // within seconds, fact 166; an app that never hands the window out must not keep it
            // owed for the whole session).
            if reached == nil, case let .forget(why) = decision, why != .gone, let served {
                // The same frame on this desktop as before: how long it has stood still.
                // Only for an app that answers without the window (a hung one says nothing, fact 7).
                let still = onActiveDesktop && appAnswered && unconfirmedSeen[id].map { Snapping.matches($0.frame, served, tolerance: 1) } == true
                if still, let since = unconfirmedSeen[id], now - since.at >= Self.unconfirmedSettle {
                    unconfirmedSeen[id] = nil
                } else {
                    if !still { unconfirmedSeen[id] = (served, now) }
                    decision = ShelfRelaunch.unconfirmed(decision)
                }
            } else {
                unconfirmedSeen[id] = nil
            }
            // While the setup assistant holds the layouts, or CenterFrame is going, a hidden
            // window would wait without its tab: it comes back on screen instead (D7).
            if decision == .rejoin, model.isPausedForSetup || isTerminating,
               frame.map({ ScreenGuard.isOutOfSight($0, displays: displays) }) ?? true {
                decision = .bringBack
            }
            if decision == .rejoin, isTerminating { continue }   // stays in the record for the next launch
            switch decision {
            case .forget:
                note(id, decision.note)
                resolved.insert(entry.serial)
            case .wait(.unconfirmed):
                // Its app was asked: backed off like a failed return, except in a forced pass.
                if !force { ledger.returnFailed(serial: entry.serial, now: now) }
                note(id, decision.note, waiting: true)
            case .wait:
                // Nothing was asked of its app: no back-off, tried again at the next pass.
                note(id, decision.note, waiting: true)
            case .rejoin:
                var found = reached
                if found == nil, let frame { found = await worker.window(pid: record.pid, matching: frame, windowID: id) }
                guard let frame, strip != nil, let window = found else {
                    if !force { ledger.returnFailed(serial: entry.serial, now: now) }
                    note(id, "waits: Accessibility does not see it yet; tried again", waiting: true)
                    continue
                }
                guard book.shelf(of: id) == nil, ledger.owed.entries.contains(where: { $0.serial == entry.serial }) else { continue }
                if let macBook, !model.isManaged(macBook) { model.adoptForTabs(macBook) }
                book.park(ShelfMember(window: id, pid: record.pid, size: record.sizeBefore ?? record.card.size), on: key)
                var rejoined = ShelvedWindow()
                rejoined.columnTop = record.top
                rejoined.tabTop = record.tabTop
                rejoined.card = record.card
                rejoined.tabSize = record.tabSize
                // Carried from a display that was gone: still behind its tab here, and back to
                // its own shelf once that display is (`carryBack`, when things are calm).
                rejoined.carriedFrom = record.carriedFrom
                rejoined.asTab = record.asTab ?? false
                // Its app's minimum, learned on this shelf before: a window too wide for the
                // column goes straight behind its tab again instead of being packed and
                // learned anew.
                if let minimum = record.minimum { minimums.apply(.learn(minimum), window: id, on: key) }
                let outOfSight = ScreenGuard.isOutOfSight(frame, displays: displays)
                if outOfSight {
                    ledger.hide(id, on: key)
                } else {
                    // Where it stands now counts as placed, so the layout keeps it there (or puts
                    // it behind its tab, tab first). Its first layout judges by its own frame
                    // whether it still stands there, not by the window server's view (facts 131,
                    // 166: two group members that rejoined left their shelf unseen, device log
                    // 2026-11-05).
                    rejoined.placed = frame
                    rejoined.rejoined = true
                }
                shelved[id] = rejoined
                windows.watch(window, id: id)
                touched.insert(key)
                resolved.insert(entry.serial)
                let how = outOfSight ? "out of sight, behind its tab"
                    : record.returnedOnQuit != nil ? "from where quitting left it; behind its tab again at the layout"
                    : "from where it stands on screen"
                let group = tabGroups.ref(of: id).map { "; member \($0.position + 1) of tab group user(\($0.id))" } ?? ""
                note(id, "\(decision.note) (\(how)\(group))")
            case .bringBack:
                let known = ledger.ref(of: id)
                let looked = known == nil ? await worker.window(pid: record.pid, matching: frame ?? record.card, windowID: id) : nil
                guard let window = known ?? looked,
                      ledger.owed.entries.contains(where: { $0.serial == entry.serial }), book.shelf(of: id) == nil else {
                    ledger.returnFailed(serial: entry.serial, now: now)
                    failedPIDs.insert(record.pid)
                    note(id, "waits: to come back on screen; Accessibility does not reach it yet", waiting: true)
                    continue
                }
                if await bringOnScreen(window, id: id, card: record.card, preferring: display(withKey: record.display)) {
                    note(id, decision.note)
                    resolved.insert(entry.serial)
                } else {
                    ledger.returnFailed(serial: entry.serial, now: now)
                    failedPIDs.insert(record.pid)
                    note(id, "waits: its return on screen failed; tried again", waiting: true)
                }
            }
        }
        ledger.finish(resolved: resolved)
        recordWaitNotes = recordWaitNotes.filter { ledger.owed.contains(window: $0.key) }
        unconfirmedSeen = unconfirmedSeen.filter { ledger.owed.contains(window: $0.key) }
        for key in touched { scheduleLayout(key) }
        saveRecord()
        // Tab groups keep members that still wait; the others leave (`settleTabGroups`).
        settleTabGroups()
        return ledger.owed.isEmpty
    }

    /// A new boot or login: the record is dropped (window numbers start over, fact 30) and shelves
    /// start empty; windows that apps reopened in a hiding spot come back through the stray rescue.
    func forgetAfterRestart() {
        recordLoaded = true
        ledger.forgetOwed()
        try? FileManager.default.removeItem(at: recordURL)
        Log.safety.notice("new boot: shelves start empty, shelf record cleared")
    }
}
