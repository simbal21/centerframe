import AppKit
import CenterFrameCore

/// Mini players (SPEC §10): a music app's window joining a shelf or a tab switches to the app's
/// OWN mini player (its menu item, MACOS.md fact 108), which then takes the place on the shelf;
/// F3 on it switches back and brings the big window into the frame. Only apps CenterFrame
/// switched itself are switched back, and only while that is still true: an app the user
/// switched back by hand, or whose mini player is gone, is forgotten. CenterFrame never draws a
/// player of its own (D4). Spotify 1.3 offers no reachable item (fact 109): the press finds
/// nothing and it stays an ordinary window.
@MainActor
final class MiniPlayers {
    private struct Entry {
        let bigWindow: CGWindowID
        /// The mini player's window, when it is an ordinary window CenterFrame found.
        var miniWindow: CGWindowID?
    }

    private let worker: WindowWorker
    weak var shelves: ShelfController?

    private var opened: [pid_t: Entry] = [:]
    private var busy: Set<pid_t> = []

    /// How long an app gets to show its mini player (or big window) after the menu item.
    private static let settle: Duration = .milliseconds(600)

    init(worker: WindowWorker) {
        self.worker = worker
    }

    static func applies(to pid: pid_t) -> Bool {
        guard let id = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier else { return false }
        return MiniPlayer.bundleIDs.contains(id)
    }

    /// The MacBook alone (tabs only): a music app dropped into the drop box switches to its mini
    /// player, which stays on screen just right of the tab lane: a real window, no tab.
    /// Returns false (nothing changed; the caller makes a tab as usual) when the app has no
    /// enabled switch item or no mini player window appears.
    func showBesideLane(_ big: WindowRef, id: CGWindowID, returnTo frame: ScreenRect?, on display: DisplayInfo) async -> Bool {
        let pid = big.pid
        validate(pid)
        guard Self.applies(to: pid), opened[pid] == nil, !busy.contains(pid) else { return false }
        busy.insert(pid)
        defer { busy.remove(pid) }
        guard await worker.pressMiniPlayerItem(pid: pid, .open) != nil else { return false }
        try? await Task.sleep(for: Self.settle)
        guard let mini = WindowServer.frontWindow(pid: pid),
              MiniPlayer.canBeMiniPlayer(mini.frame.size, isBigWindow: mini.id == id),
              let ref = await worker.window(pid: pid, matching: mini.frame, windowID: mini.id) else {
            // No mini window found: switch back so the big window is there for its tab (the app
            // may need a moment before it offers the switch back).
            for _ in 0..<2 {
                if await worker.pressMiniPlayerItem(pid: pid, .close) != nil {
                    Log.ax.notice("mini player: no mini window appeared; switched back, the window becomes a tab")
                    try? await Task.sleep(for: Self.settle)
                    return false
                }
                try? await Task.sleep(for: Self.settle)
            }
            // Still in its mini mode: remembered, so F3 or the next drop can switch it back; no tab
            // for a big window the app has hidden itself.
            opened[pid] = Entry(bigWindow: id, miniWindow: nil)
            Log.ax.notice("mini player: switched, but its window was not found; left as the app shows it")
            return true
        }
        // The big window waits (hidden by the app) where it was before the drag, so switching back
        // brings it back there, fully on screen.
        if let frame { await worker.setFrame(big, to: frame) }
        let place = TabsOnly.miniPlayerFrame(size: mini.frame.size, visible: display.visibleFrame)
        await worker.setFrame(ref, to: place)
        opened[pid] = Entry(bigWindow: id, miniWindow: mini.id)
        Log.ax.notice("mini player: shown beside the tab lane at \(String(describing: place), privacy: .public)")
        return true
    }

    /// A window was parked. For a music app: switch to the mini player and park that instead.
    func parked(pid: pid_t, window id: CGWindowID, in zone: Zone, on display: DisplayInfo) {
        validate(pid)
        guard Self.applies(to: pid), opened[pid] == nil, !busy.contains(pid) else { return }
        busy.insert(pid)
        Task {
            defer { busy.remove(pid) }
            guard await worker.pressMiniPlayerItem(pid: pid, .open) != nil else { return }
            opened[pid] = Entry(bigWindow: id)
            try? await Task.sleep(for: Self.settle)
            // The mini player is the app's front normal window now, unless the app keeps it
            // floating above everything (then it stays where the app puts it).
            guard let mini = WindowServer.frontWindow(pid: pid), mini.id != id,
                  let ref = await worker.window(pid: pid, matching: mini.frame, windowID: mini.id) else { return }
            opened[pid]?.miniWindow = mini.id
            shelves?.park(ref, id: mini.id, size: mini.frame.size, in: zone, on: display)
        }
    }

    /// What F3's mini-player step did.
    enum SwitchBack {
        /// Nothing to do: F3 acts on the window as usual.
        case notApplicable
        /// Switched back; the big window the caller brings into the frame.
        case big(WindowHit)
        /// Switched back, but no big window showed up: move nothing.
        case noBigWindow
    }

    /// F3 on a music app's mini player: switch back and return the big window, which the caller
    /// then brings into the frame. Only a mini player CenterFrame opened itself (SPEC §10:
    /// "only what CenterFrame switched is switched back"); one the user opened, or
    /// one from before a restart, is an ordinary window to F3.
    func switchBack(pid: pid_t, from hit: WindowHit) async -> SwitchBack {
        validate(pid)
        guard let entry = opened.removeValue(forKey: pid) else { return .notApplicable }
        guard await worker.pressMiniPlayerItem(pid: pid, .close) != nil else { return .notApplicable }
        try? await Task.sleep(for: Self.settle)
        if let frame = WindowServer.bounds(of: entry.bigWindow), WindowServer.isOnScreen(entry.bigWindow),
           let ref = await worker.window(pid: pid, matching: frame, windowID: entry.bigWindow) {
            return .big(WindowHit(window: ref, frame: frame))
        }
        return await bigWindow(pid: pid, notMini: entry.miniWindow ?? hit.window.windowID)
    }

    /// The app's front window after switching back, if it is not the mini player.
    private func bigWindow(pid: pid_t, notMini mini: CGWindowID?) async -> SwitchBack {
        guard let front = WindowServer.frontWindow(pid: pid), front.id != mini,
              let ref = await worker.window(pid: pid, matching: front.frame, windowID: front.id) else {
            Log.ax.notice("mini player: switched back, but no big window appeared; nothing moved")
            return .noBigWindow
        }
        return .big(WindowHit(window: ref, frame: front.frame))
    }

    /// A window left its shelf. The big window, still on screen (moved elsewhere, not hidden by
    /// the switch): the mini player goes too. The mini window gone: forget the app.
    func left(window id: CGWindowID, pid: pid_t) {
        guard let entry = opened[pid] else { return }
        if id == entry.bigWindow, WindowServer.isOnScreen(id) {
            opened[pid] = nil
            if entry.miniWindow.map(WindowServer.isOnScreen) ?? true {
                Task { _ = await worker.pressMiniPlayerItem(pid: pid, .close) }
            }
        } else if id == entry.miniWindow, !WindowServer.isOnScreen(id) {
            opened[pid] = nil
        }
    }

    func appQuit(_ pid: pid_t) {
        opened[pid] = nil
    }

    /// Forgets an app whose mini player is no longer up: its mini window is gone, or the user
    /// brought the big window back by hand.
    private func validate(_ pid: pid_t) {
        guard let entry = opened[pid] else { return }
        let miniGone = entry.miniWindow.map { !WindowServer.isOnScreen($0) } ?? false
        let bigBack = entry.miniWindow != nil && WindowServer.isOnScreen(entry.bigWindow)
            && WindowServer.frontWindow(pid: pid)?.id == entry.bigWindow
        if miniGone || bigBack { opened[pid] = nil }
    }
}
