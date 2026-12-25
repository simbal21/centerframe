import AppKit
import CenterFrameCore

/// Which tabs count as reachable for the hard rule (DECISIONS D7: a window is out of sight only
/// while its tab is reachable), and which desktop a window behind a tab is on.
extension TabLaneController {
    /// Tab panels exist but none can show on this Space (a Space no panel can join). The hidden
    /// windows there are not on this Space either. Only for a real full-screen Space: never with
    /// only the MacBook (panels stay on their own desktop, so a desktop without panels of its own
    /// is an ordinary desktop), and never while a hidden window is on this Space. Tabs also exist
    /// on full-screen Spaces (`fullScreenAuxiliary`), so this is rare; it guards against false alarms.
    var isOnSpaceWithoutTabs: Bool {
        HiddenWindowWatchdog.skipsCheck(
            ownDesktopMode: shelves.tabMode == .ownDesktop,
            panelOrderedIn: panels.values.contains { $0.isVisible },
            panelOnActiveSpace: panels.values.contains { $0.isVisible && $0.isOnActiveSpace },
            hiddenWindowOnThisSpace: shelves.hiddenWindows.contains { WindowServer.isOnScreen($0) })
    }

    /// Windows whose tab counts as reachable for the hard rule (a window may be out of sight only
    /// while its tab is): the panel is ordered in on this Space and either overlaps some display
    /// or is tucked by auto-hide. State, not geometry: a tucked tab is entirely past the edge (or
    /// faded out in place beside another display) on purpose, like the Dock, and the mouse at the
    /// edge calls it back (`HiddenWindowWatchdog.tabIsReachable`). A tab stepped aside for an open
    /// fan counts the same way: it comes back when the fan closes (a click on its group tab, or by
    /// itself once the mouse left a fan opened by hover). A tab the user's desktop choice
    /// hides on this desktop ("Only on this desktop" elsewhere, "Not on this desktop") counts too,
    /// as long as it shows on another known desktop: that is a choice, not a lost window
    /// (`TabSpaces.countsAsVisible`). A tab hidden on every desktop cannot be chosen
    /// (`TabDesktops.canHideHere`).
    ///
    /// A member of a tab group is reachable through its group tab (SPEC §7 "Groups"): the group
    /// tab is ordered in on this Space and overlaps a display or is tucked, and the member is in
    /// its fan here (it shows on this desktop). A group tab not reachable leaves its members
    /// unreachable, so the watchdog brings their windows back.
    func windowsWithVisibleTab() -> Set<CGWindowID> {
        let screens = NSScreen.screens.map(\.frame)
        let mode = shelves.tabMode
        // One look at the window server for all of them: this runs several times per layout.
        let onScreenNow = WindowServer.onScreenFrames()
        var reachability: [(window: UInt32, reachable: Bool)] = []
        for item in items {
            guard let panel = panels[item.key] else { continue }
            let frame = panel.frame
            let overlaps = screens.contains { screen in
                let overlap = screen.intersection(frame)
                return !overlap.isNull && overlap.width >= 2 && overlap.height >= 2
            }
            let reachable = HiddenWindowWatchdog.tabIsReachable(orderedIn: panel.isVisible, onActiveSpace: panel.isOnActiveSpace,
                                                                overlapsDisplay: overlaps, tucked: isAway(item))
            // Only the MacBook: seen on screen and reachable here, the panel is on this desktop
            // (the single check right after ordering it in can miss).
            if mode == .ownDesktop, overlaps, panel.isVisible, panel.isOnActiveSpace { noteOrderedHere(item) }
            let isGroup = item.group != nil
            for tab in item.tabs {
                let onScreen = onScreenNow[tab.window] != nil
                switch mode {
                case .everywhere:
                    // A tab left off this desktop by the user's choice only counts while its window
                    // isn't on this desktop either; a window waiting out of sight here needs its tab
                    // here (for a member: in its group's fan here).
                    let byChoice = desktops.countsAsVisible(tab.window, tabOnScreenHere: false)
                    reachability.append((tab.window, isGroup
                        ? TabDisplays.everywhereMemberReachable(groupTabReachable: reachable, showsHere: desktops.isVisible(tab.window),
                                                                countsAsVisibleByChoice: byChoice, windowOnScreenHere: onScreen)
                        : reachable || (byChoice && !onScreen)))
                case .ownDesktop:
                    // Only the MacBook: a window's tab lives on its window's own desktop, a member's
                    // group tab on the desktop its tab would stand on (`TabDisplays.panelDesk`). From
                    // another desktop the window counts as reachable through the panel that stands
                    // there. Which desktop a window is on is never read from "not on screen" (fact 131).
                    let membership = desktops.membership(of: tab.window, onScreenNow: onScreen)
                    reachability.append((tab.window, TabDisplays.ownDesktopReachable(
                        membership, panelExists: true, tabOrderedIn: orderedOnOwnDesktop.contains(item.key), panelReachable: reachable)))
                }
            }
        }
        // Only the MacBook: a window known to be on another desktop whose panel is not made yet
        // (the panels were made again meanwhile, or its group tab has not stood there yet) gets it
        // there when the user comes to that desktop (`refresh` on every desktop change).
        if mode == .ownDesktop {
            for item in items where panels[item.key] == nil {
                for tab in item.tabs {
                    reachability.append((tab.window, TabDisplays.ownDesktopReachable(desktops.membership(of: tab.window, onScreenNow: onScreenNow[tab.window] != nil),
                                                                                     panelExists: false, tabOrderedIn: false, panelReachable: false)))
                }
            }
        }
        // A window counts once any of its panels is reachable.
        return Set(reachability.filter(\.reachable).map(\.window))
    }
}
