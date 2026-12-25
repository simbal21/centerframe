import AppKit
import CenterFrameCore

/// Quitting and power-off (SPEC §9 "Quit", "logout / restart / shutdown"): every hidden window
/// comes back on screen before CenterFrame is gone or the apps save where their windows are.
/// Quitting has 3 s in all: the worker's pass first, then one last synchronous pass.
extension ShelfController {
    /// Before quitting: no new hiding, running layouts finish their current window move (one
    /// AX call on the worker), then every hidden window comes back.
    func prepareToQuit() async {
        isTerminating = true
        powerOffGeneration += 1   // a power-off resume timer must not wake the shelves again
        // A window carried by its pinned tab is moved no more; it comes back like any hidden one.
        for key in strips.keys { stopCarry(key) }
        await waitForMoves()
        // A relaunch must find the tabs of a display that is only briefly missing (`ShelfCarry`).
        carryBrieflyMissingBeforeQuit()
        await returnHiddenWindows()
    }

    /// Running layouts finish their current step and every queued worker call is done: after
    /// this no move of CenterFrame's can park a window again.
    private func waitForMoves() async {
        for _ in 0..<20 where isLayingOut {
            try? await Task.sleep(for: .milliseconds(50))
        }
        await worker.idle()
    }

    /// Quitting or powering off: every hidden window back on screen, staggered per lane. They
    /// stay on their shelves (a power-off that does not happen resumes them), and the ones whose
    /// return failed stay hidden in the record, for the next launch. Then every window owed.
    /// Only then the record learns where each one really landed (`returnedOnQuit`), from the app's
    /// own frame (capped; the window server's can be transformed for seconds, fact 166), so reading
    /// never costs a window its way back:
    /// the next launch puts it behind its tab again only while it still stands exactly there
    /// (device log 2026-11-05: staggered and kept larger by their apps, they stood neither at
    /// their card nor at its size).
    func returnHiddenWindows() async {
        let places = staggeredReturns(ledger.hiddenIDs.sorted())
        var failedPIDs: Set<pid_t> = []
        var returned: [CGWindowID] = []
        for (id, place) in places.sorted(by: { $0.key < $1.key }) {
            guard let key = ledger.hidden[id], let ref = windows.ref(of: id) else { continue }
            // An app that did not answer for one window will not answer for the next (fact 7).
            guard !failedPIDs.contains(ref.pid) else { continue }
            // A move still under way gives up at its next step.
            motion.cancel(id)
            if await bringOnScreen(ref, id: id, card: place, preferring: display(withKey: key.display)) {
                ledger.cameBack(id)
                returned.append(id)
            } else {
                failedPIDs.insert(ref.pid)
            }
        }
        saveRecord()
        await resumeFromRecord(force: true)
        // Read once all are back, so an app that settled its size a moment later is read as it
        // stands. At most `quitReadTime`; a window not read keeps no place and is judged by its
        // card at the next launch.
        let readUntil = ProcessInfo.processInfo.systemUptime + Self.quitReadTime
        for id in returned where shelved[id] != nil {
            guard ProcessInfo.processInfo.systemUptime < readUntil else { break }
            let landed: ScreenRect? = if let ref = windows.ref(of: id) { await worker.reportedFrame(of: ref) } else { nil }
            shelved[id]?.returnedOnQuit = landed
            // A carried tab comes back on its host, not at its card: its card is where it stands
            // now, so a relaunch finds it on its shelf there.
            if shelved[id]?.carriedFrom != nil, let landed { shelved[id]?.card = landed }
            Log.safety.notice("quit: window \(id, privacy: .public) landed at \(landed.map { String(describing: $0) } ?? "?", privacy: .public); the next launch puts it behind its tab again while it stays there")
        }
        saveRecord()
    }

    /// How long quitting may spend reading where the returned windows landed.
    private static let quitReadTime: Double = 0.2

    /// The last pass while CenterFrame terminates: synchronous (the run loop is ending), so
    /// Accessibility runs on the main thread here (the one exception, SPEC NFR), but capped: read
    /// first and skip an app that does not answer, and no AX call starts that could end past
    /// `deadline` (system uptime; each call waits at most `AX.messagingTimeout`), so quitting
    /// stays within its 3 s and logout's kill can't come first.
    func bringAllBackNow(until deadline: Double) {
        isTerminating = true
        /// Whether `calls` more AX calls fit before the deadline.
        func timeFor(_ calls: Int) -> Bool {
            ProcessInfo.processInfo.systemUptime + Double(calls) * Double(AX.messagingTimeout) <= deadline
        }
        let displays = model.displays.map(\.frame)
        var jobs: [(id: CGWindowID, ref: WindowRef, card: ScreenRect, display: DisplayInfo?)] = []
        for (id, place) in staggeredReturns(ledger.hiddenIDs.sorted()).sorted(by: { $0.key < $1.key }) {
            if let ref = windows.ref(of: id) { jobs.append((id, ref, place, ledger.hidden[id].flatMap { display(withKey: $0.display) })) }
        }
        for entry in ledger.owed.entries {
            let id = CGWindowID(entry.record.window)
            if let ref = ledger.ref(of: id) { jobs.append((id, ref, entry.record.card, display(withKey: entry.record.display))) }
        }
        var failedPIDs: Set<pid_t> = []
        // A read is two AX calls (position, size), a set three (size, position, size).
        for job in jobs {
            guard !failedPIDs.contains(job.ref.pid) else { continue }
            guard timeFor(2) else {
                Log.safety.notice("quit: time is up; the remaining windows stay in the record")
                break
            }
            // The app's own frame says whether it is out of sight, not the window server (fact 166).
            guard let current = AX.frame(of: job.ref.element) else {
                failedPIDs.insert(job.ref.pid)
                continue
            }
            if !ScreenGuard.isOutOfSight(current, displays: displays) {
                if shelved[job.id] != nil { shelved[job.id]?.returnedOnQuit = current }
                ledger.cameBackOnQuit(job.id)
                continue
            }
            guard let frame = comeBackFrame(card: job.card, id: job.id, preferring: job.display) else { continue }
            guard timeFor(3) else { break }
            AX.setFrame(job.ref.element, frame)
            // No time to read it back: it stays in the record (hidden), and the next launch finds it.
            guard timeFor(2) else { break }
            let landed = AX.frame(of: job.ref.element)
            let ok = landed.map { !ScreenGuard.isOutOfSight($0, displays: displays) } ?? false
            if ok {
                // Still on its shelf (a hidden one): the next launch puts it behind its tab again
                // while it stays there. An owed one only ever comes back, so nothing more.
                if shelved[job.id] != nil { shelved[job.id]?.returnedOnQuit = landed }
                ledger.cameBackOnQuit(job.id)
            } else {
                failedPIDs.insert(job.ref.pid)
            }
        }
        saveRecord()
    }

    /// Logout, restart or shutdown is coming: every hidden window back on screen now, before the
    /// apps save where their windows are. If the Mac doesn't go down after all, shelves resume
    /// after 90 s (only the latest power-off counts).
    func powerOffComing() {
        Log.safety.notice("power off: bringing hidden windows back first")
        isTerminating = true
        powerOffGeneration += 1
        let generation = powerOffGeneration
        Task {
            await waitForMoves()
            await returnHiddenWindows()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 90) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.powerOffGeneration == generation, self.isTerminating else { return }
                self.isTerminating = false
                // The layout puts them behind their tabs again; the next quit records anew.
                for id in self.shelved.keys { self.shelved[id]?.returnedOnQuit = nil }
                self.layoutAll()
            }
        }
    }
}
