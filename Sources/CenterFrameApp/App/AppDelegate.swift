import AppKit
import CenterFrameCore

/// Wires the parts together and starts them once Accessibility works. CenterFrame lives in the
/// menu bar only (LSUIElement).
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var model: AppModel!
    private var overlay: OverlayController!
    private var drag: DragController!
    private var shelves: ShelfController!
    private var tabs: TabLaneController!
    private var shelfMouse: ShelfMouse!
    private var commands: WindowCommands!
    private var menu: MenuController!
    private var windows: WindowPresenter!
    private var windowSets: WindowSetController!
    private var hiddenGuard: HiddenWindowGuard!
    private var transitions: SystemTransitions!
    private var observers: [NSObjectProtocol] = []
    /// Screen-parameter notices since launch (for the log).
    private var screenChangeCount = 0
    /// Started once Accessibility works (`activate`).
    private var activated = false
    private var quitPrepared = false
    /// When quitting must be done: 3 s after it began (SPEC §9), for both passes together.
    private var quitDeadline: Double?
    /// The worker's pass gets this much of the 3 s; the last, synchronous pass the rest.
    private static let quitTotal = 3.0, workerShare = 2.25
    private var keyBackstop: Timer?
    private static let requestedTrustKey = "didRequestAccessibility"

    func applicationDidFinishLaunching(_ notification: Notification) {
        wire()
        observeSystem()
        Log.app.notice("launch: accessibility trusted \(self.model.isTrusted, privacy: .public)")
        keepKeysAlive()
        openSetupIfNeeded()
    }

    /// Makes every part and connects their callbacks.
    private func wire() {
        let model = AppModel()
        let worker = WindowWorker()
        let overlay = OverlayController(model: model)
        self.model = model
        self.overlay = overlay
        let transitions = SystemTransitions(model: model)
        self.transitions = transitions
        shelves = ShelfController(model: model, worker: worker, transitions: transitions)
        shelves.animator = WindowAnimator()
        drag = DragController(model: model, overlay: overlay, worker: worker)
        drag.shelves = shelves
        overlay.outlined = { [weak self] zones, display in self?.shelves.outlined(zones, on: display) ?? zones }
        // A reload or reset of the config file can switch focus mode too: the icon follows.
        model.onProfilesChanged = { [weak self] in
            self?.shelves.layoutAll()
            self?.menu?.refreshIcon()
        }
        commands = WindowCommands(model: model, worker: worker)
        commands.shelves = shelves
        let miniPlayers = MiniPlayers(worker: worker)
        miniPlayers.shelves = shelves
        shelves.miniPlayers = miniPlayers
        commands.miniPlayers = miniPlayers
        tabs = TabLaneController(model: model, shelves: shelves)
        hiddenGuard = HiddenWindowGuard(model: model, shelves: shelves, tabs: tabs)
        commands.dragF3Handler = { [weak self] in self?.drag.f3Pressed() ?? false }
        drag.onWindowMove = { [weak self] moving in self?.tabs.tucker.setWindowMoving(moving) }
        commands.toggleFocusMode = { [weak self] in self?.toggleFocusMode() }
        commands.bringAllBack = { [weak self] in self?.shelves.bringEverythingBack(reason: "user") }
        windows = WindowPresenter(model: model, overlay: overlay)
        windowSets = WindowSetController(model: model, worker: worker, shelves: shelves)
        menu = MenuController(model: model)
        menu.windowSets = windowSets
        menu.openSettings = { [weak self] in self?.windows.showSettings() }
        menu.openSetup = { [weak self] in self?.windows.showSetup() }
        menu.toggleFocusMode = { [weak self] in self?.toggleFocusMode() }
        menu.bringAllBack = { [weak self] in self?.shelves.bringEverythingBack(reason: "user") }
        menu.hotKeyWarnings = { [weak self] in self?.commands.hotKeyWarnings ?? [] }
        menu.windowsOutOfSight = { [weak self] in
            guard let shelves = self?.shelves else { return 0 }
            return shelves.ledger.outOfSightCount
        }
        windows.onSetupEnded = { [weak self] in
            guard let self else { return }
            self.model.refreshTrust()
            if self.model.isTrusted {
                self.shelves.resumeAfterSetup()
                self.tabs.refresh()
            }
        }
        shelfMouse = ShelfMouse(model: model, shelves: shelves)
        shelfMouse.onMouseMoved = { [weak self] point in self?.tabs.mouseMoved(to: point) }
        shelfMouse.onMouseDown = { [weak self] in self?.tabs.endRename(save: true, restoreFocus: false) }
        shelfMouse.onLeftClick = { [weak self] point in self?.tabs.clicked(at: point) }
        shelfMouse.onLeftRelease = { [weak self] in
            self?.tabs.leftReleased()
            // A click or a resize may have put a window over the tabs, or off them.
            self?.tabs.tucker.requestCheck(after: 0.3)
        }
        shelfMouse.tabsNeedMoves = { [weak self] in self?.tabs.needsMouseMoves ?? false }
        shelfMouse.dragCancelled = { [weak self] in self?.drag.wasCancelled ?? false }
        shelves.onRevealChanged = { [weak self] in self?.shelfMouse.updateMoves() }
        tabs.onMouseNeedChanged = { [weak self] in self?.shelfMouse.updateMoves() }
        // The hard rule (a hidden window needs a reachable tab): checked on every event that can break it.
        tabs.onTabsChanged = { [weak self] in self?.hiddenGuard.checkSoon() }
        shelves.onHiddenPresenceChanged = { [weak self] in self?.hiddenGuard.hiddenPresenceChanged() }
        model.onTrustGained = { [weak self] in self?.trustGained() }
        model.onTrustLost = { [weak self] in self?.trustLost() }
        // The taps run on their own thread and decide from what they are handed (MACOS.md fact 161).
        model.onKeyTapContextChanged = { KeyTap.shared.publish($0) }
        model.frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        model.keyTapContextMayHaveChanged()
        MissionControl.screensChanged(model.keyTapContext.screens)
        // The tap thread checks the permission (`TrustWatch`) and has already stopped the taps when
        // it saw it go (fact 160). Either way the main path follows: the model reads the
        // permission (a loss counts after a second "no"), and whatever is missing starts again
        // when it is there (a brief "no" must not leave the taps removed).
        TapThread.shared.onTrustChanged = { [weak self] in self?.ensureKeysRunning(reason: "trust watch") }
        transitions.onDisplaysGone = { [weak self] gone in self?.shelves.displaysGone(gone) }
        transitions.onCalm = { [weak self] in self?.calmAgain() }
        transitions.onUnrest = { [weak self] in
            self?.shelves.holdHiddenWatchdog()
            MissionControl.hold()
        }
    }

    /// Mission Control's baseline starts over now and is counted afresh 0.5 s later, once the
    /// Space change or the calm is over, so it is the normal count before anything asks
    /// (MACOS.md fact 23). The reason goes into the log.
    private func recountMissionControl(reason: String) {
        MissionControl.startOver()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            MissionControl.startOver()
            _ = MissionControl.isShowing()
            Log.app.notice("mission control: baseline \(MissionControl.baseline.map(String.init) ?? "?", privacy: .public) Dock screen window(s) on this Space (\(reason, privacy: .public))")
        }
    }

    /// Sleep, lock, wake or a display change is over (SPEC §9): everything is checked again on
    /// the state as it is now. Carried tabs whose display is back go home, the tab mode follows
    /// the displays, every shelf is laid out, lost windows are looked for, and the watchdog
    /// starts its clocks afresh.
    private func calmAgain() {
        model.refreshDisplays()
        let keys = Set(model.displays.map(\.identity.key))
        shelves.displaysChanged(disconnected: Set(shelves.book.shelves.keys.map(\.display)).subtracting(keys))
        shelves.carryBack()
        tabs.refresh()
        shelves.layoutAll()
        hiddenGuard.checkSoon()
        rescueSoon(after: [0.5])
        recountMissionControl(reason: "calm again")
    }

    /// ⌃⇧F3 or the menu: focus mode on or off, and the menu bar icon shows which.
    private func toggleFocusMode() {
        shelves.toggleFocusMode()
        menu.refreshIcon()
    }

    /// Displays, desktops, sleep, app launches, logout: each can leave a window where nobody sees it.
    private func observeSystem() {
        let workspace = NSWorkspace.shared.notificationCenter
        func onWorkspace(_ name: Notification.Name, _ body: @escaping @MainActor (AppDelegate) -> Void) {
            observers.append(workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { if let self { body(self) } }
            })
        }
        func onApp(_ name: Notification.Name, _ body: @escaping @MainActor (AppDelegate) -> Void) {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { if let self { body(self) } }
            })
        }
        onWorkspace(NSWorkspace.activeSpaceDidChangeNotification) { app in
            // Mission Control's baseline is per Space (fact 23): counted afresh once the switch is
            // over, so it is this Space's normal count before anything asks.
            app.recountMissionControl(reason: "desktop changed")
            // Which windows are on screen changed: no capture uses the list from before (fact 162).
            ShareableContent.invalidate()
            app.hiddenGuard.checkSoon()
            // Windows waiting on the desktop the user just came to can go behind their tabs now.
            app.shelves.desktopChanged()
            // A window left in a hiding spot on this desktop, which Accessibility could not reach
            // from the one before (fact 140), comes back now (D7; device log 2026-11-05).
            // Twice: the window server's view right after a switch can be transformed (fact 166).
            app.rescueSoon(after: [1, 4])
        }
        onApp(NSApplication.didChangeScreenParametersNotification) { $0.screensChanged() }
        // The key tap decides from the front app the main actor last saw (fact 161).
        onWorkspace(NSWorkspace.didActivateApplicationNotification) { app in
            app.model.frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        }
        // The permission can be changed in System Settings at any time; check when we come back.
        onApp(NSApplication.didBecomeActiveNotification) { $0.becameActive() }
        // Some app's Accessibility permission changed (undocumented notice, MACOS.md fact 160): only
        // a hint to ask again at once, on the tap thread and here; `AXIsProcessTrusted` decides.
        observers.append(DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.apple.accessibility.api"), object: nil, queue: .main
        ) { [weak self] _ in
            TapThread.shared.checkTrustSoon(reason: "accessibility notice")
            // The permission may be written a moment after the notice.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                TapThread.shared.checkTrustSoon(reason: "accessibility notice, 0.5 s later")
                MainActor.assumeIsolated { self?.model.refreshTrust() }
            }
        })
        // Where the permission is taken away: the tap thread looks closely while it runs (fact 160).
        let settingsID = "com.apple.systempreferences"
        TapThread.shared.setSettingsOpen(!NSRunningApplication.runningApplications(withBundleIdentifier: settingsID).isEmpty)
        for (name, open) in [(NSWorkspace.didLaunchApplicationNotification, true), (NSWorkspace.didTerminateApplicationNotification, false)] {
            observers.append(workspace.addObserver(forName: name, object: nil, queue: .main) { note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                if app?.bundleIdentifier == settingsID { TapThread.shared.setSettingsOpen(open) }
            })
        }
        // The stray rescue after wake runs once things are calm (`calmAgain`).
        for name in [NSWorkspace.sessionDidBecomeActiveNotification, NSWorkspace.didWakeNotification] {
            onWorkspace(name) { app in app.ensureKeysRunning(reason: "session active / wake") }
        }
        // Apps reopen their windows (maybe where CenterFrame had hidden them) a moment after launch (fact 110).
        onWorkspace(NSWorkspace.didLaunchApplicationNotification) { $0.rescueSoon(after: [2, 6]) }
        // Logout, restart, shutdown: windows back on screen before the apps save their state (fact 72).
        onWorkspace(NSWorkspace.willPowerOffNotification) { $0.shelves.powerOffComing() }
    }

    /// Displays came, went or changed. A display missing now may be back in a moment (wake,
    /// reconnecting): nothing of its shelves or tabs is given up (`SystemTransitions`); the
    /// displays that are there are laid out at once, and everything is checked again once calm.
    private func screensChanged() {
        let previous = model.displays
        let before = Set(previous.map(\.identity.key))
        model.refreshDisplays()
        let after = Set(model.displays.map(\.identity.key))
        // Each notice makes things "under way" for 3 s: the log says how often they come and why
        // (MACOS.md Open, "didChangeScreenParameters frequency").
        screenChangeCount += 1
        Log.displays.notice("screen parameters changed (#\(self.screenChangeCount, privacy: .public) since launch): \(DisplayDiff.describe(before: previous, after: self.model.displays), privacy: .public)")
        transitions.displaysChanged()
        shelves.displaysChanged(disconnected: before.subtracting(after))
        // The key tap gets the new screens first, then Mission Control starts its baseline over
        // with the same list.
        model.keyTapContextMayHaveChanged()
        MissionControl.screensChanged(model.keyTapContext.screens)
        shelves.layoutAll()
        hiddenGuard.checkSoon()
        overlay.prune(keeping: after)
    }

    private func becameActive() {
        model.refreshTrust()
        if model.isTrusted {
            // No-op when running; retries a refused tap.
            if KeyTap.shared.start() { commands.applyBindings() }
            DetentTap.shared.start()
        } else {
            stopTaps()
        }
    }

    /// A tap from before a revoked permission is dead (fact 40) and can freeze the Mac (fact 160);
    /// the Carbon hotkeys take over what they can. The tap thread may have stopped the taps already.
    private func stopTaps() {
        KeyTap.shared.stop()
        DetentTap.shared.stop()
        commands.applyBindings()
    }

    /// Accessibility was taken away: nothing can move a window now, so the tabs go and the taps
    /// stop. Hidden windows stay where they are; the menu bar icon and the menu say so until
    /// access is back.
    private func trustLost() {
        Log.app.notice("accessibility permission lost; \(self.shelves.hiddenWindows.count, privacy: .public) window(s) hidden")
        tabs?.stop()
        shelfMouse?.stop()
        stopTaps()
        menu?.refreshIcon()
    }

    /// The setup assistant (SPEC §2) opens by itself on first launch, when the permission is
    /// missing or broken, or when asked for with `--args -CFShowSetup YES`.
    private func openSetupIfNeeded() {
        let forced = UserDefaults.standard.bool(forKey: "CFShowSetup")
        let plan = SetupFlow.atLaunch(forced: forced, completed: model.config.setupCompleted)
        Log.app.notice("launch: setup \(forced ? "requested" : plan == .confirmAccessFirst ? "done before" : "first run", privacy: .public)")
        switch plan {
        case let .open(step):
            if !model.isTrusted { requestTrustOnce() }
            // Shown before anything starts moving: paused at once.
            windows.showSetup(startAt: step)
            if model.isTrusted { activate() }
        case .confirmAccessFirst:
            if model.isTrusted { activate() }
            confirmAccessAtLaunch()
        }
    }

    /// macOS shows its own prompt only once (fact 95); later the assistant opens the pane.
    private func requestTrustOnce() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: Self.requestedTrustKey) else { return }
        defaults.set(true, forKey: Self.requestedTrustKey)
        AX.requestTrust()
    }

    /// Quitting waits for running shelf layouts and brings hidden windows back first (SPEC §9),
    /// at most 3 s in all: one deadline from here for both passes.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !quitPrepared, shelves != nil else { return .terminateNow }
        if quitDeadline == nil { quitDeadline = ProcessInfo.processInfo.systemUptime + Self.quitTotal }
        // Quitting always works: if the window worker hangs on an app that doesn't answer, go
        // on after its share anyway (applicationWillTerminate still tries every hidden window,
        // in what is left of the 3 s).
        let finish: @MainActor () -> Void = { [weak self] in
            guard let self, !self.quitPrepared else { return }
            self.quitPrepared = true
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        Task { [weak self] in
            await self?.shelves.prepareToQuit()
            finish()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.workerShare) {
            MainActor.assumeIsolated {
                if !self.quitPrepared { Log.app.notice("quit: window worker didn't finish in time; quitting anyway") }
                finish()
            }
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        // The taps have no job left: stopped first, then their thread ends (fact 161).
        KeyTap.shared.stop()
        DetentTap.shared.stop()
        TapThread.shared.stop()
        AppDesktop.releaseAll()
        // No window may stay out of sight once CenterFrame is gone: the last, capped pass (most
        // came back in `prepareToQuit` already, on the worker), in what is left of the 3 s.
        shelves?.bringAllBackNow(until: quitDeadline ?? ProcessInfo.processInfo.systemUptime + Self.quitTotal)
        model.flushPendingSave()
    }

    /// Right after login, macOS may not have the Accessibility permission or the event-tap service
    /// ready yet, and a menu-bar app is rarely activated afterwards to notice (fact 40). So: for
    /// 60 s after launch check every 2 s and start whatever is missing. After that the taps
    /// re-enable themselves when macOS disables them, and wake / session-active notifications
    /// re-check; a slow backstop remains for a missed event (fact 39).
    private func keepKeysAlive() {
        Task { @MainActor [weak self] in
            for _ in 0..<30 {
                try? await Task.sleep(for: .seconds(2))
                self?.ensureKeysRunning(reason: nil)
            }
            guard let self else { return }
            // Also starts a tap again that was removed (the trust watch, fact 160) and missed its
            // way back.
            let timer = Timer(timeInterval: 300, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.ensureKeysRunning(reason: "backstop") }
            }
            timer.tolerance = 60
            RunLoop.main.add(timer, forMode: .common)
            self.keyBackstop = timer
        }
    }

    private func ensureKeysRunning(reason: String?) {
        model.refreshTrust()   // fires onTrustGained → activate() when the permission appears
        guard model.isTrusted else { return }
        if !activated {
            Log.app.notice("activating late (\(reason ?? "launch check", privacy: .public))")
            activate()
        } else if !KeyTap.shared.isRunning, KeyTap.shared.start() {
            Log.keys.notice("key tap started late (\(reason ?? "launch check", privacy: .public))")
            commands.applyBindings()
        }
        if !DetentTap.shared.isRunning, DetentTap.shared.start() {
            Log.drag.notice("detent tap started late (\(reason ?? "launch check", privacy: .public))")
        }
        KeyTap.shared.ensureEnabled()
        DetentTap.shared.ensureEnabled()
    }

    /// Setup was done before: right after login Accessibility can answer badly for a moment, or
    /// seem missing (fact 13), so look five times, a second apart, before calling it missing or
    /// broken and opening the assistant. A grant that shows up meanwhile starts everything
    /// (`refreshTrust` → `trustGained`).
    private func confirmAccessAtLaunch() {
        Task { [weak self] in
            for attempt in 0..<SetupFlow.launchChecks {
                guard let self else { return }
                // Locked, asleep or another session: apps hand out no windows, so the probe would
                // call a working grant broken. Wait until things are calm, then count.
                if !self.transitions.isCalm {
                    Log.app.notice("launch: accessibility check waits until the screen is back")
                    while !self.transitions.isCalm { try? await Task.sleep(for: .seconds(1)) }
                }
                self.model.refreshTrust()
                let probe = self.model.isTrusted ? await SetupController.probeInBackground() : .nothingToRead
                let access = AccessState.from(trusted: self.model.isTrusted, probe: probe)
                if access.isUsable {
                    Log.app.notice("launch: accessibility \(String(describing: access), privacy: .public)")
                    return
                }
                Log.app.notice("launch: accessibility \(String(describing: access), privacy: .public) (check \(attempt + 1) of \(SetupFlow.launchChecks, privacy: .public))")
                try? await Task.sleep(for: .seconds(SetupFlow.launchCheckInterval))
            }
            guard let self else { return }
            if !self.model.isTrusted { self.requestTrustOnce() }
            self.windows.showSetup(startAt: .access)
        }
    }

    private func trustGained() {
        Log.app.notice("accessibility permission granted")
        menu?.refreshIcon()
        activate()
        // Layouts that waited while the assistant was open, in case it closed before the
        // permission came; the record is read again for windows left out of sight meanwhile.
        if !model.isPausedForSetup { shelves.resumeAfterSetup() }
        Task { [weak self] in
            await self?.shelves.resumeFromRecord(force: true)
            self?.shelves.layoutAll()
        }
    }

    /// Looks for lost windows a little after something changed (apps open their windows late).
    private func rescueSoon(after delays: [Double]) {
        for delay in delays {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.activated else { return }
                    Task { await self.shelves.rescueStrayWindows() }
                }
            }
        }
    }

    /// Starts watching drags and registers the keys. Requires the Accessibility permission.
    private func activate() {
        activated = true
        // After a restart CenterFrame remembers no shelves (SPEC §9): the record is dropped;
        // windows apps reopened in a hiding spot come back through the stray rescue.
        if BootCheck.isNewBoot(supportDirectory: model.supportDirectory) { shelves.forgetAfterRestart() }
        // Tab groups of this boot (their own file), before the record brings their windows back.
        shelves.loadTabGroups()
        Task { [weak self] in
            guard let self else { return }
            // The last run's shelves come back from the record; Accessibility may not answer for
            // every app right after launch, so keep trying for a minute (fact 13).
            var done = await self.shelves.resumeFromRecord(force: true)
            // Tabs carried from a display that is connected again by now go home.
            self.shelves.carryBack()
            await self.shelves.rescueStrayWindows()
            self.tabs.refresh()
            var attempt = 0
            while !done, attempt < 30 {
                attempt += 1
                try? await Task.sleep(for: .seconds(2))
                done = await self.shelves.resumeFromRecord(force: true)
                self.shelves.carryBack()
            }
        }
        drag.start()
        shelfMouse.start()
        commands.applyBindings()
        // The key tap decided on its own thread; the work runs here, after it returned (fact 38).
        KeyTap.shared.onHotKey = { [weak self] action in self?.commands.run(action) }
        KeyTap.shared.onDragF3 = { [weak self] in
            if self?.drag.f3Pressed() == false { Log.keys.debug("F3 during a drag: the move ended meanwhile") }
        }
        if KeyTap.shared.start() { commands.applyBindings() }
        DetentTap.shared.start()
    }
}
