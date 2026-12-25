/// Windows lying in a hiding spot that CenterFrame does not hold (SPEC §9 "stray rescue"):
/// typically after a restart, when an app saved its window while it waited out of sight and
/// macOS opened it there again (Mail did, 2026-10-28). Such a window lies exactly in a display's
/// bottom-right corner; other apps' own off-screen windows are left alone. Pure.
public enum StrayWindows {
    /// Whether `frame` is out of sight in a hiding spot: the bottom-right corner of a display.
    public static func isLeftInHiding(_ frame: ScreenRect, displays: [ScreenRect]) -> Bool {
        guard !displays.isEmpty, ScreenGuard.isOutOfSight(frame, displays: displays) else { return false }
        return displays.contains { HidingSpot.isInCorner(frame, display: $0) }
    }

    /// A window found in the corner may be as small as its app allows (builds before 2026-11-06
    /// parked windows shrunk; its real size is unknown without a record): below this it is given
    /// `rescueSize` on coming back.
    static let shrunkBelow = ScreenSize(width: 320, height: 240)
    static let rescueSize = ScreenSize(width: 720, height: 520)

    /// Where a lost window comes back: centred in the usable area of the main display, its size
    /// kept where it fits. A window shrunk by parking (smaller than `shrunkBelow` either way)
    /// gets a comfortable size instead.
    public static func rescueFrame(size: ScreenSize, visible: ScreenRect) -> ScreenRect {
        let shrunk = size.width < shrunkBelow.width || size.height < shrunkBelow.height
        let wanted = shrunk ? ScreenSize(width: max(size.width, rescueSize.width), height: max(size.height, rescueSize.height)) : size
        return FrameCommands.centered(wanted, in: visible)
    }
}
