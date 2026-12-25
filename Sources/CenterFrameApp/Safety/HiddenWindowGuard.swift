import AppKit
import CenterFrameCore

/// Runs the hard rule's check (DECISIONS D7: a window is out of sight only while its tab is
/// reachable) on every event that can break it, and keeps the corner cover over the 1 pt
/// leftovers of parked windows. The rule itself is `ShelfController.checkHiddenInvariant`.
@MainActor
final class HiddenWindowGuard {
    private let model: AppModel
    private let shelves: ShelfController
    private let tabs: TabLaneController
    /// The 1 pt leftovers of windows parked in a corner, covered with the desktop picture.
    private let cornerCover = CornerCoverController()
    /// Safety net: while any window is hidden or owed a way back, a slow timer backs up the
    /// event-driven checks and retries the returns that failed.
    private var backstop: Timer?
    private var recheckPending = false

    init(model: AppModel, shelves: ShelfController, tabs: TabLaneController) {
        self.model = model
        self.shelves = shelves
        self.tabs = tabs
    }

    /// Checks now, and once more after 2.5 s (the grace may not have run out yet). One re-check
    /// waits at a time, so a burst of events costs one extra look (MACOS.md fact 76).
    func checkSoon() {
        check()
        // An event: the net is close again, if it had been stretched.
        if let backstop, backstop.fireDate.timeIntervalSinceNow > 6 { scheduleBackstop() }
        guard !recheckPending, !shelves.hiddenWindows.isEmpty else { return }
        recheckPending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
            MainActor.assumeIsolated {
                self?.recheckPending = false
                self?.check()
            }
        }
    }

    /// The first window went out of sight or the last one came back: the 5 s backstop exists
    /// only while a window is hidden or owed a way back.
    func hiddenPresenceChanged() {
        if !shelves.hasWindowsOutOfSight {
            backstop?.invalidate()
            backstop = nil
        } else if backstop == nil {
            scheduleBackstop()
        }
        updateCornerCover()
    }

    /// Every 5 s, but rarely while nobody uses the Mac and nothing is owed (`SafetyPace`).
    private func scheduleBackstop() {
        backstop?.invalidate()
        let urgent = !shelves.ledger.owed.isEmpty || !shelves.transitions.isCalm
        let wait = SafetyPace.hiddenCheck(idle: UserActivity.idleSeconds, urgent: urgent)
        let timer = Timer(timeInterval: wait, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.scheduleBackstop()
                self.check()
                self.retryReturns()
            }
        }
        timer.tolerance = wait / 5
        RunLoop.main.add(timer, forMode: .common)
        backstop = timer
    }

    /// Windows owed a way back are tried again (each after its back-off: an app that hangs is
    /// not asked at every tick).
    private func retryReturns() {
        guard !shelves.ledger.owed.isEmpty, model.isTrusted else { return }
        Task { await shelves.resumeFromRecord() }
    }

    private func check() {
        updateCornerCover()
        // Sleep, lock, wake or displays coming and going: macOS reports displays, Spaces and
        // windows that are about to change again (device log 2026-11-04: four tabs lost on wake).
        // Nothing is released then; the clocks pause (only displays changing) or start over, and
        // the check runs again once things are calm (`SystemTransitions.onCalm`).
        guard shelves.transitions.isCalm else {
            shelves.holdHiddenWatchdog()
            return
        }
        // On a full-screen app's Space the tabs stay away on purpose: no check there (the
        // clocks start over once back on a desktop).
        if tabs.isOnSpaceWithoutTabs {
            shelves.resetHiddenWatchdog()
            return
        }
        shelves.checkHiddenInvariant(visibleTabs: tabs.windowsWithVisibleTab().union(shelves.exemptFromWatchdog))
    }

    private func updateCornerCover() {
        let displays = model.displays.map(\.frame)
        // One window-server call for all of them.
        let hidden = shelves.hiddenWindows
        let onScreen = hidden.isEmpty ? [:] : WindowServer.onScreenFrames()
        let parked = hidden.compactMap { id -> (id: CGWindowID, frame: ScreenRect)? in
            guard let frame = onScreen[id],
                  displays.contains(where: { HidingSpot.isInCorner(frame, display: $0) }) else { return nil }
            return (id, frame)
        }
        cornerCover.update(parked: parked)
    }
}
