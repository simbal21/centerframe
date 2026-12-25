import AppKit
import CenterFrameCore

/// What a tab does (SPEC §7): hovered, its window comes out beside it (brought over from another
/// desktop first); clicked, it also gets the keyboard; dragged, it reorders, makes a group or
/// tears out; right-clicked, its menu (`TabMenus`). A group tab opens its fan on hover or click
/// (`TabGroupFans`); double-clicked, it is renamed.
extension TabLaneController {
    /// What a panel does when it is hovered, clicked, dragged or asked for its menu.
    func connect(_ panel: SideTabPanel, to item: LaneItem) {
        let first = item.first
        // Dragging reorders: the neighbours slide out of the way, the drop remembers the order. A
        // mirror in another display's lane is not where the window's own tab stands: it stays
        // put and glides back.
        panel.reorderable = !first.isMirror
        panel.onDragMoved = { [weak self] frame in self?.dragMoved(item, frame: frame) }
        panel.onPress = carriesWindow(item) ? { [weak self] in self?.carry.prepare(first.window) } : nil
        panel.onMoved = { [weak self, weak panel] in
            guard let self, let panel else { return }
            self.dragDropped(item, panel: panel)
        }
        if let group = item.group {
            panel.tearable = false
            panel.showGroup(name: groupName(item), colors: TabGroupLook.colors(of: item.tabs), count: item.tabs.count,
                            side: first.side, isMirror: first.isMirror)
            panel.onEnter = { [weak self] in self?.openFan(group) }
            panel.onClick = { [weak self] in self?.toggleFanPin(group) }
            panel.onDoubleClick = { [weak self] in self?.beginRename(group) }
            panel.onTornOut = nil
            panel.menuProvider = { [weak self] in self?.groupMenu(group) }
            panel.actionsProvider = { [weak self] in self?.groupActions(group) ?? [] }
            return
        }
        let id = first.window
        panel.tearable = true
        panel.onEnter = { [weak self] in self?.tabHovered(first) }
        panel.onClick = { [weak self] in self?.tabClicked(first) }
        panel.onDoubleClick = nil
        panel.menuProvider = { [weak self] in self?.tabMenu(first) }
        panel.actionsProvider = { [weak self] in self?.tabActions(first) ?? [] }
        panel.onTornOut = { [weak self] drop in
            guard let self else { return }
            // The drag ends here too: the neighbours glide back to their rest frames; a carried
            // window is given back where the tab was let go, not carried home.
            self.carry.cancel(id)
            self.endDrag(of: item, panel: nil)
            self.shelves.tearOut(id, to: drop)
        }
    }

    /// A group's name as it shows: "More", the user's name, or the suggestion from its members.
    func groupName(_ item: LaneItem) -> String {
        guard case let .group(group) = item.key else { return item.first.title ?? "" }
        let custom: String? = if case let .user(id) = group.id { shelves.tabGroups.group(withID: id)?.customName } else { nil }
        return TabGroupLook.name(of: group.id, customName: custom, members: item.tabs)
    }

    /// Whether the mouse still rests on a window's tab: its own panel, or its member in an open fan.
    func isHovered(_ tab: SideTab) -> Bool {
        switch panelKey(of: tab) {
        case let .group(group): return fans[group]?.isHovered(tab.window) == true
        case let key: return panels[key]?.isHovered == true
        }
    }

    /// Hover (after the dwell): the window comes out beside the tab it was called from, on the
    /// display that tab stands on. One that lives on another desktop is brought along with a hop
    /// (only with a second display): an Accessibility move onto another display and back puts it
    /// on this display's active desktop. A tab of another display needs no hop: the move onto its
    /// display already lands there. Only the MacBook: its app is brought here (fact 183). If the hop fails, hovering does nothing (no stand-in picture,
    /// D4); a click then activates the app so macOS switches to the window's desktop.
    func tabHovered(_ tab: SideTab) {
        // The setup assistant is open: CenterFrame moves no windows (SPEC §2). Tearing a tab out
        // or putting its window back still works: that only ever brings a window back.
        // Pinned out: hovering changes nothing, and never moves it here from another desktop.
        guard !model.isPausedForSetup, !shelves.isPinned(tab.key, tab.window), fitsOnHover(tab) else { return }
        Task { @MainActor [weak self] in
            guard let self else { return }
            let hopped = await self.bringHere(tab)
            // The mouse may have left the tab (or the tab gone) while the window hopped.
            guard hopped, self.isHovered(tab), self.fitsOnHover(tab) else { return }
            self.shelves.setRevealedWindow(tab.key, tab.window, host: tab.host)
        }
    }

    /// Windows are pinned out in the tab's lane: hovering brings its window out only in a gap
    /// between them, never pushing one (SPEC §7 "Pinned"); otherwise hovering does nothing.
    private func fitsOnHover(_ tab: SideTab) -> Bool {
        let fits = shelves.canHover(tab.key, tab.window, host: tab.host)
        if !fits { Log.tabs.debug("window \(tab.window, privacy: .public): no gap beside the pinned windows; hover does nothing") }
        return fits
    }

    /// Makes sure the window is on the desktop of the display the tab stands on (see `tabHovered`).
    private func bringHere(_ tab: SideTab) async -> Bool {
        let id = tab.window
        if WindowServer.isOnScreen(id) { return true }
        // Only the MacBook: remembered on this desktop, it is here even when the window server
        // says "not on screen" for its parked window (fact 131).
        if shelves.tabMode == .ownDesktop, desktops.membership(of: id, onScreenNow: false) == .here { return true }
        guard shelves.tabMode == .everywhere, let display = shelves.display(withKey: tab.host) else { return false }
        return await shelves.hopToCurrentDesktop(id, onto: display)
    }

    /// Click (or a member picked in a group's menu): the window comes out pinned (SPEC §7
    /// "Pinned") and becomes the active one; its pinned tab clicked again puts it away. If the hop
    /// did not work, activate it instead: macOS switches to the window's own desktop (with "When
    /// switching to an application, switch to a Space with open windows" on), and once it is on
    /// screen it is pinned out there.
    func tabClicked(_ tab: SideTab) {
        endRename(save: true, restoreFocus: false)
        guard !model.isPausedForSetup else { return }
        // Asked now, not from the tab as it was when its panel was set up.
        if shelves.isPinned(tab.key, tab.window) {
            // Pinned out on another desktop: a click here wants it here, not put away
            // out of sight. Where it cannot come, macOS goes to it.
            if shelves.isOnOtherDesktop(tab.window), let display = shelves.display(withKey: tab.host) {
                guard shelves.hasRoomToHop(tab.key, tab.window, host: tab.isMirror ? tab.host : nil) else {
                    wobble(tab)
                    return
                }
                Task { @MainActor [weak self] in
                    let came = await self?.shelves.hopToCurrentDesktop(tab.window, onto: display) ?? false
                    // Like a new pin: where there is no room for all, the oldest here goes, not this one.
                    if came {
                        self?.shelves.strips[tab.key]?.pinAnchor = tab.window
                        self?.shelves.pinHopped(tab.key, tab.window, host: tab.isMirror ? tab.host : nil)
                    }
                    self?.shelves.activate(tab.window, rememberFront: true)
                    // It shares the room with the windows pinned on this desktop now.
                    self?.shelves.scheduleLayout(tab.key)
                }
                return
            }
            // Pinned out of this very tab: put away. Out of another display's tab: it stays there
            // (a tab here never closes a window pinned elsewhere); this tab says so.
            if shelves.revealHost(tab.key, tab.window) == (tab.isMirror ? tab.host : nil) {
                shelves.putPinnedAway(tab.key, tab.window)
            } else {
                wobble(tab)
            }
            return
        }
        // No room beside the windows pinned in this lane: the tab shakes and nothing opens.
        guard shelves.canPin(tab.key, tab.window, host: tab.host) else {
            wobble(tab)
            return
        }
        pinOut(tab)
    }

    /// "No room": the tab (or the member in its fan) shakes briefly, like a refused password.
    func wobble(_ tab: SideTab) {
        Log.tabs.notice("window \(tab.window, privacy: .public): no room to pin it out; its tab wobbles")
        switch panelKey(of: tab) {
        case let .group(group): fans[group]?.wobble(tab.window)
        case let key: panels[key]?.wobble()
        }
    }

    /// The window comes out pinned and gets the keyboard (a click, or its app opened from the
    /// Dock). Without room for it nothing comes out and the tab wobbles.
    func pinOut(_ tab: SideTab) {
        let id = tab.window, key = tab.key
        Task { @MainActor [weak self] in
            guard let self else { return }
            let hopped = await self.bringHere(tab)
            // The click no longer applies if the tab went away meanwhile.
            guard self.panels[self.panelKey(of: tab)] != nil, self.shelves.isShelved(id) else { return }
            if hopped {
                guard self.shelves.pin(key, id, host: tab.host) else {
                    self.wobble(tab)
                    return
                }
                self.shelves.activate(id, rememberFront: true)
                return
            }
            self.shelves.activate(id, rememberFront: true)
            // macOS switches to the window's desktop with an animation; it is pinned out once the
            // window server lists it on screen here (looked at for up to 3 s).
            for _ in 0..<20 {
                try? await Task.sleep(for: .milliseconds(150))
                if WindowServer.isOnScreen(id) {
                    if !self.shelves.pin(key, id, host: tab.host) { self.wobble(tab) }
                    return
                }
            }
        }
    }

    /// Double-click on a group tab, or "Rename Group…": the name is edited right beside the tab.
    func beginRename(_ group: GroupKey) {
        guard case let .user(id) = group.id, let item = items.first(where: { $0.key == .group(group) }),
              let panel = panels[item.key] else { return }
        closeFan(group, animated: true)
        renaming = group
        rename.begin(name: groupName(item), beside: panel.frame, side: item.first.side) { [weak self] name in
            self?.shelves.renameTabGroup(id, to: name)
        }
        rename.onEnd = { [weak self] in self?.renaming = nil }
    }

    /// Ends a rename in progress (a click anywhere else, a desktop change, a fan or tab used, the
    /// group gone). `save` keeps what was typed, like Finder. `restoreFocus`: the app in front
    /// before gets the keyboard back (not after a click, which gives it to what was clicked).
    func endRename(save: Bool, restoreFocus: Bool) {
        guard rename.isEditing else { return }
        rename.end(save: save, restoreFocus: restoreFocus)
        renaming = nil
    }
}
