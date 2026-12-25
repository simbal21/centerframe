import AppKit
import CenterFrameCore

/// Which tab panel shows on which desktop (SPEC §7 "Tabs and desktops", DECISIONS D9), the same
/// rule for a window's tab and a group tab (fact 141):
/// - with a second display every panel joins all desktops and is ordered in or out by the user's
///   desktop choice (a group tab where any member shows), all at the same moment;
/// - with the MacBook alone a panel stands on one desktop (no `.canJoinAllSpaces`) and moves with
///   it when macOS slides from desktop to desktop: a window's tab on its window's desktop, a group
///   tab once on every desktop its members' tabs would stand on (`TabDisplays.panelDesk`).
extension TabLaneController {
    /// Another desktop is active: the tabs that belong here show. Only the MacBook: the members
    /// of each group are sorted onto their desktops again, and the panels of this desktop that
    /// are not made yet are made now.
    func desktopChanged() {
        desktops.noteSpace(force: true)
        endRename(save: true, restoreFocus: false)
        closeAllFans(animated: false)
        if shelves.tabMode == .ownDesktop {
            refresh()
        } else {
            applyDesktopVisibility()
        }
    }

    /// Only the MacBook: whether the item's panel stands (or is to be made) on the active desktop.
    func standsHere(_ item: LaneItem) -> Bool {
        switch item.key {
        case let .tab(tab): return TabDisplays.makesPanelHere(ownDesktopMembership(tab.window))
        case let .group(group): return group.desk == nil || group.desk == desktops.activeDesk
        }
    }

    func orderIn(_ item: LaneItem, _ panel: SideTabPanel) {
        let key = item.key
        // Only the MacBook: a panel stays on the desktop it was first ordered in on. Ordering it
        // in again from another desktop would move it away from its windows' desktop.
        if shelves.tabMode == .ownDesktop, orderedOnOwnDesktop.contains(key) || !standsHere(item) { return }
        // Never in at a stale frame: it goes where it belongs first, then on screen.
        panel.cancelMotion()
        if let goal = targets[key], !Self.isNear(panel.frame, goal) { panel.setFrame(goal, display: false) }
        panel.orderFrontRegardless()
        if shelves.tabMode == .ownDesktop, panel.isOnActiveSpace { noteOrderedHere(item) }
        Log.tabs.notice("\(Self.describe(key), privacy: .public) ordered in at \(String(describing: panel.frame), privacy: .public)")
    }

    /// Only the MacBook: the panel is on the active desktop. A window on screen is remembered
    /// there; a group member whose window's desktop is not known keeps standing there.
    func noteOrderedHere(_ item: LaneItem) {
        orderedOnOwnDesktop.insert(item.key)
        for tab in item.tabs {
            if WindowServer.isOnScreen(tab.window) {
                desktops.noteSeenHere(tab.window)
            } else if item.group != nil {
                desktops.notePlacedHere(tab.window)
            }
        }
    }

    /// The one way a panel goes: stopped, ordered out and forgotten with its goal.
    func removePanel(_ key: PanelKey) {
        guard let panel = panels.removeValue(forKey: key) else { return }
        panel.cancelMotion()
        panel.orderOut(nil)
        targets[key] = nil
        orderedOnOwnDesktop.remove(key)
        if case let .group(group) = key { removeFan(group) }
    }

    func removeAllPanels() {
        for key in Array(panels.keys) { removePanel(key) }
    }

    func orderOut(_ key: PanelKey, _ panel: SideTabPanel) {
        panel.cancelMotion()
        panel.orderOut(nil)
        orderedOnOwnDesktop.remove(key)
        if case let .group(group) = key { closeFan(group, animated: false) }
        Log.tabs.notice("\(Self.describe(key), privacy: .public) ordered out at \(String(describing: panel.frame), privacy: .public)")
    }

    /// Whether a member shows in its group's fan here: with a second display by the user's
    /// choice; only the MacBook always (its group tab here holds just the members of this desktop).
    func memberShowsHere(_ tab: SideTab) -> Bool {
        shelves.tabMode == .ownDesktop || desktops.isVisible(tab.window)
    }

    /// Whether the panel is ordered in: with a second display by the user's choice (a group tab
    /// where any of its members shows, SPEC §7 "Groups"); only the MacBook always (the panel stays
    /// on its own desktop).
    func shouldShow(_ item: LaneItem) -> Bool {
        item.tabs.contains(where: memberShowsHere)
    }

    /// Plugging or unplugging a monitor changes how tabs relate to desktops: all panels are made
    /// again for the new mode (the choices of the right-click menu only mean something with
    /// panels on all desktops, so they start over).
    /// Returns whether the panels were made again.
    @discardableResult
    func switchModeIfNeeded() -> Bool {
        let mode = shelves.tabMode
        guard panelMode != mode else { return false }
        defer { panelMode = mode }
        if panelMode != nil {
            Log.tabs.notice("mode changes to \(mode == .everywhere ? "every desktop" : "own desktop", privacy: .public); panels made again")
            removeAllPanels()
            desktops.clearAll()
            return true
        }
        return false
    }

    /// The active Space changed or a choice was made: show the tabs that belong on this desktop.
    /// Only orders panels in or out; never touches a window.
    func applyDesktopVisibility() {
        for item in items {
            guard let panel = panels[item.key] else { continue }
            if shouldShow(item) {
                if !panel.isVisible { orderIn(item, panel) }
            } else if panel.isVisible {
                orderOut(item.key, panel)
            }
        }
        tucker.watch(model.isTrusted && panels.values.contains { $0.isVisible })
        onTabsChanged?()
    }

    /// Whether the item's panel shows on the desktop the user is on (for reordering and menus).
    func isShownHere(_ item: LaneItem) -> Bool {
        guard let panel = panels[item.key] else { return false }
        return panel.isVisible && panel.isOnActiveSpace
    }

    /// Only the MacBook: which desktop a window behind a tab is on (`TabDisplays.membership`).
    func ownDesktopMembership(_ id: CGWindowID) -> TabDisplays.Membership {
        desktops.membership(of: id, onScreenNow: WindowServer.isOnScreen(id))
    }
}
