/// The fixed keyboard shortcuts (SPEC §5). Not rebindable. F3 combinations go through the app's
/// keyboard event tap (on Apple keyboards F3 is the Mission Control key, and only a tap gets it
/// before Mission Control, MACOS.md fact 34); the ⌃⌥ and ⌃⌥⌘ combinations (⌃⌥←/→/↑/↓, ⌃⌥⌫, ⌃⌥⌘0) are
/// Carbon hotkeys.

/// The modifier keys of a shortcut. The Core's own type, so it builds without AppKit and
/// CoreGraphics; the app converts to and from Carbon and CGEventFlags at its boundary.
public struct ShortcutModifiers: OptionSet, Hashable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let control = ShortcutModifiers(rawValue: 1 << 0)
    public static let option = ShortcutModifiers(rawValue: 1 << 1)
    public static let shift = ShortcutModifiers(rawValue: 1 << 2)
    public static let command = ShortcutModifiers(rawValue: 1 << 3)

    /// "⌃⌥⇧⌘" order, as in macOS menus. Empty for no modifiers.
    public var symbols: String {
        [(ShortcutModifiers.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
            .filter { contains($0.0) }.map(\.1).joined()
    }
}

/// A key plus modifiers. The key is a macOS hardware key code (the same on every keyboard layout).
public struct Shortcut: Hashable, Sendable {
    /// F3 with "Use F1, F2 … as standard function keys" on.
    public static let f3KeyCode = 99
    /// Apple keyboards send this code for the F3 key (Mission Control) otherwise. It is the same
    /// key, so it reads as F3.
    static let missionControlKeyCode = 160

    public let keyCode: Int
    public let modifiers: ShortcutModifiers

    public init(keyCode: Int, modifiers: ShortcutModifiers = []) {
        self.keyCode = keyCode == Self.missionControlKeyCode ? Self.f3KeyCode : keyCode
        self.modifiers = modifiers
    }

    var isF3Key: Bool { keyCode == Self.f3KeyCode }

    /// "⌃⌥←", "F3", "⇧F3".
    public var label: String { modifiers.symbols + Self.keyName(keyCode) }

    /// The 0 key (⌃⌥⌘0).
    public static let zeroKeyCode = 29
    /// The delete (backspace) key (⌃⌥⌫).
    public static let deleteKeyCode = 51
    private static let keyNames: [Int: String] = [zeroKeyCode: "0", f3KeyCode: "F3", 123: "←", 124: "→", 125: "↓", 126: "↑", deleteKeyCode: "⌫"]

    /// The name of a key code as shown on a key cap; "Key 12" for codes CenterFrame doesn't use.
    public static func keyName(_ keyCode: Int) -> String {
        keyNames[keyCode] ?? "Key \(keyCode)"
    }
}

/// Everything a shortcut can trigger, each with its one fixed key.
public enum HotKeyAction: String, Sendable, CaseIterable {
    /// F3: frame ⇄ MacBook.
    case frameToggle
    /// ⇧F3: onto the shelf.
    case toShelf
    /// ⌃⇧F3: focus mode on/off.
    case focusMode
    /// ⌃⌥← / ⌃⌥→: left / right half of the frame (of the screen without a frame).
    case leftHalf, rightHalf
    /// ⌃⌥↑ / ⌃⌥↓: upper / lower half of the same area, the window's width and left edge kept.
    case topHalf, bottomHalf
    /// ⌃⌥⌫: almost maximized, 90 % of the display it is on, centred (the size F3 uses on the MacBook).
    case almostMaximize
    /// ⌃⌥⌘0: every window back on screen (safety).
    case bringAllBack

    public var title: String {
        switch self {
        case .frameToggle: return "Frame ⇄ MacBook"
        case .toShelf: return "To the Shelf"
        case .focusMode: return "Focus Mode"
        case .leftHalf: return "Left Half"
        case .rightHalf: return "Right Half"
        case .topHalf: return "Top Half"
        case .bottomHalf: return "Bottom Half"
        case .almostMaximize: return "Almost Maximize"
        case .bringAllBack: return "Bring All Windows Back"
        }
    }

    public var shortcut: Shortcut {
        let controlOption: ShortcutModifiers = [.control, .option]
        switch self {
        case .frameToggle: return Shortcut(keyCode: Shortcut.f3KeyCode)
        case .toShelf: return Shortcut(keyCode: Shortcut.f3KeyCode, modifiers: .shift)
        case .focusMode: return Shortcut(keyCode: Shortcut.f3KeyCode, modifiers: [.control, .shift])
        case .leftHalf: return Shortcut(keyCode: 123, modifiers: controlOption)
        case .rightHalf: return Shortcut(keyCode: 124, modifiers: controlOption)
        case .topHalf: return Shortcut(keyCode: 126, modifiers: controlOption)
        case .bottomHalf: return Shortcut(keyCode: 125, modifiers: controlOption)
        case .almostMaximize: return Shortcut(keyCode: Shortcut.deleteKeyCode, modifiers: controlOption)
        case .bringAllBack: return Shortcut(keyCode: Shortcut.zeroKeyCode, modifiers: [.control, .option, .command])
        }
    }

    /// F3 combinations go through the key tap, the others are Carbon hotkeys.
    public var usesKeyTap: Bool { shortcut.isF3Key }

    /// Whether the shortcut may fall back to a Carbon hotkey while the key tap is not running:
    /// none of the F3 combinations. A Carbon hotkey takes its key every time, so F3 could no
    /// longer stay Mission Control's where CenterFrame has nothing to do (SPEC §5), nor ⌃⇧F3
    /// stay macOS' key while there is no shelf (SPEC §8); ⇧F3 macOS refuses anyway
    /// (only ⌥ and ⇧, MACOS.md fact 37). Without the tap focus mode is in the menu.
    public var worksWithoutKeyTap: Bool { !usesKeyTap }

    /// The shortcuts the menu names one by one (SPEC §1): those that could not be registered,
    /// except, while the key tap is not running, the ones only the tap can serve; the menu's
    /// "key tap not running" line stands for those.
    public static func warnings(failed: [HotKeyAction], tapRunning: Bool) -> [HotKeyAction] {
        failed.filter { tapRunning || $0.worksWithoutKeyTap }
    }

    /// The action of a pressed key (the key tap asks this; key code 160 counts as F3).
    public static func action(for shortcut: Shortcut) -> HotKeyAction? {
        allCases.first { $0.shortcut == shortcut }
    }
}

/// Whether F3 / ⇧F3 have a window to act on, decided in the key tap from window-server data only
/// (no Accessibility there, MACOS.md fact 38). Otherwise the key stays Mission Control (SPEC §5).
public enum KeyTarget {
    /// The front app (not CenterFrame) owns the topmost normal window, and that window is not full
    /// screen. On the bare desktop Finder is in front while its windows sit below other apps'
    /// (fact 26); a full-screen window can't be moved, so F3 there is Mission Control, not a beep.
    public static func frontAppOwnsMovableTop(frontPID: Int32?, ownPID: Int32, top: (pid: Int32, frame: ScreenRect)?,
                                              screens: [ScreenRect]) -> Bool {
        guard let frontPID, frontPID != ownPID, let top, top.pid == frontPID else { return false }
        return !coversAScreen(top.frame, screens: screens)
    }

    /// Whether a window is as large as one of the screens (within 2 pt): full screen, or an
    /// invisible overlay.
    public static func coversAScreen(_ frame: ScreenRect, screens: [ScreenRect]) -> Bool {
        screens.contains { Snapping.matches($0, frame, tolerance: 2) }
    }
}
