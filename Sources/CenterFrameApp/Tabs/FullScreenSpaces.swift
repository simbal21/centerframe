import AppKit
import CenterFrameCore

/// Which displays show a full-screen app's Space right now (SPEC §7 "Auto-hide", MACOS.md fact
/// 180): the tab lanes there tuck away and the edge does not call them back, since no public API
/// brings a window behind a tab into a full-screen Space. Asked by `TabTucker`'s cover check
/// (app activation, desktop change, mouse rest, the 2 s safety timer), from the window list it
/// reads anyway. A window that fills a display is asked once for `AXFullScreen`, on the worker,
/// never on the main thread or the tap thread and never per mouse move. Frozen while Mission
/// Control shows (fact 23): nothing is asked of any app during its animation (fact 8).
@MainActor
final class FullScreenSpaces {
    /// Asks the window's app whether it is full screen (nil: no answer). Set by the tab lanes.
    var ask: (pid_t, CGWindowID, ScreenRect) async -> Bool? = { _, _, _ in nil }
    /// An answer came: the cover check runs again.
    var onAnswer: (() -> Void)?

    /// Answers per window that fills a display now, with the frame it had when asked (nil inside:
    /// the app did not answer). A window keeps its number in and out of full screen and may fill
    /// its display both ways, so an answer holds only on the same Space and at the same frame.
    private var answers: [CGWindowID: (frame: ScreenRect, answer: Bool?)] = [:]
    private var asking: Set<CGWindowID> = []
    /// Answers from before the last Space change or reset are dropped when they arrive.
    private var generation = 0
    /// Display frames showing a full-screen Space, as of the last look.
    private(set) var displays: Set<ScreenRect> = []

    func reset() {
        answers.removeAll()
        asking.removeAll()
        generation += 1
        displays.removeAll()
    }

    /// Entering and leaving full screen always switch Space: every window is asked again. Until
    /// the new answer comes, a display keeps what it showed, so tabs don't flash in and out.
    func spaceChanged() {
        answers.removeAll()
        asking.removeAll()
        generation += 1
    }

    /// The displays (by frame) whose active Space is a full-screen app's. `windows`: the on-screen
    /// normal windows, front to back, CenterFrame's own left out.
    /// `snapshot`: the look they come from.
    func update(windows: [WindowServer.Hit], displays frames: [ScreenRect], in snapshot: WindowServer.Snapshot) -> Set<ScreenRect> {
        if MissionControl.isShowing(in: snapshot) { return displays }
        let candidates = TabFullScreen.candidates(windows: windows.map { TabFullScreen.Window(id: $0.id, frame: $0.frame) },
                                                  displays: frames)
        let ids = Set(candidates.values.map(\.id))
        // A window that no longer fills a display is asked again if it does later (it may have
        // left full screen and come back, or been zoomed meanwhile).
        answers = answers.filter { ids.contains($0.key) }
        var result: Set<ScreenRect> = []
        for (display, candidate) in candidates {
            let frame = windows.first(where: { $0.id == candidate.id })?.frame
            if let known = answers[candidate.id], let frame, Snapping.matches(known.frame, frame, tolerance: 1) {
                if TabFullScreen.isFullScreen(candidate, answer: known.answer) { result.insert(display) }
                continue
            }
            // Not known yet (or resized meanwhile): keep what this display showed until it is.
            if displays.contains(display) { result.insert(display) }
            if !asking.contains(candidate.id), let hit = windows.first(where: { $0.id == candidate.id }) {
                askOnce(hit, display: display)
            }
        }
        displays = result
        return result
    }

    private func askOnce(_ hit: WindowServer.Hit, display: ScreenRect) {
        asking.insert(hit.id)
        let asked = generation
        Task { [weak self] in
            guard let self else { return }
            let answer = await self.ask(hit.pid, hit.id, hit.frame)
            guard self.generation == asked else { return }
            self.asking.remove(hit.id)
            self.answers[hit.id] = (hit.frame, answer)
            Log.tabs.notice("""
                window \(hit.id, privacy: .public) (app \(hit.pid, privacy: .public)) fills the display at \
                \(String(describing: display), privacy: .public): full screen \(answer.map { $0 ? "yes" : "no" } ?? "no answer", privacy: .public)
                """)
            self.onAnswer?()
        }
    }
}

extension WindowWorker {
    /// Whether the app calls its window full screen (`AXFullScreen`). The window is found by its
    /// number (D6), else by its frame (±3 pt). nil when the app does not answer or has no such window.
    func isFullScreen(pid: pid_t, windowID: CGWindowID, frame: ScreenRect) -> Bool? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, AX.messagingTimeout)
        guard let windows = AX.attribute(app, "AXWindows") as? [AXUIElement] else { return nil }
        let match = windows.first { AX.windowID(of: $0) == windowID }
            ?? windows.first { AX.frame(of: $0).map { Snapping.matches($0, frame, tolerance: 3) } == true }
        guard let match else { return nil }
        AXUIElementSetMessagingTimeout(match, AX.messagingTimeout)
        return AX.bool(match, "AXFullScreen")
    }
}
