import AppKit
import CenterFrameCore

/// App-wide state: configuration, connected displays and permission status. Everything that
/// changes the configuration goes through here, so it is saved in one place.
///
/// A plain class (no Observation macro: it needs Xcode's macro plug-in, DECISIONS D1). Whoever
/// shows this state listens through the callbacks below; `onChange` fires after every change of
/// config, displays, trust or config error, for windows that just redraw.
@MainActor
final class AppModel {
    private(set) var config: Config { didSet { keyTapContextMayHaveChanged() } }
    /// Keys of built-in displays seen so far (a gone display is no longer listed).
    private(set) var builtInKeys: Set<String> = []
    private(set) var displays: [DisplayInfo] = [] { didSet { keyTapContextMayHaveChanged() } }
    private(set) var displayNames: [String: String] = [:]
    private(set) var primaryHeight: Double = 0
    private(set) var isTrusted: Bool = AX.isTrusted { didSet { keyTapContextMayHaveChanged() } }
    /// Whether macOS' own edge tiling is on (CenterFrame steps aside at the screen edge, SPEC §4).
    private(set) var edgeTilingIsOn = false
    /// Set when the settings file could not be read. Saving is blocked until the user resets it,
    /// so a typo in a hand-edited file never gets overwritten silently (SPEC §1).
    private(set) var configProblem: ConfigProblem?

    private let store: ConfigStore
    /// The managed monitor a window was last placed on (F3 from another display goes there).
    var lastManagedDisplayKey: String?

    /// Called once when the Accessibility permission flips from missing to granted, or back.
    var onTrustGained: (() -> Void)?
    var onTrustLost: (() -> Void)?
    /// Called when a monitor profile or the MacBook switches change (zones may have moved).
    var onProfilesChanged: (() -> Void)?
    /// Called after any change a window may want to show (config, displays, trust, config error).
    var onChange: (() -> Void)?
    /// Called whenever what the key tap decides from changed (`keyTapContext`); the key tap runs on
    /// its own thread and reads only what it is given (MACOS.md fact 161).
    var onKeyTapContextChanged: ((KeyTapContext) -> Void)?
    private var lastKeyTapContext: KeyTapContext?

    private var saveTask: Task<Void, Never>?
    private var watcher: ConfigWatcher?
    /// Config edits are written this long after the last change, so sliders don't write on every tick.
    private static let saveDelay: Duration = .milliseconds(300)

    init(store: ConfigStore = .standard()) {
        self.store = store
        switch store.load() {
        case let .success(reading):
            self.config = reading.config
            // A newer version's file: its settings are used, and saving stays blocked (SPEC §1).
            self.configProblem = reading.newerSchema.map { ConfigProblem($0, file: store.fileURL) }
        case let .failure(error):
            self.config = Config.standInForUnreadableFile()
            self.configProblem = ConfigProblem(error, file: store.fileURL)
        }
        refreshDisplays()
        refreshEdgeTiling()
        watcher = ConfigWatcher(directory: store.directory, file: store.fileURL) { [weak self] in
            self?.reloadIfEditedOnDisk()
        }
    }

    /// Remembers `display` as the last-used managed monitor, if it is one.
    func noteUsed(_ display: DisplayInfo) {
        if isManaged(display) { lastManagedDisplayKey = display.identity.key }
    }

    // MARK: Displays

    /// Cheap enough to call before every drag or hotkey. Only changes (and saves) what differs.
    func refreshDisplays() {
        let snapshot = DisplayService.snapshot()
        var changed = false
        if snapshot.displays != displays {
            displays = snapshot.displays
            for d in displays where d.isBuiltIn { builtInKeys.insert(d.identity.key) }
            changed = true
            for d in displays {
                Log.displays.debug("display \(d.identity.key, privacy: .public) builtIn \(d.isBuiltIn, privacy: .public) frame \(String(describing: d.frame), privacy: .public) visible \(String(describing: d.visibleFrame), privacy: .public)")
            }
        }
        if snapshot.names != displayNames {
            displayNames = snapshot.names
            changed = true
        }
        // Each set-up monitor keeps the name macOS last reported (shown in Settings).
        var named = false
        for d in displays {
            let key = d.identity.key
            if let name = displayNames[key], config.profiles[key] != nil, config.profiles[key]?.name != name {
                config.profiles[key]?.name = name
                named = true
            }
        }
        // A MacBook that is switched on (a fresh configuration) but has no profile yet gets the
        // default one: `Config.isActive` counts a display as on only with a profile, and a fresh
        // configuration has none yet.
        if config.builtInEnabled, let builtIn = displays.first(where: \.isBuiltIn), config.profile(for: builtIn) == nil {
            var profile = MonitorProfile()
            profile.name = displayNames[builtIn.identity.key]
            config.setProfile(profile, for: builtIn)
            named = true
        }
        if snapshot.primaryHeight != primaryHeight { primaryHeight = snapshot.primaryHeight }
        // Keep the built-in measurement current, so it is still known in clamshell mode (SPEC §3).
        if let builtIn = displays.first(where: \.isBuiltIn) {
            let needsCapture = config.builtInReference.map { $0.needsUpdate(from: builtIn) } ?? true
            if needsCapture, let reference = BuiltInReference(builtIn: builtIn) {
                config.builtInReference = reference
                named = true
            }
        }
        if named { save() }
        if changed || named { onChange?() }
    }

    func name(of display: DisplayInfo) -> String {
        displayNames[display.identity.key] ?? (display.isBuiltIn ? "Built-in Display" : "Display")
    }

    /// The zones of a managed display; nil for one CenterFrame leaves alone.
    func layout(for display: DisplayInfo) -> Result<LayoutResult, LayoutProblem>? {
        // A built-in display taken in by the drop box without being switched on (SPEC §11).
        if isTabsAdopted(display) { return .success(TabsOnly.layout(display: display)) }
        guard config.isActive(display), let profile = config.profile(for: display) else { return nil }
        // The MacBook without a frame: tabs only, at the left edge (SPEC §3).
        if !config.hasFrame(display) { return .success(TabsOnly.layout(display: display)) }
        return LayoutEngine.layout(profile: profile, display: display, builtIn: config.builtInReference)
    }

    /// The zones a monitor would have with `profile` (Settings shows a slider's value before it
    /// applies it).
    func layout(for display: DisplayInfo, trying profile: MonitorProfile) -> Result<LayoutResult, LayoutProblem> {
        LayoutEngine.layout(profile: profile, display: display, builtIn: config.builtInReference)
    }

    /// True if CenterFrame manages this display (switched on, or a MacBook holding a drop-box tab).
    func isManaged(_ display: DisplayInfo) -> Bool {
        config.isActive(display) || isTabsAdopted(display)
    }

    var hasActiveDisplay: Bool {
        displays.contains { isManaged($0) }
    }

    /// Managed, but only with tabs at the left edge and no frame: the MacBook's default.
    func isTabsOnly(_ display: DisplayInfo) -> Bool {
        (config.isActive(display) && !config.hasFrame(display)) || isTabsAdopted(display)
    }

    /// Managed with a frame: where F3 and the halves have something to do.
    func hasFrame(_ display: DisplayInfo) -> Bool {
        config.isActive(display) && config.hasFrame(display)
    }

    var hasFrameDisplay: Bool {
        displays.contains { hasFrame($0) }
    }

    /// A managed display with at least one shelf beside its frame: where focus mode has
    /// something to do (SPEC §8).
    var hasShelfDisplay: Bool {
        displays.contains { display in
            guard hasFrame(display), case let .success(layout)? = self.layout(for: display) else { return false }
            return layout.zones.contains { !$0.id.isFrame }
        }
    }

    /// Whether ⌃⇧F3 and the menu item act: with a shelf somewhere, or to switch focus mode off
    /// (it stays on across relaunches, also after the monitor is gone).
    var canToggleFocusMode: Bool {
        isTrusted && (hasShelfDisplay || config.focusMode)
    }

    // MARK: Drop box on a display that is not switched on (SPEC §11)

    /// Built-in displays that took a window into a tab through the drop box although the MacBook
    /// is not switched on: for as long as they hold a tab they behave like "tabs only, left".
    /// In memory only, never saved, and released again once the last tab is gone.
    private var adoptedTabDisplays: [String: Date] = [:] { didSet { keyTapContextMayHaveChanged() } }

    func isTabsAdopted(_ display: DisplayInfo) -> Bool {
        display.isBuiltIn && !config.isActive(display) && adoptedTabDisplays[display.identity.key] != nil
    }

    func adoptForTabs(_ display: DisplayInfo) {
        guard display.isBuiltIn, !config.isActive(display) else { return }
        adoptedTabDisplays[display.identity.key] = Date()
    }

    /// Releases adopted displays that hold no tab (adopted more than a few seconds ago, so a tab
    /// that is still being made is not mistaken for none).
    func releaseIdleAdoptedDisplays(keys withTabs: Set<String>) {
        for (key, since) in adoptedTabDisplays where !withTabs.contains(key) && Date().timeIntervalSince(since) > 5 {
            adoptedTabDisplays[key] = nil
        }
    }

    // MARK: What the key tap decides from

    /// The model's answers the key tap needs for F3, ⇧F3 and ⌃⇧F3 (SPEC §5), as plain values.
    var keyTapContext: KeyTapContext {
        KeyTapContext(trusted: isTrusted, pausedForSetup: isPausedForSetup, hasFrameDisplay: hasFrameDisplay,
                      hasActiveDisplay: hasActiveDisplay, canToggleFocusMode: canToggleFocusMode, screens: Screens.frames,
                      frontPID: frontPID)
    }

    /// The frontmost app, set by the app delegate on every app activation (the key tap must not
    /// ask AppKit off the main thread).
    var frontPID: Int32? { didSet { keyTapContextMayHaveChanged() } }

    /// Hands the key tap the current answers when they changed. Runs after every change of the
    /// state they come from (config, displays, trust, setup pause, adopted displays) and when the
    /// screens changed (`AppDelegate.screensChanged`).
    func keyTapContextMayHaveChanged() {
        guard let onKeyTapContextChanged else { return }
        let context = keyTapContext
        guard context != lastKeyTapContext else { return }
        lastKeyTapContext = context
        onKeyTapContextChanged(context)
    }

    // MARK: Permission and macOS settings

    /// When Accessibility first answered no while it counted as granted.
    private var firstNoAt: Double?

    /// Reads the permission. A loss counts only after two "no" answers at least 0.9 s apart:
    /// Accessibility can answer badly for a moment (after login or wake, fact 13), and the tap
    /// thread now asks every second (fact 160), so one bad answer must not stop the tabs and run
    /// everything again when it comes back. The taps themselves stop on the first "no" (on the tap
    /// thread), and nothing is started meanwhile (`EventTap.start` asks Accessibility itself).
    func refreshTrust() {
        let trusted = AX.isTrusted
        if trusted { firstNoAt = nil }
        guard trusted != isTrusted else { return }
        if !trusted {
            let now = ProcessInfo.processInfo.systemUptime
            guard let first = firstNoAt else {
                firstNoAt = now
                Log.app.notice("accessibility answered no; asking again in 1 s before calling it gone")
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                    MainActor.assumeIsolated { self?.refreshTrust() }
                }
                return
            }
            guard now - first >= 0.9 else { return }
            firstNoAt = nil
        }
        isTrusted = trusted
        if trusted { onTrustGained?() } else { onTrustLost?() }
        onChange?()
    }

    /// Reads macOS' edge-tiling switch (read only, never written; MACOS.md fact 49).
    func refreshEdgeTiling() {
        edgeTilingIsOn = NativeTiling.edgeTilingIsOn()
    }

    // MARK: Editing

    func profile(for display: DisplayInfo) -> MonitorProfile? {
        config.profile(for: display)
    }

    func setProfile(_ profile: MonitorProfile, for display: DisplayInfo) {
        guard config.profile(for: display) != profile else { return }
        config.setProfile(profile, for: display)
        profilesChanged()
    }

    /// "Set Up This Monitor": a profile with the defaults, switched on.
    func setUp(_ display: DisplayInfo) {
        var profile = config.profile(for: display) ?? MonitorProfile()
        profile.enabled = true
        profile.name = profile.name ?? displayNames[display.identity.key]
        setProfile(profile, for: display)
    }

    /// A display's "CenterFrame on" switch. The MacBook also needs `builtInEnabled`.
    func setOn(_ on: Bool, for display: DisplayInfo) {
        if display.isBuiltIn, config.builtInEnabled != on {
            config.builtInEnabled = on
            profilesChanged()
        }
        if on, config.profile(for: display) == nil {
            setUp(display)
            return
        }
        guard var profile = config.profile(for: display) else { return }
        profile.enabled = on
        setProfile(profile, for: display)
    }

    /// "Frame on the MacBook" (off: tabs only, left; SPEC §3).
    func setBuiltInFrame(_ on: Bool) {
        guard config.builtInFrame != on else { return }
        config.builtInFrame = on
        profilesChanged()
    }

    /// The MacBook model while its display was never measured (clamshell at first launch).
    func setBuiltInPreset(_ preset: BuiltInPreset) {
        config.builtInReference = preset.reference
        profilesChanged()
    }

    func setFocusMode(_ on: Bool) {
        guard config.focusMode != on else { return }
        config.focusMode = on
        save()
        onChange?()
    }

    /// The setup assistant is open (SPEC §2): CenterFrame moves no windows meanwhile (bringing
    /// hidden windows back still works).
    var isPausedForSetup = false { didSet { keyTapContextMayHaveChanged() } }

    func setSetupCompleted(_ done: Bool) {
        guard config.setupCompleted != done else { return }
        config.setupCompleted = done
        save()
        onChange?()
    }

    /// Where CenterFrame keeps its files (`config.json`, the shelf record, window sets).
    var supportDirectory: URL { store.directory }

    private func profilesChanged() {
        save()
        onProfilesChanged?()
        onChange?()
    }

    // MARK: Saving

    /// Moves the unreadable file aside and starts over with defaults.
    func resetBrokenConfig() {
        do {
            try store.moveBrokenFileAside()
            configProblem = nil
            config = Config.fresh()
            refreshDisplays()
            writeNow()
            onProfilesChanged?()
        } catch {
            configProblem = ConfigProblem(reason: "it could not be moved aside to start over", detail: error.localizedDescription)
        }
        onChange?()
    }

    /// The config file changed on disk while CenterFrame runs (`ConfigWatcher`). A hand edit wins:
    /// it is taken over and a change still waiting to be saved is dropped, never written over it.
    /// An unreadable file is reported and blocks saving; fixing it by hand clears that (SPEC §1).
    private func reloadIfEditedOnDisk() {
        guard let result = store.reloadIfChanged() else { return }
        saveTask?.cancel()
        saveTask = nil
        switch result {
        case let .success(external):
            Log.config.notice("config file changed on disk: reloaded")
            config = external.config
            configProblem = external.newerSchema.map { ConfigProblem($0, file: store.fileURL) }
            onProfilesChanged?()
        case let .failure(error):
            Log.config.notice("config file changed on disk and can't be read")
            configProblem = ConfigProblem(error, file: store.fileURL)
        }
        onChange?()
    }

    /// Writes any pending change right away (used when the app quits).
    func flushPendingSave() {
        guard saveTask != nil else { return }
        writeNow()
    }

    private func save() {
        guard configProblem == nil else { return }
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: Self.saveDelay)
            guard !Task.isCancelled else { return }
            self?.writeNow()
        }
    }

    private func writeNow() {
        saveTask?.cancel()
        saveTask = nil
        guard configProblem == nil else { return }
        do {
            switch try store.save(config) {
            case .saved:
                break
            case let .reloaded(external):
                // The file was edited while the app ran: take that version, don't overwrite it.
                config = external.config
                configProblem = external.newerSchema.map { ConfigProblem($0, file: store.fileURL) }
                onProfilesChanged?()
                onChange?()
            case let .unreadable(error):
                configProblem = ConfigProblem(error, file: store.fileURL)
                onChange?()
            }
        } catch {
            Log.config.error("could not save the configuration: \(error.localizedDescription, privacy: .public)")
        }
    }
}
