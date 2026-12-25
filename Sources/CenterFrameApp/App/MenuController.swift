import AppKit
import CenterFrameCore

/// The menu bar icon (`StatusIcon`) and its menu (SPEC §1). The menu is rebuilt each time it
/// opens, so it always reflects the connected displays (MACOS.md fact 125).
@MainActor
final class MenuController: NSObject, NSMenuDelegate {
    private let model: AppModel
    private let statusItem: NSStatusItem
    var openSettings: (() -> Void)?
    var openSetup: (() -> Void)?
    var toggleFocusMode: (() -> Void)?
    /// Safety net: every hidden window back on screen now.
    var bringAllBack: (() -> Void)?
    /// Window sets (SPEC §12); nil leaves the submenu out.
    var windowSets: WindowSetController?
    /// Shortcuts that can't work right now, as short sentences.
    var hotKeyWarnings: (() -> [String])?
    /// How many windows wait out of sight (hidden, or owed a way back).
    var windowsOutOfSight: (() -> Int)?

    init(model: AppModel) {
        self.model = model
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        super.init()
        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        statusItem.menu = menu
        refreshIcon()
    }

    /// The menu bar icon: a warning whenever Accessibility is missing (nothing works then),
    /// the focus-mode variant while focus mode is on, so both states show without opening the menu.
    func refreshIcon() {
        guard let button = statusItem.button else { return }
        let hidden = windowsOutOfSight?() ?? 0
        let state: StatusIcon.State = !model.isTrusted ? .needsAccess : model.config.focusMode ? .focusMode : .normal
        button.image = StatusIcon.image(state)
        switch state {
        case .needsAccess:
            button.toolTip = hidden > 0
                ? "\(CenterFrameInfo.name): \(hidden) window(s) out of sight; allow Accessibility to bring them back"
                : "\(CenterFrameInfo.name): Accessibility is missing"
        case .focusMode: button.toolTip = "\(CenterFrameInfo.name): focus mode is on"
        case .normal: button.toolTip = CenterFrameInfo.name
        }
        button.title = button.image == nil ? "CF" : ""
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        model.refreshTrust()
        model.refreshDisplays()
        menu.removeAllItems()

        // Warnings first: without Accessibility nothing works; without the key tap F3, ⇧F3 and ⌃⇧F3
        // can't; every other refused shortcut is named.
        refreshIcon()
        let warnings = hotKeyWarnings?() ?? []
        let hidden = windowsOutOfSight?() ?? 0
        if !model.isTrusted {
            menu.addItem(item("Accessibility is missing – Setup Assistant…", #selector(showSetup), symbol: "exclamationmark.lock"))
            if hidden > 0 {
                menu.addItem(warning("\(hidden) window\(hidden == 1 ? " is" : "s are") out of sight – allow Accessibility to bring \(hidden == 1 ? "it" : "them") back"))
            }
            menu.addItem(.separator())
        } else if !KeyTap.shared.isRunning || !warnings.isEmpty {
            if !KeyTap.shared.isRunning {
                menu.addItem(warning("Key tap not running – F3, ⇧F3 and ⌃⇧F3 can't work"))
            }
            for text in warnings { menu.addItem(warning(text)) }
            menu.addItem(.separator())
        }
        if let problem = model.configProblem {
            let title = problem.isNewer ? "Settings file is from a newer CenterFrame – Reset…" : "Settings file can't be read – Reset…"
            menu.addItem(item(title, #selector(resetConfig), symbol: "exclamationmark.triangle"))
            menu.addItem(.separator())
        }

        // One switch per connected display, left to right, then what CenterFrame does with the windows.
        menu.addItem(NSMenuItem.sectionHeader(title: model.displays.count > 1 ? "Displays" : "Display"))
        for display in SharedUI.leftToRight(model.displays) { addSwitches(for: display, to: menu) }

        menu.addItem(.separator())
        menu.addItem(NSMenuItem.sectionHeader(title: "Windows"))
        let focus = item("Focus Mode", #selector(focusModeClicked))
        // Without a shelf anywhere there is nothing to tuck away (and ⌃⇧F3 stays macOS').
        focus.isEnabled = model.canToggleFocusMode
        Self.setShortcut(focus, HotKeyAction.focusMode.shortcut)
        focus.showSwitch("viewfinder", on: model.config.focusMode)
        menu.addItem(focus)
        if let windowSets { menu.addItem(windowSets.menuItem()) }
        let back = item("Bring All Windows Back", #selector(bringAllWindowsBack))
        Self.setShortcut(back, HotKeyAction.bringAllBack.shortcut)
        // Nothing out of sight: nothing to bring back (the shortcut works all the same).
        back.isEnabled = hidden > 0
        menu.addItem(back)

        menu.addItem(.separator())
        let settings = item("Settings…", #selector(showSettings))
        settings.keyEquivalent = ","
        menu.addItem(settings)
        menu.addItem(item("Setup Assistant…", #selector(showSetup)))
        menu.addItem(item("About \(CenterFrameInfo.name)", #selector(showAbout)))
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Quit CenterFrame", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quit)
    }

    /// A display's switch: its name, and under it what CenterFrame does there and where it stands
    /// when there are several; the MacBook's "Frame on the MacBook"; and why a display that is on
    /// has no frame.
    private func addSwitches(for display: DisplayInfo, to menu: NSMenu) {
        let isOn = model.config.isActive(display)
        var details = [!isOn ? "Off" : !display.isBuiltIn ? "Frame, shelves and tabs" : model.config.builtInFrame ? "Frame and tabs" : "Tabs on the left"]
        if model.displays.count > 1, let position = Displays.position(of: display, among: model.displays) {
            switch position {
            case .left: details.append("left")
            case .right: details.append("right")
            case .above: details.append("above")
            case .below: details.append("below")
            case .middle: details.append("in the middle")
            }
        }
        if model.displays.count > 1, Displays.isMain(display) { details.append("main display") }

        let use = item(SharedUI.name(of: display, in: model), #selector(toggleDisplay(_:)))
        use.representedObject = display.identity.key
        // While the settings file can't be read nothing could be saved: as in Settings, no switching.
        use.isEnabled = model.configProblem == nil
        use.toolTip = isOn ? "Click to stop using CenterFrame on this display" : "Click to use CenterFrame on this display"
        use.showSubtitle(details.joined(separator: " · "))
        use.showSwitch(display.isBuiltIn ? "laptopcomputer" : "display", on: isOn)
        menu.addItem(use)
        if display.isBuiltIn {
            let frame = item("Frame on the MacBook", #selector(toggleBuiltInFrame))
            frame.isEnabled = isOn && model.configProblem == nil
            frame.showSwitch("inset.filled.center.rectangle", on: model.config.builtInFrame)
            menu.addItem(frame)
        }
        if isOn, let problem = layoutProblem(of: display) { menu.addItem(warning(problem)) }
    }

    private func layoutProblem(of display: DisplayInfo) -> String? {
        guard case let .failure(problem)? = model.layout(for: display) else { return nil }
        return SharedUI.describe(problem)
    }

    /// Shows a fixed shortcut beside a menu item (the shortcut itself is handled elsewhere).
    private static func setShortcut(_ item: NSMenuItem, _ shortcut: Shortcut) {
        switch shortcut.keyCode {
        case Shortcut.f3KeyCode: item.keyEquivalent = String(Character(UnicodeScalar(NSF3FunctionKey)!))
        case Shortcut.zeroKeyCode: item.keyEquivalent = Shortcut.keyName(Shortcut.zeroKeyCode)
        default: return
        }
        var mask: NSEvent.ModifierFlags = []
        if shortcut.modifiers.contains(.control) { mask.insert(.control) }
        if shortcut.modifiers.contains(.option) { mask.insert(.option) }
        if shortcut.modifiers.contains(.shift) { mask.insert(.shift) }
        if shortcut.modifiers.contains(.command) { mask.insert(.command) }
        item.keyEquivalentModifierMask = mask
    }

    /// `symbol` only where the picture carries meaning: something is wrong (fact 163).
    private func item(_ title: String, _ action: Selector, symbol: String? = nil) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        if let symbol { item.showSymbol(symbol) }
        return item
    }

    private func warning(_ text: String) -> NSMenuItem {
        let line = NSMenuItem(title: text, action: nil, keyEquivalent: "")
        line.showSymbol("exclamationmark.triangle")
        line.isEnabled = false
        return line
    }

    private func display(for sender: NSMenuItem) -> DisplayInfo? {
        guard let key = sender.representedObject as? String else { return nil }
        return model.displays.first { $0.identity.key == key }
    }

    @objc private func focusModeClicked() { toggleFocusMode?() }
    @objc private func toggleBuiltInFrame() { model.setBuiltInFrame(!model.config.builtInFrame) }

    /// "Use CenterFrame on …": a monitor never set up gets its defaults (SPEC §3); its lines show
    /// on it whenever a window is dragged there, and Settings › Displays adjusts the frame.
    @objc private func toggleDisplay(_ sender: NSMenuItem) {
        guard let display = display(for: sender) else { return }
        model.setOn(!model.config.isActive(display), for: display)
    }

    /// The standard About panel: icon, name, version and build (from Info.plist), and the privacy line.
    @objc private func showAbout() {
        let credits = NSAttributedString(string: "Works only on this Mac: no network code, no analytics, no update check.",
                                         attributes: [.font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
                                                      .foregroundColor: NSColor.secondaryLabelColor])
        NSApp.activate()
        NSApp.orderFrontStandardAboutPanel(options: [.credits: credits])
    }

    @objc private func showSettings() { openSettings?() }
    @objc private func showSetup() { openSetup?() }
    @objc private func bringAllWindowsBack() { bringAllBack?() }
    @objc private func resetConfig() { SharedUI.confirmReset(model) }
}

extension NSMenuItem {
    /// Menu item pictures (MACOS.md fact 163): from the macOS 27 SDK on, AppKit decides whether an
    /// item's image shows and typically hides it. Like Apple's own menu-bar menus, CenterFrame's
    /// menus have a picture only where it carries meaning (a switch and its state, `MenuBadge`; a
    /// warning), and those ask to be shown; every other item has none, on every macOS version.
    func showSymbol(_ name: String) {
        image = NSImage(systemSymbolName: name, accessibilityDescription: nil)
        keepImageVisible()
    }

    /// macOS 27 hides menu images unless asked. The property is new in its SDK (Swift 6.4), so older
    /// Command Line Tools build without this line.
    func keepImageVisible() {
        #if compiler(>=6.4)
        if #available(macOS 27.0, *) { preferredImageVisibility = .visible }
        #endif
    }
}
