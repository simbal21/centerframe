/// Which windows of the window server's list CenterFrame looks at, by size. Pure; the app reads
/// the list (`WindowServer.normalWindows`).
public enum WindowListing {
    /// What the list is read for.
    public enum Purpose: Sendable {
        /// Windows the user works with (the access probe, window sets): helper and tooltip
        /// windows of 50 pt or less either way are left out.
        case work
        /// Windows that may lie in a hiding spot: any size. Builds before 2026-11-06 parked windows
        /// shrunk to their app's minimum, 87 × 33 for an app without one (MACOS.md fact 69); a
        /// size filter would hide exactly those from the stray rescue.
        case strayRescue
    }

    /// Below this either way a layer-0 window is not one to work with.
    static let workMinimum: Double = 50

    public static func includes(_ frame: ScreenRect, for purpose: Purpose) -> Bool {
        switch purpose {
        case .work: return frame.width > workMinimum && frame.height > workMinimum
        case .strayRescue: return frame.width > 0 && frame.height > 0
        }
    }
}
