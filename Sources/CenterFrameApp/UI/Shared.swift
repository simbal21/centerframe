import AppKit
import CenterFrameCore

/// What the menu, Settings and Setup show and do alike, in one place so they never drift apart.
@MainActor
enum SharedUI {
    /// A display's name for people: "MacBook Display" for the built-in one.
    static func name(of display: DisplayInfo, in model: AppModel) -> String {
        display.isBuiltIn ? "MacBook Display" : model.name(of: display)
    }

    /// A display's size for people: "2560 × 1440" (points, without the jargon).
    static func size(_ size: ScreenSize) -> String {
        "\(Int(size.width)) × \(Int(size.height))"
    }

    /// Displays as they stand, left to right (top to bottom where they share a left edge).
    static func leftToRight(_ displays: [DisplayInfo]) -> [DisplayInfo] {
        displays.sorted { ($0.frame.minX, $0.frame.minY) < ($1.frame.minX, $1.frame.minY) }
    }

    /// Why a display has no frame layout, in a few words.
    static func describe(_ problem: LayoutProblem) -> String {
        switch problem {
        case .noBuiltInReference: return "Open the MacBook's lid once, or pick your MacBook model"
        case .displayTooSmall: return "This display is too small for a frame"
        }
    }

    /// "Reset Settings File…" (menu and Settings): asks first, then starts over with the defaults;
    /// the unreadable file is kept beside the new one.
    static func confirmReset(_ model: AppModel) {
        let alert = NSAlert()
        alert.messageText = "Reset the settings file?"
        alert.informativeText = (model.configProblem.map { $0.message + "\n\n" } ?? "")
            + "CenterFrame starts over with its defaults. The unreadable file is kept as \(ConfigCodec.brokenFileName) next to the new one."
        alert.addButton(withTitle: "Reset")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate()
        if alert.runModal() == .alertFirstButtonReturn {
            model.resetBrokenConfig()
        }
    }
}

/// Screen Recording, optional, for the Genie funnel and the corner cover only (D3). Checking it
/// never prompts (MACOS.md fact 97).
@MainActor
enum ScreenRecording {
    static var isAllowed: Bool { CGPreflightScreenCaptureAccess() }

    static let explanation = "With Screen Recording, windows glide into their tabs and out again. CenterFrame takes a still picture of one window, and of the desktop picture in one corner, only for the moment it is needed. It stays in memory and is never saved or sent. Without it, windows simply jump."

    /// Both URL forms, tried in order (fact 94).
    private static let settingsURLs = [
        "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture",
        "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_ScreenCapture",
    ].compactMap(URL.init(string:))

    /// macOS shows its request only once ever, so whether CenterFrame asked is kept across
    /// launches (UserDefaults; SPEC §1: after that the button opens the settings pane).
    private static let askedKey = "CFScreenRecordingAsked"
    private static var asked: Bool {
        get { UserDefaults.standard.bool(forKey: askedKey) }
        set { UserDefaults.standard.set(newValue, forKey: askedKey) }
    }

    /// The button's title: macOS asks only once ever, after that the button opens its pane.
    static var allowTitle: String { asked ? "Open System Settings…" : "Allow…" }

    /// "Allow…": macOS' own request the first time (it shows its dialog only once ever); after
    /// that, its settings pane.
    static func allow() {
        guard !asked else {
            openSettings()
            return
        }
        asked = true
        _ = CGRequestScreenCaptureAccess()
    }

    static func openSettings() {
        for url in settingsURLs where NSWorkspace.shared.open(url) { return }
        NSSound.beep()
    }
}
