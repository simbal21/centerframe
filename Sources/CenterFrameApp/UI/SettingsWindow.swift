import AppKit
import CenterFrameCore

/// The Settings window (SPEC §1), built like the Settings of Apple's own apps: a toolbar with one
/// button per pane (General, Displays), the pane's name as the window title, a fixed width, and
/// the height of the pane shown. It opens on the pane used last. Esc does not close it (⌘W does).
/// Every change is applied at once (saved 300 ms later). It shows what `SettingsController` says
/// and redraws on its `onChange` while it is open.
@MainActor
final class SettingsWindow: AppWindow {
    private let settings: SettingsController
    private let tabs = SettingsTabs()
    private let general: GeneralPane
    private let displays: DisplaysPane
    private let panes: [SettingsPane]

    private static let lastPaneKey = "SettingsPane"

    init(settings: SettingsController) {
        self.settings = settings
        general = GeneralPane(settings: settings)
        displays = DisplaysPane(settings: settings)
        panes = [
            SettingsPane(title: "General", symbol: "gearshape", body: general.view, settings: settings),
            SettingsPane(title: "Displays", symbol: "display", body: displays.view, settings: settings),
        ]
        super.init(title: "Settings", size: NSSize(width: SettingsPane.width, height: 400), resizable: false)
        closesOnEscape = false
        toolbarStyle = .preference
        for pane in panes {
            let item = NSTabViewItem(viewController: pane)
            item.label = pane.title ?? ""
            item.image = NSImage(systemSymbolName: pane.symbol, accessibilityDescription: pane.title)
            tabs.addTabViewItem(item)
        }
        tabs.tabStyle = .toolbar
        tabs.onSelect = { [weak self] in self?.paneChanged() }
        contentViewController = tabs
        select(pane: UserDefaults.standard.integer(forKey: Self.lastPaneKey))
        initialFirstResponder = displays.firstResponder
        center()

        settings.onChange = { [weak self] in self?.refresh() }
        // Approval for launch at login and Screen Recording are given in System Settings:
        // read them again when CenterFrame comes back to the front.
        NotificationCenter.default.addObserver(self, selector: #selector(appBecameActive),
                                               name: NSApplication.didBecomeActiveNotification, object: nil)
    }

    @objc private func appBecameActive() { refresh() }

    /// Shows a pane: 0 General, 1 Displays.
    func select(pane index: Int) {
        tabs.selectedTabViewItemIndex = min(max(index, 0), panes.count - 1)
        paneChanged()
    }

    private func paneChanged() {
        UserDefaults.standard.set(tabs.selectedTabViewItemIndex, forKey: Self.lastPaneKey)
        // The pane's name is the window's title, as in Apple's Settings windows.
        title = panes[tabs.selectedTabViewItemIndex].title ?? "Settings"
        refresh()
    }

    private var showsDisplays: Bool { tabs.selectedTabViewItemIndex == 1 }

    /// Redraws everything from the controller and, on the Displays pane, shows the selected
    /// monitor's lines on it. Nothing while the window is closed.
    func refresh() {
        guard isVisible else { return }
        panes.forEach { $0.banner.refresh() }
        general.refresh()
        if showsDisplays {
            displays.refresh()
        } else {
            settings.hidePreview()
        }
        fitToPane()
    }

    /// The window takes the height of the pane shown, its top edge staying where it is.
    private func fitToPane() {
        let pane = panes[tabs.selectedTabViewItemIndex]
        // Measured again once it stands at its new size: text that wraps differently there is
        // then counted too (a second pass changes nothing when the first was right).
        for pass in 0..<2 {
            let size = pane.fittingSize
            pane.preferredContentSize = size
            guard let content = contentView, abs(content.frame.height - size.height) > 0.5 || abs(content.frame.width - size.width) > 0.5 else { return }
            var frame = frameRect(forContentRect: NSRect(origin: .zero, size: size))
            frame.origin = NSPoint(x: self.frame.minX, y: self.frame.maxY - frame.height)
            setFrame(frame, display: true, animate: pass == 0 && isVisible && !Motion.reduceMotion)
            content.layoutSubtreeIfNeeded()
        }
    }
}

/// The toolbar tabs; tells the window when another pane was chosen.
private final class SettingsTabs: NSTabViewController {
    var onSelect: (() -> Void)?

    override func tabView(_ tabView: NSTabView, didSelect tabViewItem: NSTabViewItem?) {
        super.tabView(tabView, didSelect: tabViewItem)
        onSelect?()
    }
}

/// One pane: the warning about an unreadable settings file on top (`ConfigBanner`), then the
/// pane's own content, at the window's fixed width; as tall as its content.
@MainActor
private final class SettingsPane: NSViewController {
    static let width: CGFloat = 580
    private static let margin: CGFloat = 20

    let symbol: String
    let banner: ConfigBanner
    private let column: Column

    init(title: String, symbol: String, body: NSView, settings: SettingsController) {
        self.symbol = symbol
        banner = ConfigBanner(settings: settings)
        column = UI.column([banner, body], spacing: 16)
        body.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        super.init(nibName: nil, bundle: nil)
        self.title = title
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func loadView() {
        let view = NSView()
        UI.pin(column, in: view, insets: UI.insets(Self.margin), bottomFlexible: true)
        column.widthAnchor.constraint(equalToConstant: Self.width - 2 * Self.margin).isActive = true
        self.view = view
    }

    /// The content's height at the fixed width, with the margins.
    var fittingSize: NSSize {
        // Laid out at the real width first (twice: wrapping labels learn their width, then their
        // height), so text that wraps is measured as it will stand.
        if view.frame.width != Self.width { view.setFrameSize(NSSize(width: Self.width, height: max(view.frame.height, 100))) }
        view.layoutSubtreeIfNeeded()
        view.layoutSubtreeIfNeeded()
        return NSSize(width: Self.width, height: ceil(column.fittingSize.height) + 2 * Self.margin)
    }
}

/// General: launch at login, Screen Recording and the privacy note.
@MainActor
private final class GeneralPane {
    let view: NSView
    private let settings: SettingsController
    private let loginBox = NSButton(checkboxWithTitle: "Open at Login", target: nil, action: nil)
    private var approval: NSView!
    private let loginError = UI.label("", font: UI.font(.callout), color: .systemRed)
    private var loginErrorText: String?
    private var recording: InfoRow!
    private var allowButton: NSButton!

    init(settings: SettingsController) {
        self.settings = settings
        approval = UI.column([
            UI.note("macOS needs your approval before CenterFrame can open at login."),
            UI.button("Open Login Items Settings") { settings.openLoginItemsSettings() },
        ], spacing: 6)
        allowButton = UI.button(ScreenRecording.allowTitle) { settings.allowScreenRecording() }
        recording = InfoRow(symbol: "circle.dashed", text: "", accessory: allowButton)
        view = UI.column([
            UI.heading("Startup"),
            loginBox,
            approval,
            loginError,
            UI.separator(),
            UI.heading("Smooth animations"),
            UI.note(ScreenRecording.explanation),
            recording,
            UI.separator(),
            UI.heading("Privacy"),
            UI.note("CenterFrame works only on this Mac. It has no network code, no analytics and no update check."),
        ], spacing: 10)
        loginBox.onAction { [weak self] in
            guard let self else { return }
            self.loginErrorText = self.settings.setLaunchAtLogin(self.loginBox.state == .on)
            self.refresh()
        }
    }

    func refresh() {
        let login = settings.launchAtLogin
        loginBox.state = login == .off ? .off : .on
        approval.isHidden = login != .needsApproval
        loginError.stringValue = loginErrorText ?? ""
        loginError.isHidden = loginErrorText == nil
        let allowed = settings.screenRecordingAllowed
        if allowed {
            recording.set("Screen Recording is allowed.", symbol: "checkmark.circle.fill", tint: .systemGreen)
        } else {
            recording.set("Screen Recording is not allowed.", symbol: "circle.dashed", tint: .secondaryLabelColor)
        }
        allowButton.title = ScreenRecording.allowTitle
        allowButton.isHidden = allowed
    }
}
