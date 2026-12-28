import AppKit
import ServiceManagement
import CenterFrameCore

/// What the Settings window (SPEC §1) shows and changes, without any window: General (launch at
/// login, Screen Recording) and Displays (every connected display left to right, its switch, and
/// for a monitor the vertical position and height of its frame, shown live on that monitor). A
/// window (`UI/SettingsWindow`) reads these, calls the setters and listens to `onChange` (which
/// also fires when the config, the displays or the permission change).
@MainActor
final class SettingsController {
    private let model: AppModel
    private let overlay: OverlayController
    /// Something shown changed: redraw.
    var onChange: (() -> Void)?

    /// System Settings › General › Login Items (MACOS.md fact 99).
    private static let loginItemsURL = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension")!

    init(model: AppModel, overlay: OverlayController) {
        self.model = model
        self.overlay = overlay
        // The Settings window redraws on every model change (it is the model's only listener).
        model.onChange = { [weak self] in self?.onChange?() }
    }

    // MARK: General

    enum LoginState: Equatable {
        case off, on
        /// Registered, but macOS needs the user's approval in Login Items first.
        case needsApproval
    }

    /// Read back from macOS every time (approval given in System Settings shows up then).
    var launchAtLogin: LoginState {
        switch SMAppService.mainApp.status {
        case .enabled: return .on
        case .requiresApproval: return .needsApproval
        default: return .off
        }
    }

    /// Switches launch at login; returns an error text for the window when macOS refuses.
    @discardableResult
    func setLaunchAtLogin(_ on: Bool) -> String? {
        defer { onChange?() }
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    func openLoginItemsSettings() { NSWorkspace.shared.open(Self.loginItemsURL) }

    var screenRecordingAllowed: Bool { ScreenRecording.isAllowed }

    func allowScreenRecording() {
        ScreenRecording.allow()
        onChange?()
    }

    /// Set when the settings file can't be read; nothing is saved until it is fixed or reset.
    var configProblem: ConfigProblem? { model.configProblem }

    /// "Reset Settings File…": asks first (the same alert as the menu's).
    func confirmResetBrokenConfig() { SharedUI.confirmReset(model) }

    /// Where the unreadable file is, for people ("~/Library/Application Support/…").
    var configFilePath: String? {
        model.configProblem?.file.map { ($0.path as NSString).abbreviatingWithTildeInPath }
    }

    /// "Show in Finder": selects the file in a Finder window. Opens nothing (DECISIONS D2).
    func showConfigFileInFinder() {
        guard let file = model.configProblem?.file else { return }
        NSWorkspace.shared.activateFileViewerSelecting([file])
    }

    // MARK: Displays

    /// One row of the display list.
    struct DisplayRow: Equatable {
        let display: DisplayInfo
        let name: String
        let size: ScreenSize
        let isBuiltIn: Bool
        let isOn: Bool
    }

    /// Every connected display, left to right.
    var displays: [DisplayRow] {
        SharedUI.leftToRight(model.displays).map { display in
            DisplayRow(display: display, name: SharedUI.name(of: display, in: model),
                       size: display.frame.size, isBuiltIn: display.isBuiltIn, isOn: model.config.isActive(display))
        }
    }

    func setOn(_ on: Bool, for display: DisplayInfo) {
        model.setOn(on, for: display)
        showPreview(for: display)
    }

    /// The monitor's frame position, 0 = top, 0.5 = middle, 1 = bottom.
    func verticalPosition(of display: DisplayInfo) -> Double {
        model.profile(for: display)?.verticalPosition ?? 0.5
    }

    func setVerticalPosition(_ value: Double, for display: DisplayInfo) {
        guard var profile = model.profile(for: display) else { return }
        profile.verticalPosition = value
        model.setProfile(profile, for: display)
        showPreview(for: display)
    }

    /// While the vertical-position slider is dragged: the lines show it, nothing is applied yet.
    func previewVerticalPosition(_ value: Double, for display: DisplayInfo) {
        guard var profile = model.profile(for: display) else { return }
        profile.verticalPosition = value
        showPreview(model.layout(for: display, trying: profile), on: display)
    }

    /// The frame's height override; nil = "use MacBook height".
    func heightOverride(of display: DisplayInfo) -> Double? {
        model.profile(for: display)?.heightOverride
    }

    func setHeightOverride(_ height: Double?, for display: DisplayInfo) {
        guard var profile = model.profile(for: display) else { return }
        profile.heightOverride = height
        model.setProfile(profile, for: display)
        showPreview(for: display)
    }

    /// While the height slider is dragged: the lines show it, nothing is applied yet.
    func previewHeightOverride(_ height: Double, for display: DisplayInfo) {
        guard var profile = model.profile(for: display) else { return }
        profile.heightOverride = height
        showPreview(model.layout(for: display, trying: profile), on: display)
    }

    /// The range for the height slider: from a small frame up to the monitor's usable height.
    func heightRange(of display: DisplayInfo) -> ClosedRange<Double> {
        let usable = max(display.visibleFrame.height - 2 * LayoutEngine.gap, 300)
        return 300...usable
    }

    /// The frame's real height now (after clamping to the monitor), nil without a frame.
    func frameHeight(of display: DisplayInfo) -> Double? {
        guard case let .success(layout)? = model.layout(for: display), layout.frameSize.height > 0 else { return nil }
        return layout.frameSize.height
    }

    /// The MacBook's height on `display` (what "use MacBook height" gives), nil while never measured.
    func macBookFrameHeight(on display: DisplayInfo) -> Double? { model.config.builtInReference?.size(on: display).height }

    /// "Frame on the MacBook" (off: tabs only, left).
    var frameOnMacBook: Bool { model.config.builtInFrame }

    func setFrameOnMacBook(_ on: Bool) { model.setBuiltInFrame(on) }

    /// Clamshell at first launch: the MacBook display was never measured, so the frame size comes
    /// from a model preset until the lid opens once.
    var needsMacBookModel: Bool { model.config.builtInReference == nil }

    func useMacBookModel(_ preset: BuiltInPreset) { model.setBuiltInPreset(preset) }

    /// Why a monitor has no frame right now, as a sentence; nil when it has one.
    func problem(of display: DisplayInfo) -> String? {
        guard case let .failure(problem)? = model.layout(for: display) else { return nil }
        return SharedUI.describe(problem)
    }

    // MARK: Live preview

    /// Shows the frame and side zones of `display` on that display while it is selected (the
    /// same hairlines as during a drag). Nothing for a display without a layout.
    func showPreview(for display: DisplayInfo?) {
        guard let display else {
            overlay.hide()
            return
        }
        showPreview(model.layout(for: display), on: display)
    }

    /// The setup assistant's Displays step: the lines of every display that is on and has a
    /// frame, all at once.
    func showPreviewOfAll() {
        let lines = model.displays.compactMap { display -> OverlayController.Lines? in
            guard model.config.isActive(display), case let .success(layout)? = model.layout(for: display), let frame = layout.frame else { return nil }
            return OverlayController.Lines(display: display, zones: layout.zones, highlighted: frame.id)
        }
        if lines.isEmpty { overlay.hide() } else { overlay.show(lines) }
    }

    private func showPreview(_ layout: Result<LayoutResult, LayoutProblem>?, on display: DisplayInfo) {
        guard case let .success(layout)? = layout else {
            overlay.hide()
            return
        }
        overlay.show(display: display, zones: layout.zones, highlighted: layout.frame?.id)
    }

    func hidePreview() { overlay.hide() }
}
