import AppKit
import CenterFrameCore

/// Automatic groups by app (SPEC §7 "Groups"): when a lane is crowded, the tabs of one app stand
/// as one group named after the app. Never saved; worked out at every layout.
extension ShelfController {
    /// The app a window's tab is grouped by; nil for a tab the user took out of an app group
    /// (`ShelvedWindow.ownTab`) or whose app is unknown.
    func groupApp(of id: CGWindowID, pid: pid_t) -> String? {
        guard shelved[id]?.ownTab != true, let app = NSRunningApplication(processIdentifier: pid) else { return nil }
        return app.localizedName ?? app.bundleIdentifier
    }
}
