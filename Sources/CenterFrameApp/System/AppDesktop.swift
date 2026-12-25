import AppKit
import CenterFrameCore

/// Bringing an app to the desktop the user is on with the MacBook alone (DECISIONS D6, D9, MACOS.md
/// fact 183). There is no public call for it, and with one display no hop (fact 53). macOS ignores
/// every private call that moves one window of another app; the one behind the Dock's "Assign To"
/// works, for all windows of the app at once. It is taken back at once, so nothing stays assigned
/// and no setting is written. Everything here only reads, except `bring`.
@MainActor
enum AppDesktop {
    private static let connection = CGSMainConnectionID()

    /// The desktop (or full-screen Space) showing on the only display; nil when macOS does not say.
    static func current() -> UInt64? { (showing()?["id64"] as? NSNumber)?.uint64Value }

    /// The desktops (or full-screen Spaces) showing now, one per display; empty when macOS does not say.
    static func allCurrent() -> Set<UInt64> {
        let displays = CGSCopyManagedDisplaySpaces(connection)?.takeRetainedValue() as? [[String: Any]] ?? []
        return Set(displays.compactMap { (($0["Current Space"] as? [String: Any])?["id64"] as? NSNumber)?.uint64Value })
    }

    /// A full-screen Space shows on the only display (type 0 is a desktop).
    static func isFullScreen() -> Bool { ((showing()?["type"] as? NSNumber)?.intValue ?? 0) != 0 }

    private static func showing() -> [String: Any]? {
        guard let displays = CGSCopyManagedDisplaySpaces(connection)?.takeRetainedValue() as? [[String: Any]], displays.count == 1,
              let space = displays[0]["Current Space"] as? [String: Any] else { return nil }
        return space
    }

    /// The desktops a window is on; empty for one that is not ordered in anywhere.
    static func desktops(of id: CGWindowID) -> Set<UInt64> {
        let list = CGSCopySpacesForWindows(connection, 7, [NSNumber(value: id)] as CFArray)?.takeRetainedValue() as? [NSNumber]
        return Set((list ?? []).map(\.uint64Value))
    }

    /// The windows really showing on some desktop, in sight or not: not the closed ones macOS keeps in
    /// its list with a desktop (nearly every app has some; Finder, 2026-12-23), nor minimized ones.
    /// nil when macOS does not say.
    static func showingWindows() -> Set<CGWindowID>? {
        guard let displays = CGSCopyManagedDisplaySpaces(connection)?.takeRetainedValue() as? [[String: Any]] else { return nil }
        let spaces = displays.flatMap { $0["Spaces"] as? [[String: Any]] ?? [] }.compactMap { $0["id64"] as? NSNumber }
        var setTags: UInt64 = 0, clearTags: UInt64 = 0
        guard !spaces.isEmpty,
              let list = CGSCopyWindowsWithOptionsAndTags(connection, 0, spaces as CFArray, 2, &setTags, &clearTags)?
                .takeRetainedValue() as? [NSNumber] else { return nil }
        return Set(list.map(\.uint32Value))
    }

    /// Whether the user assigned the app to a desktop in the Dock ("Assign To"): that choice is never
    /// touched. Read only.
    static func isAssignedByUser(_ pid: pid_t) -> Bool {
        guard let bundle = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier?.lowercased(),
              let bindings = CFPreferencesCopyAppValue("app-bindings" as CFString, "com.apple.spaces" as CFString) as? [String: Any]
        else { return false }
        return bindings.keys.contains { $0.lowercased() == bundle }
    }

    /// Brings every window of `pid` to `desktop` and lets the assignment go again. Returns whether
    /// `window` is there now.
    static func bring(_ pid: pid_t, to desktop: UInt64, checking window: CGWindowID) async -> Bool {
        assigned[pid, default: 0] += 1
        guard CGSProcessAssignToSpace(connection, pid, desktop) == 0 else {
            release(pid)
            return false
        }
        // About 2 ms on macOS 27.2.
        for _ in 0..<25 where !desktops(of: window).contains(desktop) { try? await Task.sleep(for: .milliseconds(8)) }
        release(pid)
        return desktops(of: window).contains(desktop)
    }

    /// Apps assigned right now, with how many calls wait on them.
    private static var assigned: [pid_t: Int] = [:]

    private static func release(_ pid: pid_t) {
        assigned[pid, default: 1] -= 1
        guard assigned[pid, default: 0] <= 0 else { return }
        assigned[pid] = nil
        if CGSProcessAssignToSpace(connection, pid, 0) != 0, CGSProcessAssignToSpace(connection, pid, 0) != 0 {
            Log.tabs.error("bring app: app \(pid, privacy: .public) could not be let go again")
        }
    }

    /// Quitting while an app is being brought over: nothing stays assigned.
    static func releaseAll() {
        for pid in assigned.keys { _ = CGSProcessAssignToSpace(connection, pid, 0) }
        assigned.removeAll()
    }
}

// Private calls (DECISIONS D6), each allowed by name in scripts/check-no-network.sh.
@_silgen_name("CGSMainConnectionID")
private func CGSMainConnectionID() -> Int32
@_silgen_name("CGSCopyManagedDisplaySpaces")
private func CGSCopyManagedDisplaySpaces(_ connection: Int32) -> Unmanaged<CFArray>?
@_silgen_name("CGSCopySpacesForWindows")
private func CGSCopySpacesForWindows(_ connection: Int32, _ mask: Int32, _ windows: CFArray) -> Unmanaged<CFArray>?
@_silgen_name("CGSCopyWindowsWithOptionsAndTags")
private func CGSCopyWindowsWithOptionsAndTags(_ connection: Int32, _ owner: Int32, _ spaces: CFArray, _ options: Int32,
                                              _ setTags: UnsafeMutablePointer<UInt64>, _ clearTags: UnsafeMutablePointer<UInt64>) -> Unmanaged<CFArray>?
@_silgen_name("CGSProcessAssignToSpace")
private func CGSProcessAssignToSpace(_ connection: Int32, _ pid: Int32, _ space: UInt64) -> Int32
