import AppKit
import CenterFrameCore

/// An app the user opens from anywhere (the Dock, ⌘-Tab, Spotlight, a link, Finder's "Open in
/// Terminal", `open`, another app) whose windows all wait behind tabs: the tab of the one out last
/// opens, pinned (SPEC §7 "From anywhere", `AppOpen`). Where macOS would just have taken the open
/// window, the tab comes out instead; CenterFrame never closes a window an app opens itself.
///
/// Every activation of an app with tabs is judged by `AppOpen.classify` from what was seen around
/// it: a click on that app's Dock item (the Dock is asked which item was clicked,
/// `WindowWorker.dockItem`), ⌘ let go after ⌘-Tab and ⌘W/⌘M/⌘Q/⌘H (the key tap), every left click
/// in another app (what it landed on: a window, the wallpaper, anything else; a window click counts
/// from its mouse-up), the app in front quitting or hiding (told before or after the activation, or
/// seen gone at the decision), one of CenterFrame's own windows closing, the app in front before,
/// desktop changes, Mission Control, and CenterFrame's own activations
/// (`ShelfController.ownActivations`). A click on the Dock item of the app already in front brings
/// no activation notice, so the click itself is followed too. Every decision for an app that could
/// open a tab is logged (`notice`, kept by macOS); one that shows a window already only at debug.
///
/// Never two windows from us: an app that opens its own new window within 1.5 s after its tab came
/// out this way, or an app in front before that quits or hides meanwhile (macOS' own activation
/// after all), sends the pinned window back behind its tab (`TabOpenWatch`; nothing is closed).
///
/// Only the MacBook, a window on another desktop: there is no public way to switch desktops
/// (DECISIONS D5, D6). macOS itself switches to a desktop with the app's windows when it
/// activates it, if "When switching to an application, switch to a Space with open windows for
/// the application" is on (read for the log only, never written); the tab opens once that
/// desktop is the active one (looked at after each desktop change, for 3 s). For every trigger.
extension TabLaneController {
    /// How long a tab waiting for macOS to switch to its desktop still opens.
    private static let desktopSwitchWait: Double = 3

    private var uptime: Double { ProcessInfo.processInfo.systemUptime }
    private var ownPID: pid_t { ProcessInfo.processInfo.processIdentifier }

    /// Every app activation (`didActivateApplicationNotification`).
    func appActivated(_ pid: pid_t) {
        if frontApp != pid {
            previousFrontApp = frontApp
            frontApp = pid
        }
        guard pid != ownPID, lastTabs.contains(where: { $0.pid == pid }) else { return }
        let at = uptime
        let previous = previousFrontApp
        let missionControl = MissionControl.isShowing()
        // Only the MacBook (tabs on their own desktop): none of its tabbed windows on this desktop
        // now, so a desktop change that follows is macOS going to them. With a monitor the tabs are
        // on every desktop: a desktop change near an activation never counts.
        let elsewhere = (shelves.tabMode == .ownDesktop || shelves.isAlone)
            && !lastTabs.contains { $0.pid == pid && WindowServer.isOnScreen($0.window) }
        // Its windows now: one that appears later is the app's own answer (`watchAfterOpening`).
        let known = windowIDs(of: pid)
        let name = NSRunningApplication(processIdentifier: pid)?.localizedName ?? "?"
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(Int(AppOpen.quickWait * 1000)))
            guard var verdict = self?.classify(pid, at: at, previous: previous, missionControl: missionControl, elsewhere: elsewhere) else { return }
            // Not the Dock or ⌘-Tab: a little longer, so a window the app opens itself is seen
            // first (and a Dock click told late still counts). Showing a window already, it is decided.
            if verdict.waitsLonger, self?.blocker(pid) == nil {
                try? await Task.sleep(for: .milliseconds(Int((AppOpen.otherWait - AppOpen.quickWait) * 1000)))
                guard let again = self?.classify(pid, at: at, previous: previous, missionControl: missionControl, elsewhere: elsewhere) else { return }
                verdict = again
            }
            guard let self else { return }
            // No tab could open (the app shows a window, or has one out): an everyday activation,
            // only at debug.
            if let blocker = self.blocker(pid) {
                Log.tabs.debug("open: \(name, privacy: .public) (app \(pid, privacy: .public)) came to the front; \(blocker, privacy: .public)")
                return
            }
            switch verdict {
            case let .ignored(why):
                Log.tabs.notice("open: \(name, privacy: .public) (app \(pid, privacy: .public)) came to the front; no tab: \(why.rawValue, privacy: .public)")
            case let .opens(cause):
                Log.tabs.notice("open: \(name, privacy: .public) (app \(pid, privacy: .public)) came to the front by \(cause.rawValue, privacy: .public)")
                self.openTab(ofFrontApp: pid, known: known, previous: previous)
            }
        }
    }

    /// Why no tab of `pid` could open now (it shows a window, or has one out of its tab), or nil.
    private func blocker(_ pid: pid_t) -> String? {
        if let shown = shownWindow(of: pid) { return "it shows window \(shown.id) at \(shown.frame); no tab" }
        if lastTabs.contains(where: { $0.pid == pid && $0.isOut }) { return "a window of it is out of its tab already; no tab" }
        return nil
    }

    /// Every window of `pid` the window server knows (any desktop, out of sight too). Only for an
    /// app with tabs whose tab may open (main thread, one window-server call).
    private func windowIDs(of pid: pid_t) -> Set<CGWindowID> {
        Set(WindowServer.normalWindows(excludingPID: ownPID, for: .strayRescue).filter { $0.pid == pid }.map(\.id))
    }

    /// The verdict on `pid`'s activation at `at`, with all that is known now.
    private func classify(_ pid: pid_t, at: Double, previous: pid_t?, missionControl: Bool, elsewhere: Bool) -> AppOpen.Verdict {
        let now = uptime
        var clues = openClues
        clues.own = shelves.ownActivations.isOwn(pid, now: now)
        clues.missionControl = missionControl || MissionControl.isShowing()
        clues.switcherEnded = KeyTap.switcherEndedAt
        clues.closeKey = KeyTap.closeKeyAt
        // Only an ordinary app's quit or hide: launchers and helpers (Raycast, Alfred, 1Password's
        // quick access) hide themselves whenever they open something.
        let regular = previous.map { Self.isRegular($0) } ?? false
        clues.previousApp = regular ? previous : nil
        clues.previousAppLeft = regular && previous.map { previous in
            guard previous != pid, previous != ownPID else { return false }
            guard let app = NSRunningApplication(processIdentifier: previous) else { return true }
            return app.isTerminated || app.isHidden
        } ?? false
        clues.previousAppShowsWindow = previous.map { $0 == pid || showsAnyWindow($0) } ?? true
        clues.activatedOnOtherDesktop = elsewhere
        return AppOpen.classify(pid, activatedAt: at, now: now, clues: clues)
    }

    /// Whether `pid` has any ordinary window in sight here, one out of its tab included (a window
    /// waiting behind its tab is out of sight).
    private func showsAnyWindow(_ pid: pid_t) -> Bool {
        let displays = model.displays.map(\.frame)
        return WindowServer.normalWindows(excludingPID: ownPID).contains {
            $0.pid == pid && !ScreenGuard.isOutOfSight($0.frame, displays: displays)
        }
    }

    /// An ordinary window of `pid` in sight here that is not a tab's (a window out of its tab
    /// counts as out, `openTab`).
    private func shownWindow(of pid: pid_t) -> WindowServer.Hit? {
        let hidden = shelves.hiddenWindows
        let displays = model.displays.map(\.frame)
        return WindowServer.normalWindows(excludingPID: ownPID).first {
            $0.pid == pid && !hidden.contains($0.id) && !ScreenGuard.isOutOfSight($0.frame, displays: displays)
        }
    }

    /// Whether `pid` is an ordinary app (in the Dock, `.regular`). One already gone counts as one
    /// (a launcher or helper does not quit when it opens something).
    static func isRegular(_ pid: pid_t) -> Bool {
        NSRunningApplication(processIdentifier: pid).map { $0.activationPolicy == .regular } ?? true
    }

    /// An ordinary app quit or was hidden: macOS brings the next app to the front by itself.
    /// Launchers and helpers that hide themselves when they open something do not count.
    func appLeft(_ pid: pid_t, regular: Bool) {
        guard regular else { return }
        openClues.appLeft = AppOpen.Stamp(pid: pid, at: uptime)
    }

    /// The left button let go in another app: a window's close or minimize button acts now, so a
    /// click that went down on a window counts from here (a long press would else be over before
    /// the activation). Only when the latest mouse-down was on a window.
    func leftReleased() {
        guard lastDownOnWindow, let click = openClues.windowClick, uptime - click.at < 10 else { return }
        openClues.windowClick?.at = uptime
    }

    /// A left click in another app or the Dock (`ShelfMouse`'s global monitor): what it landed on
    /// (a window, the wallpaper) tells who brought the next app forward; on an app's Dock item that
    /// app may open its tab (when it comes to the front, or right away when it is in front already).
    ///
    /// The Dock's only window covers its whole display (MACOS.md fact 22, seen again on macOS
    /// 27.2), so the window server cannot tell a click on the bar from one beside it. A click near
    /// the Dock's edge (`AppOpen.mayBeOnDock`, no window list) asks the Dock which item is there.
    func clicked(at point: ScreenPoint) {
        lastDownOnWindow = false
        guard !lastTabs.isEmpty else { return }
        let at = uptime
        // What the click landed on matters only for another app's activation: with tabs of the
        // app in front alone, one window-server call per click is saved.
        let target = lastTabs.contains(where: { $0.pid != frontApp }) ? WindowServer.clickTarget(at: point, ownPID: ownPID) : .other
        guard AppOpen.mayBeOnDock(point, displays: model.displays.map { ($0.frame, $0.visibleFrame) }) else {
            noteClick(target, at: at)
            return
        }
        // Mission Control is drawn by the Dock: never ask it then (fact 8).
        guard !MissionControl.isShowing() else {
            Log.tabs.debug("dock: click at \(String(describing: point), privacy: .public) during Mission Control")
            return
        }
        guard let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else {
            Log.tabs.debug("dock: the Dock is not running")
            noteClick(target, at: at)
            return
        }
        let frontAtClick = frontApp
        Task { @MainActor [weak self] in
            guard let self else { return }
            guard let item = await self.shelves.worker.dockItem(dockPID: dock.processIdentifier, at: point) else {
                // Beside the bar: an ordinary click (everyday low in a window or on the wallpaper).
                self.noteClick(target, at: at)
                Log.tabs.debug("dock: click at \(String(describing: point), privacy: .public): no Dock item there")
                return
            }
            // Not an app's item (a folder, the Trash, a minimized window, a separator).
            guard item.subrole == AppOpen.appItemSubrole else {
                Log.tabs.notice("dock: click on \(item.title ?? "?", privacy: .private) (\(item.subrole ?? "no subrole", privacy: .public)): not an app's item")
                return
            }
            // An app that is not running has no tabs.
            guard let app = NSWorkspace.shared.runningApplications.first(where: {
                AppOpen.itemMatches(subrole: item.subrole, itemPath: item.path, itemTitle: item.title,
                                    appPath: $0.bundleURL?.resolvingSymlinksInPath().path, appName: $0.localizedName)
            }) else {
                Log.tabs.notice("dock: click on \(item.title ?? "?", privacy: .private) (\(item.path ?? "no path", privacy: .private)): no running app matches")
                return
            }
            let pid = app.processIdentifier
            guard self.lastTabs.contains(where: { $0.pid == pid }) else {
                Log.tabs.notice("dock: click on the Dock item of \(item.title ?? "?", privacy: .private) (app \(pid, privacy: .public)): it has no tab")
                return
            }
            self.openClues.dockItem = AppOpen.Stamp(pid: pid, at: at)
            Log.tabs.notice("dock: click on the Dock item of \(item.title ?? "?", privacy: .private) (app \(pid, privacy: .public))")
            // Not in front at the click: its activation decides (`appActivated`).
            guard frontAtClick == pid else { return }
            // Already in front: no activation follows. Its windows now (only for this case: every
            // desktop's windows are listed), then looked at once the click had its effect.
            let known = self.windowIDs(of: pid)
            try? await Task.sleep(for: .milliseconds(400))
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else {
                Log.tabs.notice("dock: app \(pid, privacy: .public) no longer in front 0.4 s after its Dock click")
                return
            }
            if let blocker = self.blocker(pid) {
                Log.tabs.debug("open: app \(pid, privacy: .public) was in front at its Dock click; \(blocker, privacy: .public)")
                return
            }
            Log.tabs.notice("open: app \(pid, privacy: .public) was in front at its Dock click")
            self.openTab(ofFrontApp: pid, known: known, previous: nil)
        }
    }

    /// What an ordinary click landed on, for the activation it may cause.
    private func noteClick(_ target: WindowServer.ClickTarget, at: Double) {
        switch target {
        case .desktop: openClues.wallpaperClick = at
        case let .window(pid):
            openClues.windowClick = AppOpen.Stamp(pid: pid, at: at)
            lastDownOnWindow = true
        case .other: break
        }
    }

    /// The active desktop changed: a tab waiting for its desktop may open now.
    func openTabWaitingForDesktop() {
        guard let waiting = pendingOpen else { return }
        guard waiting.until > uptime else {
            Log.tabs.notice("open: app \(waiting.pid, privacy: .public): macOS did not switch to its tab's desktop in time; no tab")
            pendingOpen = nil
            return
        }
        openTab(ofFrontApp: waiting.pid, known: waiting.known, previous: waiting.previous)
    }

    /// The app in front (still `pid`) has no ordinary window in sight and none out of its tab:
    /// the tab of its window out last comes out pinned. `known`: the app's windows at its
    /// activation (or the Dock click), so a window it opens itself afterwards is told apart.
    /// `previous`: the app in front before the activation (`watchAfterOpening`).
    private func openTab(ofFrontApp pid: pid_t, known: Set<CGWindowID>, previous: pid_t?) {
        guard model.isTrusted, !model.isPausedForSetup, shelves.draggingWindow == nil else {
            Log.tabs.notice("open: app \(pid, privacy: .public): no tab opens now (no access, setup open or a window dragged)")
            return
        }
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else {
            Log.tabs.notice("open: app \(pid, privacy: .public) is no longer in front; no tab")
            return
        }
        let tabs = lastTabs.filter { $0.pid == pid && !$0.isMirror }.sorted { ($0.tab.minY, $0.own.minY) < ($1.tab.minY, $1.own.minY) }
        guard !tabs.isEmpty else {
            Log.tabs.notice("open: app \(pid, privacy: .public) has no tab")
            return
        }
        let shown = shownWindow(of: pid)
        let candidates = tabs.map { AppOpen.Candidate(window: $0.window, lastOut: shelves.shelved[$0.window]?.lastOut) }
        guard let window = AppOpen.tabToOpen(candidates, hasVisibleWindow: shown != nil, hasWindowOut: tabs.contains(where: \.isOut)),
              let tab = tabs.first(where: { $0.window == window }) else {
            if let shown {
                Log.tabs.notice("open: app \(pid, privacy: .public) shows window \(shown.id, privacy: .public) at \(String(describing: shown.frame), privacy: .public); no tab opens")
            } else {
                Log.tabs.notice("open: app \(pid, privacy: .public) has a window out of its tab already; no tab opens")
            }
            if pendingOpen?.pid == pid { pendingOpen = nil }
            return
        }
        // Only the MacBook: its tab is on another desktop. macOS may switch there for the app.
        // (With a monitor the window hops here instead, `bringHere`.)
        if shelves.tabMode == .ownDesktop ? ownDesktopMembership(window) == .elsewhere : shelves.isAlone && shelves.isOnOtherDesktop(window) {
            if pendingOpen?.pid != pid {
                pendingOpen = (pid, uptime + Self.desktopSwitchWait, known, previous)
                Log.tabs.notice("open: window \(window, privacy: .public) waits on another desktop; \(Self.desktopSwitchSetting, privacy: .public)")
            }
            return
        }
        pendingOpen = nil
        Log.tabs.notice("open: window \(window, privacy: .public) of app \(pid, privacy: .public) comes out of its tab, pinned")
        pinOut(tab)
        watchAfterOpening(pid, pinned: tab, known: known, previous: previous)
    }

    /// The user's choice whether macOS switches to a desktop with an app's windows when the app
    /// is activated (System Settings ▸ Desktop & Dock ▸ Mission Control). Read only, for the log.
    private static var desktopSwitchSetting: String {
        let global = UserDefaults.standard.object(forKey: "AppleSpacesSwitchOnActivate") as? Bool
        let dock = UserDefaults(suiteName: "com.apple.dock")?.object(forKey: "workspaces-auto-swoosh") as? Bool
        let on = (global ?? true) && (dock ?? true)
        return on ? "macOS switches to it when it activates the app (setting on)"
                  : "macOS does not switch desktops for apps (setting off); the tab stays on its own desktop"
    }
}
