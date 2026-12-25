/// Tabs across displays and desktops (SPEC §7, DECISIONS D9). Pure decisions; the app
/// owns the panels, the windows and the clock. Public API only (D6).
public enum TabDisplays {
    /// How tabs relate to desktops (Spaces).
    public enum Mode: Sendable, Equatable {
        /// A second display (any, managed or not) is attached: a tab is usable on every desktop (panels join all Spaces),
        /// and a tab used on a desktop that is not its window's brings the window along (`DesktopHop`).
        case everywhere
        /// Only the MacBook: a tab shows only on the desktop its window lives on.
        case ownDesktop
    }

    /// `canBringApps`: with one display, whether an app can be brought to the desktop the user is on
    /// (`AppPull`); then tabs are on every desktop there too.
    public static func mode(displayCount: Int, canBringApps: Bool = false) -> Mode {
        displayCount > 1 || canBringApps ? .everywhere : .ownDesktop
    }

    /// Which desktop a window behind a tab is on, as far as CenterFrame can tell (MACOS.md fact
    /// 131). A parked window's on-screen state is only trusted when it says "here": right after
    /// wake, or for a window in a hiding spot, the window server can say "not on screen" for a
    /// window on this very desktop (device log 2026-11-04). "Elsewhere" needs positive knowledge:
    /// the desktop the window was last seen on, still a known desktop and not the active one.
    public enum Membership: Sendable, Equatable {
        case here
        case elsewhere
        case unknown
    }

    /// - onScreenNow: the window server lists it on screen now (only a yes counts).
    /// - remembered: the desktop number it was last seen on (`TabDesktops`), nil when not known.
    /// - current: the active desktop's number, nil when it cannot be told.
    /// - known: the desktops CenterFrame has a probe on.
    public static func membership(onScreenNow: Bool, remembered: Int?, current: Int?, known: Set<Int>) -> Membership {
        if onScreenNow { return .here }
        guard let remembered, let current, known.contains(remembered) else { return .unknown }
        return remembered == current ? .here : .elsewhere
    }

    /// Only the MacBook: whether a panel for the window is made on this desktop now. Only a
    /// window known to be on another desktop waits for its tab to be made there (when the user
    /// comes to that desktop); in doubt the tab is made here, so it is never missing (D7).
    public static func makesPanelHere(_ membership: Membership) -> Bool {
        membership != .elsewhere
    }

    /// Only the MacBook: whether a window's tab counts as reachable for the watchdog.
    /// - here: its tab must really be on screen here (`panelReachable`);
    /// - elsewhere: its tab stands on its own desktop (ordered in there), or is made there as
    ///   soon as the user comes to that desktop (no panel yet);
    /// - unknown: its tab is reachable here, or stands on the desktop it was ordered in on.
    public static func ownDesktopReachable(_ membership: Membership, panelExists: Bool, tabOrderedIn: Bool,
                                           panelReachable: Bool) -> Bool {
        switch membership {
        case .here: return panelExists && panelReachable
        case .elsewhere: return panelExists ? tabOrderedIn : true
        case .unknown: return panelExists && (panelReachable || tabOrderedIn)
        }
    }

    /// Only the MacBook: the desktop a window's tab stands on, by its number (SPEC §7 "Tabs and
    /// desktops"). A group tab stands once on every desktop its members' tabs would stand on, so
    /// it moves with its desktop exactly like a window's tab (fact 141), and a member counts as
    /// reachable by `ownDesktopReachable` through its group tab on that desktop.
    /// - onScreenNow: the window server lists the window on screen now (only a yes counts);
    /// - seen: the desktop the window was last seen on together with its tab;
    /// - placed: the desktop its group tab was first ordered in on while its window's desktop was
    ///   not known (it keeps standing there, as a window's tab panel does);
    /// - current: the active desktop; known: the desktops CenterFrame has a probe on.
    /// In doubt the active desktop (D7: the tab is never missing).
    public static func panelDesk(onScreenNow: Bool, seen: Int?, placed: Int?, current: Int?, known: Set<Int>) -> Int? {
        if onScreenNow { return current }
        if let seen, known.contains(seen) { return seen }
        if let placed, known.contains(placed) { return placed }
        return current
    }

    /// With a second display: whether a member of a tab group counts as reachable. Through its
    /// group tab only while it shows on this desktop (it is in the fan here); a member the user's
    /// choice hides here counts like any tab hidden by choice (`TabSpaces.countsAsVisible`) while
    /// its window is not on this desktop.
    public static func everywhereMemberReachable(groupTabReachable: Bool, showsHere: Bool, countsAsVisibleByChoice: Bool,
                                                 windowOnScreenHere: Bool) -> Bool {
        (groupTabReachable && showsHere) || (countsAsVisibleByChoice && !windowOnScreenHere)
    }
}

/// Bringing a window to the desktop the user is on with one display: macOS only moves all windows of
/// an app together (MACOS.md fact 183). So it is done only when no window the user sees on another
/// desktop would come along.
public enum AppPull {
    public struct Window: Sendable {
        /// Waits out of sight behind its tab (not out of it): it may come along.
        public var isBehindTab: Bool
        /// The desktops it shows on; empty: closed (macOS keeps closed windows around), or minimized.
        public var desktops: Set<UInt64>

        public init(isBehindTab: Bool, desktops: Set<UInt64>) {
            self.isBehindTab = isBehindTab
            self.desktops = desktops
        }
    }

    /// `others`: the app's other ordinary windows; `current`: the desktop the user is on.
    public static func isAllowed(others: [Window], current: UInt64) -> Bool {
        !others.contains { window in
            !window.isBehindTab && !window.desktops.isEmpty && !window.desktops.contains(current)
        }
    }
}

/// Bringing a window to the desktop the user is on without private API: Accessibility moves a
/// window onto another display and macOS puts it on that display's active Space. So a hidden
/// window hops out of sight to another display's corner and back to the display of the tab.
public enum DesktopHop {
    public struct Route: Equatable, Sendable {
        /// Where the window waits for a moment (another display's corner, out of sight).
        public var waypoint: ScreenRect
        /// Where it comes back to: the corner of the display the tab is on (still out of sight).
        public var home: ScreenRect
    }

    /// The route for a window of `size` (it keeps it all the way, SPEC §9) to land on `target`'s
    /// active desktop, or nil when it cannot be done out of sight (no other display, or a corner
    /// that another display would show).
    public static func route(target: ScreenRect, others: [ScreenRect], size: ScreenSize) -> Route? {
        guard HidingSpot.cornerIsFree(display: target, otherDisplays: others, size: size) else { return nil }
        for other in others {
            let rest = others.filter { $0 != other } + [target]
            guard HidingSpot.cornerIsFree(display: other, otherDisplays: rest, size: size) else { continue }
            return Route(waypoint: HidingSpot.cornerFrame(display: other, size: size),
                         home: HidingSpot.cornerFrame(display: target, size: size))
        }
        return nil
    }
}
