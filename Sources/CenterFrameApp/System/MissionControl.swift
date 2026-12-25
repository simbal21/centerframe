import AppKit
import CenterFrameCore
import os

/// Whether Mission Control is showing (MACOS.md fact 23): it adds extra screen-sized Dock
/// windows, so more than the fewest ever seen means it is open. The Dock draws it while the
/// previous app stays frontmost, so the frontmost app tells nothing. Window server only, fast
/// enough for the key tap. The key tap (on its own thread, fact 161) and the drag (main actor)
/// share this one baseline and one list of screens, behind a lock.
enum MissionControl {
    private struct State {
        var baseline = MissionControlBaseline()
        /// The screens, whole and top-left based, as the main actor last published them
        /// (`screensChanged`): AppKit is never asked off the main thread.
        var screens: [ScreenRect] = []
    }

    private static let state = OSAllocatedUnfairLock<State>(initialState: State())

    static func isShowing(in snapshot: WindowServer.Snapshot? = nil) -> Bool {
        check(in: snapshot).showing
    }

    /// Whether Mission Control shows, with the count and the baseline it was judged against (for
    /// the log). Same rule as `isShowing`.
    static func check(in snapshot: WindowServer.Snapshot? = nil) -> (showing: Bool, count: Int, baseline: Int?) {
        let screens = state.withLock { $0.screens }
        let count = WindowServer.dockScreenWindowCount(in: snapshot, screens: screens)
        return state.withLock { state in
            let showing = state.baseline.isShowing(count: count)
            return (showing, count, state.baseline.baseline)
        }
    }

    /// The fewest screen-sized Dock windows seen on this Space (for the log).
    static var baseline: Int? { state.withLock { $0.baseline.baseline } }

    /// The system is asleep or locked: the count reads 0 there, so nothing is learned until
    /// `startOver()` (device log 2026-11-10: a baseline of 0 ignored every drag after wake).
    static func hold() {
        state.withLock { $0.baseline.hold() }
    }

    /// Another Space, or things are calm again: the baseline starts over and the next count is
    /// this Space's normal count. Without this, a visit to a full-screen Space left a baseline of 0
    /// and every desktop afterwards looked like Mission Control: every drag and F3 were ignored
    /// (device log 2026-11-06, fact 23).
    static func startOver() {
        state.withLock { $0.baseline.startOver() }
    }

    static func spaceChanged() {
        startOver()
    }

    /// Screens changed (or are known for the first time): the normal number of Dock windows may
    /// have too, so the baseline starts over with the new list.
    static func screensChanged(_ screens: [ScreenRect]) {
        state.withLock { $0 = State(baseline: MissionControlBaseline(), screens: screens) }
    }
}
