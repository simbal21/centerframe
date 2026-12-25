import AppKit
import CenterFrameCore

/// The setup assistant's logic (SPEC §2), without any window: the steps (the Core's `SetupFlow`),
/// the Accessibility check (the grant AND a live probe that really reads windows, MACOS.md facts
/// 19, 92), which displays CenterFrame works on (switches and their lines, through the Settings
/// logic), the optional Screen Recording step, and pausing CenterFrame while the assistant is
/// open. The window (`UI/SetupWindow`) shows `flow.step` and `access`, calls `next()`,
/// `back()`, `finish()` and the "open System Settings" actions, and listens to `onChange`.
@MainActor
final class SetupController {
    private(set) var flow: SetupFlow
    private(set) var access: AccessState
    /// Screen Recording (Genie funnel and corner cover), polled only while that step shows.
    private(set) var screenCaptureAllowed = ScreenRecording.isAllowed
    let model: AppModel
    /// The Displays step uses the same rows, switches and preview lines as Settings › Displays.
    let settings: SettingsController
    /// External monitors switched on by the Displays step's default this session (each only once,
    /// so one switched off again stays off when the step shows again).
    private var switchedOnByDefault: Set<String> = []
    private var showsPreview = false
    /// The displays as the Displays step last showed them.
    private(set) var displayRows: [SettingsController.DisplayRow] = []

    /// Something the window shows changed (step, access, Screen Recording).
    var onChange: (() -> Void)?
    /// "Done" was pressed: the window closes itself (and then calls `end()`).
    var onFinish: (() -> Void)?
    /// The assistant is over (closed, finished or not): CenterFrame moves windows again.
    var onEnded: (() -> Void)?

    private var timer: Timer?
    private var probing = false
    private var lastProbe: AccessProbe = .nothingToRead
    private(set) var isOpen = false

    /// Privacy & Security › Accessibility. macOS 27 renamed the list; both URL
    /// forms are tried in order (fact 94).
    private static let accessibilityURLs = [
        "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility",
        "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Accessibility",
    ].compactMap(URL.init(string:))

    init(model: AppModel, settings: SettingsController, startAt step: SetupStep) {
        self.model = model
        self.settings = settings
        self.flow = SetupFlow(step: step)
        self.access = SetupController.currentAccess(model: model)
    }

    /// The permission alone, without the live probe (that runs off the main thread).
    static func currentAccess(model: AppModel) -> AccessState {
        model.refreshTrust()
        return AccessState.from(trusted: model.isTrusted, probe: .nothingToRead)
    }

    /// The probe off the main thread (it asks other apps, up to 0.2 s each).
    nonisolated static func probeInBackground() async -> AccessProbe {
        await Task.detached(priority: .utility) { AX.probe() }.value
    }

    // MARK: Session

    /// The assistant opens: CenterFrame leaves windows alone (no drag handling, no hotkeys, no
    /// shelf layouts; queued layouts run when it closes). The permission is checked every second.
    func begin() {
        guard !isOpen else { return }
        isOpen = true
        model.isPausedForSetup = true
        Log.app.notice("setup assistant open: windows are left alone")
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        poll()
    }

    /// The window closed (finished or with the red button). Closing counts as done when access
    /// works or the basics were reached, so the assistant doesn't come back at every launch.
    func end() {
        guard isOpen else { return }
        isOpen = false
        timer?.invalidate()
        timer = nil
        hidePreview()
        if flow.closingCompletes(access: access) { model.setSetupCompleted(true) }
        model.isPausedForSetup = false
        Log.app.notice("setup assistant closed")
        onEnded?()
    }

    // MARK: Steps

    var canContinue: Bool { flow.canContinue(access: access) }

    func next() {
        if flow.next(access: access) { stepChanged() }
    }

    func back() {
        flow.back()
        stepChanged()
    }

    func finish() {
        model.setSetupCompleted(true)
        onFinish?()
    }

    private func stepChanged() {
        if flow.step == .animations { screenCaptureAllowed = ScreenRecording.isAllowed }
        if flow.step == .displays {
            switchOnNewMonitors()
            displayRows = settings.displays
            showsPreview = true
            settings.showPreviewOfAll()
        } else {
            hidePreview()
        }
        onChange?()
        poll()
    }

    private func hidePreview() {
        guard showsPreview else { return }
        showsPreview = false
        settings.hidePreview()
    }

    // MARK: Displays step

    /// On by default for external monitors: one that was never set up is switched on when the
    /// step shows (SPEC §2). One the user switched off before (it has a profile) stays off.
    private func switchOnNewMonitors() {
        guard model.configProblem == nil else { return }
        for display in model.displays where !display.isBuiltIn && model.profile(for: display) == nil {
            let key = display.identity.key
            guard !switchedOnByDefault.contains(key) else { continue }
            switchedOnByDefault.insert(key)
            settings.setOn(true, for: display)
        }
    }

    /// A switch in the Displays step; the lines on the monitors follow.
    func setOn(_ on: Bool, for display: DisplayInfo) {
        settings.setOn(on, for: display)
        settings.showPreviewOfAll()
    }

    /// Whether anything can be switched (not while the settings file can't be read).
    var canSwitchDisplays: Bool { model.configProblem == nil }

    // MARK: Checking

    /// Every second: the permission itself (cheap, also notices it being switched off). The live
    /// probe only on the Accessibility step, off the main thread, one at a time.
    private func poll() {
        // A monitor plugged in or out while the Displays step shows: the list follows.
        if flow.step == .displays {
            let keys = settings.displays.map(\.display.identity.key)
            if keys != displayRows.map(\.display.identity.key) {
                switchOnNewMonitors()
                displayRows = settings.displays
                settings.showPreviewOfAll()
                onChange?()
            }
        }
        if flow.step == .animations {
            let allowed = ScreenRecording.isAllowed
            if allowed != screenCaptureAllowed {
                screenCaptureAllowed = allowed
                onChange?()
            }
        }
        model.refreshTrust()
        guard model.isTrusted else {
            apply(.notTrusted)
            return
        }
        if flow.step == .access, access != .working, !probing {
            probing = true
            Task { [weak self] in
                let probe = await SetupController.probeInBackground()
                guard let self else { return }
                self.probing = false
                self.lastProbe = probe
                self.apply(AccessState.from(trusted: self.model.isTrusted, probe: probe))
            }
        } else if access == .notTrusted {
            // Just switched on: untested until the next probe on the access step.
            apply(AccessState.from(trusted: true, probe: lastProbe == .unreadable ? .nothingToRead : lastProbe))
        }
    }

    private func apply(_ now: AccessState) {
        if now != access {
            Log.app.notice("setup: accessibility \(String(describing: now), privacy: .public)")
            access = now
            onChange?()
        }
        switch flow.react(to: access) {
        case .advanceAfterPause:
            // A short pause on the green check first, so it is seen.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                guard let self, self.flow.update(access: self.access) else { return }
                self.stepChanged()
            }
        case .changed:
            stepChanged()
        case .none:
            break
        }
    }

    // MARK: Actions

    func openAccessibilitySettings() {
        for url in Self.accessibilityURLs where NSWorkspace.shared.open(url) { return }
        NSSound.beep()
    }

    func requestScreenCapture() {
        ScreenRecording.allow()
        screenCaptureAllowed = ScreenRecording.isAllowed
        onChange?()
    }

    func openScreenCaptureSettings() { ScreenRecording.openSettings() }

    /// "Show in Finder" for the app itself, so it can be dragged into the Accessibility list.
    func showAppInFinder() { NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL]) }

    /// "Granted but broken": CenterFrame never relaunches itself (D2, fact 101); the user quits
    /// and opens it again.
    func quit() { NSApp.terminate(nil) }
}
