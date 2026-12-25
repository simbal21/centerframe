import AppKit
import CenterFrameCore

/// Opening and closing group fans (SPEC §7 "Groups"): the hover dwell on a group tab slides its
/// members out (`GroupFanPanel`); a click (or VoiceOver's press) pins it open until the next
/// click; one fan is open at a time per display, and displays never touch each other's fans
/// (maintainer, 2026-11-05: a pin on the MacBook must not stand in the way on the monitor). While it
/// is open the lane's other tabs make room (`TabGroupFan.makeRoom`). A fan opened by hover closes 0.3 s after the mouse left the group tab
/// and the fan, never while a member's window is out. Hovering a member brings its window out
/// like any tab; a member dragged out of the fan and let go in the lane is a tab of its own
/// again; pulled away from the edge it tears out.
extension TabLaneController {
    private func item(for group: GroupKey) -> LaneItem? { items.first { $0.key == .group(group) } }

    /// The members shown in the fan here and where they stand (top-left coordinates): those that
    /// show on this desktop (all, if none does). When some are left out, the shown ones are laid
    /// out again without gaps.
    private func fanMembers(_ item: LaneItem) -> [(tab: SideTab, rect: ScreenRect)] {
        let shown = item.tabs.filter(memberShowsHere)
        guard !shown.isEmpty, shown.count < item.tabs.count,
              let visible = model.displays.first(where: { $0.frame.contains(item.rect.center) })?.visibleFrame else {
            return item.tabs.map { ($0, $0.own) }
        }
        let fan = TabGroupFan.layout(group: item.rect, heights: shown.map(\.own.height), area: visible.minY...visible.maxY)
        return Array(zip(shown, fan.rects))
    }

    private func members(_ shown: [(tab: SideTab, rect: ScreenRect)]) -> [GroupFanPanel.Member] {
        shown.map { GroupFanPanel.Member(tab: $0.tab, face: face(of: $0.tab), frame: appKit($0.rect)) }
    }

    /// Whether a click pinned this group's fan open.
    func isFanPinned(_ group: GroupKey) -> Bool { pinnedFans[group.lane.display] == group }

    /// Hover: the fan opens, unless another one is pinned open on its display (a click switches
    /// the pin there).
    func openFan(_ group: GroupKey) {
        if let pinned = pinnedFans[group.lane.display], pinned != group { return }
        showFan(group)
    }

    /// A click on the group tab: the fan opens and stays open when the mouse leaves; clicked
    /// again, it closes.
    func toggleFanPin(_ group: GroupKey) {
        if isFanPinned(group) {
            closeFan(group, animated: true)
            return
        }
        showFan(group)
        guard fans[group]?.isOpen == true else { return }
        pinnedFans[group.lane.display] = group
        panels[.group(group)]?.setPinned(true)
    }

    private func showFan(_ group: GroupKey) {
        guard let item = item(for: group), let panel = panels[item.key], panel.isVisible, !panel.isDragging,
              !tucker.isTucked(group.lane) else { return }
        // A name being edited is kept (like Finder) and the field goes: it never blocks a fan.
        endRename(save: true, restoreFocus: true)
        fanCloseTasks.removeValue(forKey: group)?.cancel()
        // One fan at a time on a display; another display's fans stay as they are.
        for (other, fan) in fans where other != group && other.lane.display == group.lane.display && fan.isOpen {
            closeFan(other, animated: true)
        }
        let fan = fans[group] ?? makeFan(group)
        let shown = fanMembers(item)
        fan.open(group: appKit(item.rect), members: members(shown), side: item.first.side,
                 upward: item.first.group?.upward ?? true, below: panel)
        makeRoom(for: item, fan: shown.map(\.rect))
    }

    func closeFan(_ group: GroupKey, animated: Bool) {
        fanCloseTasks.removeValue(forKey: group)?.cancel()
        pourHolds[group] = nil
        dropLift(group)
        if isFanPinned(group) {
            pinnedFans[group.lane.display] = nil
            panels[.group(group)]?.setPinned(false)
        }
        guard fans[group]?.isOpen == true else { return }
        fans[group]?.collapse(animated: animated)
        clearRoom(on: group.lane.display)
    }

    /// The lane's other tabs make room for the open fan: pushed along the lane with the tab gap,
    /// or past the edge where the lane has no room left (`TabGroupFan.makeRoom`). A pinned
    /// window's tab never leaves its window: it stays, and the others make room around it.
    private func makeRoom(for item: LaneItem, fan: [ScreenRect]) {
        let others = items.filter { $0.laneKey == item.laneKey && $0.key != item.key && isShownHere($0) }
        guard let visible = model.displays.first(where: { $0.frame.contains(item.rect.center) })?.visibleFrame else { return }
        let room = TabGroupFan.makeRoom(fan: fan, group: item.rect, others: others.map(\.rect), anchored: others.map(carriesWindow),
                                        area: visible.minY...visible.maxY)
        var made = FanRoom()
        for (other, place) in zip(others, room) {
            guard let place else {
                made.aside.insert(other.key)
                continue
            }
            if place != other.rect { made.frames[other.key] = appKit(place) }
        }
        fanRooms[item.laneKey.display] = made
        slide()
    }

    /// The fan on `display` closed: the tabs that made room for it go back.
    private func clearRoom(on display: String) {
        guard let room = fanRooms.removeValue(forKey: display), !room.frames.isEmpty || !room.aside.isEmpty else { return }
        slide()
    }

    func closeAllFans(animated: Bool) {
        for group in fans.keys { closeFan(group, animated: animated) }
    }

    /// The group tab went: its fan goes with it.
    func removeFan(_ group: GroupKey) {
        closeFan(group, animated: false)
        pourHolds[group] = nil
        fans.removeValue(forKey: group)?.orderOut(nil)
    }

    /// After a refresh: fans of groups that went are removed; an open fan shows its members as
    /// they are now (no new slide), or closes when its tab is tucked or not shown here.
    func refreshFans() {
        for (group, fan) in fans {
            guard let item = item(for: group) else {
                removeFan(group)
                continue
            }
            // A drag that ended without a drop (its member's view went meanwhile), or whose member
            // left the group: the stand-in goes.
            if let lift = lifts[group], NSEvent.pressedMouseButtons & 1 == 0 || !item.tabs.contains(where: { $0.window == lift.window }) {
                dropLift(group)
            }
            guard fan.isOpen else { continue }
            if !shouldShow(item) || tucker.isTucked(group.lane) {
                closeFan(group, animated: true)
            } else {
                let shown = fanMembers(item)
                fan.update(group: appKit(item.rect), members: members(shown), side: item.first.side)
                makeRoom(for: item, fan: shown.map(\.rect))
            }
        }
        // A member's window went back while the mouse rests elsewhere: no move would tell.
        if fans.values.contains(where: \.isOpen) { watchFans(mouse: MouseLocation.topLeft) }
    }

    /// The mouse left an open fan: it closes after `TabGroupFan.closeDelay`; back on it, it stays.
    func watchFans(mouse point: ScreenPoint) {
        for (group, fan) in fans where fan.isOpen {
            if staysOpen(group, mouse: point) {
                fanCloseTasks.removeValue(forKey: group)?.cancel()
            } else if fanCloseTasks[group] == nil {
                fanCloseTasks[group] = Task { [weak self] in
                    try? await Task.sleep(for: .milliseconds(Int(TabGroupFan.closeDelay * 1000)))
                    guard let self, !Task.isCancelled else { return }
                    self.fanCloseTasks[group] = nil
                    if !self.staysOpen(group, mouse: MouseLocation.topLeft) { self.closeFan(group, animated: true) }
                }
            }
        }
    }

    /// Whether an open fan stays open: pinned by a click, the mouse is on the group tab or the
    /// fan, one of its windows is out, a member is being dragged out, or a picture is pouring
    /// into a member.
    private func staysOpen(_ group: GroupKey, mouse point: ScreenPoint) -> Bool {
        guard let item = item(for: group) else { return false }
        if isFanPinned(group) || lifts[group] != nil { return true }
        if let hold = pourHolds[group], hold > Date() { return true }
        return TabGroupFan.staysOpen(mouse: point, group: item.rect, fan: item.tabs.map(\.own)) || item.tabs.contains(where: \.isOut)
    }

    /// A picture pours (or is about to pour) into a member: its fan stays open until it has, so
    /// the picture never lands where no tab is. Its own pouring is at most a genie (0.25 s) after
    /// the one going back on that display (`TabTraffic`); 1.5 s covers both with room.
    static let pourHold: TimeInterval = 1.5

    /// Where a member's picture pours (`ShelfController.pourTarget`): its own tab while its fan
    /// is open (which then stays open for the pour), else the group tab. nil for a window of no group.
    func pourTarget(for id: CGWindowID, host: String?) -> ScreenRect? {
        guard let tab = tab(of: id, host: host), tab.group != nil, case let .group(group) = panelKey(of: tab) else { return nil }
        guard fans[group]?.isOpen == true else { return tab.tab }
        pourHolds[group] = Date().addingTimeInterval(Self.pourHold)
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(Int(Self.pourHold * 1000) + 50))
            guard let self else { return }
            if let hold = self.pourHolds[group], hold <= Date() { self.pourHolds[group] = nil }
            self.watchFans(mouse: MouseLocation.topLeft)
        }
        return tab.own
    }

    /// Where the mouse keeps a member's window out (`ShelfController.revealArea`): its own tab and
    /// the group tab while the fan is open; the group tab when it is closed. A tab of its own: itself.
    func revealArea(of tab: SideTab) -> ScreenRect {
        guard tab.group != nil, case let .group(group) = panelKey(of: tab) else { return tab.tab }
        return fans[group]?.isOpen == true ? tab.own.union(tab.tab) : tab.tab
    }

    private func makeFan(_ group: GroupKey) -> GroupFanPanel {
        let fan = GroupFanPanel(allSpaces: shelves.tabMode == .everywhere)
        fan.onReveal = { [weak self] tab in self?.tabHovered(tab) }
        fan.onClick = { [weak self] tab in self?.tabClicked(tab) }
        fan.menuProvider = { [weak self] tab in self?.memberMenu(tab) }
        fan.actionsProvider = { [weak self] tab in self?.memberActions(tab) ?? [] }
        fan.onLift = { [weak self] tab, frame in self?.lift(tab, from: frame, group: group) ?? false }
        fan.onDragTo = { [weak self] tab, origin in
            guard let lift = self?.lifts[group], lift.window == tab.window else { return }
            lift.ghost.setFrameOrigin(origin)
        }
        fan.onDrop = { [weak self] tab, torn in self?.dropMember(tab, tornOut: torn, group: group) }
        fans[group] = fan
        return fan
    }

    // MARK: Dragging a member out

    /// A stand-in tab (the member's look) that follows the mouse while a member is dragged. The
    /// lane owns it (`lifts`), so it goes whatever happens to the fan meanwhile (`dropLift`).
    private func lift(_ tab: SideTab, from frame: CGRect, group: GroupKey) -> Bool {
        dropLift(group)
        let ghost = SideTabPanel(allSpaces: shelves.tabMode == .everywhere)
        ghost.showTab(face(of: tab), side: tab.side, isMirror: tab.isMirror)
        ghost.ignoresMouseEvents = true
        ghost.setFrame(frame, display: false)
        ghost.orderFrontRegardless()
        lifts[group] = (tab.window, ghost)
        return true
    }

    /// A drag out of the fan is over without a drop that took its stand-in: the stand-in goes and
    /// the member shows in the fan again.
    func dropLift(_ group: GroupKey) {
        guard let lift = lifts.removeValue(forKey: group) else { return }
        lift.ghost.orderOut(nil)
        fans[group]?.setLifted(lift.window, false)
    }

    /// Let go: torn out (its window becomes a normal window), out of the fan in the lane (a tab
    /// of its own again; not from "More", which is the lane's own overflow), or back into the fan.
    private func dropMember(_ tab: SideTab, tornOut: Bool, group: GroupKey) {
        // The stand-in went already (the fan closed meanwhile): nothing to let go.
        guard let lift = lifts[group], lift.window == tab.window else { return }
        lifts[group] = nil
        let ghost = lift.ghost
        if tornOut {
            ghost.orderOut(nil)
            fans[group]?.setLifted(tab.window, false)
            shelves.tearOut(tab.window, to: MouseLocation.topLeft)
            return
        }
        let dropped = Coordinates.flipped(ScreenRect(ghost.frame), primaryHeight: model.primaryHeight)
        if group.id.canBeLeft, !group.mirror, let item = item(for: group),
           !TabGroupFan.staysOpen(mouse: dropped.center, group: item.rect, fan: item.tabs.map(\.own), margin: 0) {
            // Its stand-in becomes its tab once the layout made it (`refresh`), else it goes.
            ghosts.removeValue(forKey: tab.window)?.orderOut(nil)
            ghosts[tab.window] = ghost
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(1500))
                guard let self, self.ghosts[tab.window] === ghost else { return }
                self.ghosts[tab.window] = nil
                ghost.orderOut(nil)
            }
            shelves.dragOutOfTabGroup(tab.window, top: dropped.minY)
            return
        }
        ghost.glide(to: appKit(tab.own))
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(450))
            ghost.orderOut(nil)
            self?.fans[group]?.setLifted(tab.window, false)
        }
    }

    /// Stand-ins whose window has no tab any more go.
    func dropStaleGhosts() {
        let windows = Set(lastTabs.map(\.window))
        for (id, ghost) in ghosts where !windows.contains(id) {
            ghosts[id] = nil
            ghost.orderOut(nil)
        }
    }
}
