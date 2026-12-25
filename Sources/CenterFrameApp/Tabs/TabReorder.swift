import AppKit
import CenterFrameCore

/// A tab being dragged up or down: the neighbours' places while they slide out of its way, the
/// plan the drop will carry out, and the tab it is held over to make a group.
struct TabDragSession {
    let lane: ShelfKey
    let dragged: TabLaneController.PanelKey
    let units: [TabLaneController.LaneItem]
    let rests: [ScreenRect]
    let index: Int
    var plan: TabDrag.Plan
    /// Held over the middle of another tab (index into `units`): since where, and the timer.
    var hold: (target: Int, anchor: ScreenPoint, task: Task<Void, Never>)?
    /// The tab the drop makes a group with (held still there for `TabGroupDrop.holdDelay`).
    var armed: Int?
}

/// A pinned tab being dragged: its window and the lane's other pinned windows as they stood
/// when the drag began, and the lane's tabs (they make room as the pinned ones move).
struct PinnedDragSession {
    let window: CGWindowID
    let key: ShelfKey
    let pins: [CGWindowID: PinnedOut]
    let starts: [CGWindowID: ScreenRect]
    let units: [TabLaneController.LaneItem]
}

/// Reordering and grouping by drag (SPEC §7): a tab (or a whole group tab) dragged up or down
/// makes its neighbours slide out of the way and the drop keeps the new order. A window's tab
/// held still over the middle of another tab for 0.5 s arms it (like folders on the iPhone; the
/// order stays as it is meanwhile); let go there, the two make a group, or it joins that group.
extension TabLaneController {
    /// The tabs of a native lane shown on this desktop, top-down (a group tab is one).
    func units(inLane lane: ShelfKey) -> [LaneItem] {
        items.filter { $0.laneKey == lane && !$0.first.isMirror && isShownHere($0) }.sorted { $0.rect.minY < $1.rect.minY }
    }

    /// Whether `target` can take a window's tab into a group: a window's tab of the lane, or a
    /// group the user made (not "More", which is automatic).
    private func takesMembers(_ target: LaneItem) -> Bool {
        switch target.key {
        case .tab: return !target.first.isMirror
        case let .group(group): if case .user = group.id { return !group.mirror } else { return false }
        }
    }

    func dragMoved(_ item: LaneItem, frame: CGRect) {
        let key = item.key
        // A pinned tab carries its window along (SPEC §7 "Pinned"); it does not reorder or group.
        if carriesWindow(item) {
            pinnedDragMoved(item, frame: frame)
            return
        }
        // Its pin ended during the drag (⌘H, no room any more): the carry is over, the windows
        // land where they were heading, and the rest of the drag reorders.
        endPinnedDrag()
        if drag?.dragged != key {
            let all = units(inLane: item.laneKey)
            guard let index = all.firstIndex(where: { $0.key == key }) else { return }
            let rests = all.map(\.rect)
            // A group tab moves as one: its fan closes first.
            if let group = item.group { closeFan(group, animated: true) }
            drag = TabDragSession(lane: item.laneKey, dragged: key, units: all, rests: rests, index: index,
                                  plan: TabDrag.reorder(rests: rests, dragged: index, draggedMidY: rests[index].midY))
        }
        guard var session = drag else { return }
        let midY = Coordinates.flipped(ScreenRect(frame), primaryHeight: model.primaryHeight).midY
        // Held over the middle of another tab: the order stays as it is (the target does not
        // slide away), and after the hold the target is armed.
        let shown = session.rests.indices.map { index in
            ScreenRect(x: session.rests[index].minX, y: session.plan.tops[index], width: session.rests[index].width,
                       height: session.rests[index].height)
        }
        let groupable = item.group == nil && !item.first.isMirror
        let target = groupable ? TabGroupDrop.target(shown: shown, dragged: session.index, centerY: midY,
                                                     allowed: { self.takesMembers(session.units[$0]) }) : nil
        hold(&session, over: target)
        if target == nil {
            session.plan = TabDrag.reorder(rests: session.rests, dragged: session.index, draggedMidY: midY)
        }
        drag = session
        for (offset, unit) in session.units.enumerated() where offset != session.index {
            let delta = session.plan.tops[offset] - session.rests[offset].minY
            guard let panel = panels[unit.key] else { continue }
            var goal = restFrame(for: unit)
            goal.origin.y -= delta   // AppKit: down is minus
            guard dragFrames[unit.key] != goal else { continue }
            dragFrames[unit.key] = goal
            targets[unit.key] = goal
            panel.glide(to: goal)
        }
    }

    /// Starts, keeps or ends the hold over a target; a hold that stays still arms it.
    private func hold(_ session: inout TabDragSession, over target: Int?) {
        let mouse = MouseLocation.topLeft
        if let hold = session.hold, hold.target == target {
            // Moved on the target before it was armed: the hold starts again from here.
            guard session.armed == nil, !TabGroupDrop.isHeldStill(mouse, since: hold.anchor) else { return }
        }
        session.hold?.task.cancel()
        session.hold = nil
        if let armed = session.armed, armed != target {
            panels[session.units[armed].key]?.setArmed(false)
            session.armed = nil
        }
        guard let target, session.armed == nil else { return }
        let dragged = session.dragged
        let task = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(Int(TabGroupDrop.holdDelay * 1000)))
            guard let self, !Task.isCancelled, var now = self.drag, now.dragged == dragged, now.hold?.target == target else { return }
            now.armed = target
            self.drag = now
            self.panels[now.units[target].key]?.setArmed(true)
            Motion.haptic()
        }
        session.hold = (target, mouse, task)
    }

    func dragDropped(_ item: LaneItem, panel: SideTabPanel) {
        if let session = pinnedDrag, session.window == item.first.window, carriesWindow(item) {
            pinnedDragDropped(session, item: item, panel: panel)
            return
        }
        // A pinned drag whose pin ended meanwhile, or of another tab: over, never reused.
        endPinnedDrag()
        guard let session = drag, session.dragged == item.key else {
            endDrag(of: item, panel: panel)
            return
        }
        // Armed: the two make a group (or the tab joins the target's group).
        if let armed = session.armed {
            let target = session.units[armed]
            Log.tabs.notice("window \(item.first.window, privacy: .public) dropped onto \(Self.describe(target.key), privacy: .public)")
            guard shelves.joinTabGroup(item.first.window, onto: target.first.window) else {
                endDrag(of: item, panel: panel)
                return
            }
            // It goes into the target; the layout then makes the group tab.
            if let goal = panels[target.key]?.frame { panel.glide(to: goal) }
            endDrag(of: item, panel: nil)
            return
        }
        // It settles into its slot at once; the shelf then lays the tabs out again in the new order.
        var settled = Coordinates.flipped(ScreenRect(restFrame(for: item)), primaryHeight: model.primaryHeight)
        settled.origin.y = session.plan.tops[session.index]
        guard session.plan.changed else {
            endDrag(of: item, panel: panel)
            return
        }
        let slot = appKit(settled)
        targets[item.key] = slot
        panel.glide(to: slot)
        var order: [CGWindowID: Double] = [:]
        for (offset, unit) in session.units.enumerated() {
            for (position, member) in unit.tabs.enumerated() {
                order[member.window] = ShelfStrip.orderValue(top: session.plan.tops[offset], index: position)
            }
        }
        clearDrag()
        shelves.setTabOrder(order)
    }

    private func clearDrag() {
        if let session = drag {
            session.hold?.task.cancel()
            if let armed = session.armed { panels[session.units[armed].key]?.setArmed(false) }
        }
        drag = nil
        dragFrames = [:]
    }

    /// The one way a tab drag ends (dropped, grouped, or torn out): the session is cleared and
    /// every tab of its lane glides to its rest frame (the dragged one too, unless `panel` is nil:
    /// a tear-out lets the window go, a drop onto a tab lets it go into the group).
    func endDrag(of item: LaneItem, panel: SideTabPanel?) {
        let units = drag?.units ?? pinnedDrag?.units ?? []
        // A pinned tab's drag that ends this way: its windows land where they were heading (a
        // torn-out window was let go already, `PinnedCarry.cancel`).
        endPinnedDrag()
        clearDrag()
        for unit in units {
            if unit.key == item.key && panel == nil { continue }
            guard let unitPanel = panels[unit.key] else { continue }
            let goal = restFrame(for: unit)
            targets[unit.key] = goal
            unitPanel.glide(to: goal)
        }
        if let panel, panel.frame != restFrame(for: item) {
            let goal = restFrame(for: item)
            targets[item.key] = goal
            panel.glide(to: goal)
        }
    }

    // MARK: A pinned tab carries its window

    /// A pinned tab's drag ends without its own drop: every window it carried lands where it was
    /// heading, and the session goes, so no later drag starts from it.
    func endPinnedDrag() {
        guard pinnedDrag != nil else { return }
        pinnedDrag = nil
        carry.finish([:])
    }

    /// A pinned window's own tab in its own lane: dragging it carries the window.
    func carriesWindow(_ item: LaneItem) -> Bool {
        item.group == nil && item.first.isPinned && !item.first.isMirror
    }

    /// The pinned tab moved: its window is wished centred on it; the shelf says where it and the
    /// lane's other pinned windows stand then (pushed along, held at the edge), and every tab of
    /// the lane glides to where it stands with them.
    private func pinnedDragMoved(_ item: LaneItem, frame: CGRect) {
        let id = item.first.window, key = item.first.key
        if pinnedDrag?.window != id {
            endPinnedDrag()
            let pins = shelves.ownPins(key)
            guard let top = pins[id]?.top, let start = shelves.pinnedDragPreview(key, dragged: id, top: top, start: pins) else { return }
            // Where each really stands (its app may keep it larger than asked), else where the lane has it.
            var starts = start.outs
            for (window, out) in start.outs { starts[window] = shelves.outFrame(of: window) ?? out }
            pinnedDrag = PinnedDragSession(window: id, key: key, pins: pins, starts: starts, units: units(inLane: item.laneKey))
        }
        guard let session = pinnedDrag, let height = session.starts[id]?.height else { return }
        let tab = Coordinates.flipped(ScreenRect(frame), primaryHeight: model.primaryHeight)
        guard let preview = shelves.pinnedDragPreview(key, dragged: id, top: tab.midY - height / 2, start: session.pins) else { return }
        carry.follow(key, dragged: id, targets: preview.outs, starts: session.starts)
        for unit in session.units where unit.key != item.key && !isAway(unit) {
            guard let rect = preview.tabs[unit.first.window], let panel = panels[unit.key] else { continue }
            let goal = appKit(rect)
            guard dragFrames[unit.key] != goal else { continue }
            dragFrames[unit.key] = goal
            targets[unit.key] = goal
            panel.glide(to: goal)
        }
    }

    /// Let go: every pinned window lands where the drag put it (the dragged one stays at the edge
    /// it was held at, it never springs back), the tabs glide to their places beside them.
    private func pinnedDragDropped(_ session: PinnedDragSession, item: LaneItem, panel: SideTabPanel) {
        let id = session.window
        let tab = Coordinates.flipped(ScreenRect(panel.frame), primaryHeight: model.primaryHeight)
        let height = session.starts[id]?.height ?? item.first.out.height
        let preview = shelves.pinnedDragPreview(session.key, dragged: id, top: tab.midY - height / 2, start: session.pins)
        pinnedDrag = nil
        clearDrag()
        guard let preview else {
            // No layout keeps every pin (the usable area shrank meanwhile): the carry still ends,
            // so no window waits in the corner behind a frozen picture.
            carry.finish([:])
            endDrag(of: item, panel: panel)
            return
        }
        Log.tabs.notice("window \(id, privacy: .public) dragged by its pinned tab to \(String(describing: preview.outs[id]), privacy: .public)")
        shelves.setPinnedTops(session.key, preview.outs.mapValues(\.minY), dragged: id)
        carry.finish(preview.outs)
        for unit in session.units {
            guard let rect = preview.tabs[unit.first.window], let unitPanel = panels[unit.key] else { continue }
            let goal = isAway(unit) ? restFrame(for: unit) : appKit(rect)
            targets[unit.key] = goal
            unitPanel.glide(to: goal)
        }
    }

    /// How far a pinned tab may be dragged (its panel's origin, AppKit `y`): as far as its window
    /// can go with the other pinned windows pushed along, inside the usable area. Past that it
    /// gives a little like a rubber band and stays at the limit when let go. nil for any other tab.
    func travel(for item: LaneItem) -> ClosedRange<Double>? {
        guard carriesWindow(item) else { return nil }
        let key = item.first.key, id = item.first.window
        let pins = shelves.ownPins(key)
        guard pins[id] != nil,
              let low = shelves.pinnedDragPreview(key, dragged: id, top: -1_000_000, start: pins)?.tabs[id],
              let high = shelves.pinnedDragPreview(key, dragged: id, top: 1_000_000, start: pins)?.tabs[id] else { return nil }
        let flip = model.primaryHeight - item.rect.height
        return min(flip - high.minY, flip - low.minY)...max(flip - high.minY, flip - low.minY)
    }
}
