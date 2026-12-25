import os

/// Debug logging to the local unified log only (Console.app / `log stream`). Nothing leaves the Mac.
/// One category per area, so a device test can watch one:
/// log stream --predicate 'subsystem == "io.github.simbal21.CenterFrame" && category == "safety"' --level debug
enum Log {
    private static let subsystem = "io.github.simbal21.CenterFrame"
    /// Dragging windows: snapping, docking, the drop box, sticky edges.
    static let drag = Logger(subsystem: subsystem, category: "drag")
    /// Shelves: membership, layouts, stacks, hover, moves.
    static let shelf = Logger(subsystem: subsystem, category: "shelf")
    /// Tabs: lanes, reveals, mirrors, desktops, auto-hide.
    static let tabs = Logger(subsystem: subsystem, category: "tabs")
    /// Never losing a window: hiding, the watchdog, the record, returns, stray rescue.
    static let safety = Logger(subsystem: subsystem, category: "safety")
    /// Keyboard: the key tap, hotkeys, window commands.
    static let keys = Logger(subsystem: subsystem, category: "keys")
    /// Launch, setup, permissions, quitting.
    static let app = Logger(subsystem: subsystem, category: "app")
    /// The config file on disk.
    static let config = Logger(subsystem: subsystem, category: "config")
    /// Window sets: saving, restoring, their file.
    static let windowSets = Logger(subsystem: subsystem, category: "windowSets")
    /// Displays and the frame layout.
    static let displays = Logger(subsystem: subsystem, category: "displays")
    /// Accessibility calls (the focused window, snapping) and mini players.
    static let ax = Logger(subsystem: subsystem, category: "ax")
}
