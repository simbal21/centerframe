import AppKit
import CenterFrameCore

/// Where a tab panel belongs (SPEC §7): its place in the lane, past the edge while its lane is
/// tucked (or faded in place where another display lies beyond), out of the way of a tab being
/// dragged; and the slide there.
extension TabLaneController {
    static func isNear(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) < 1 && abs(a.minY - b.minY) < 1 && abs(a.width - b.width) < 1 && abs(a.height - b.height) < 1
    }

    /// How this tab tucks: past its display's edge, or a fade in place where another display lies
    /// beyond that edge (the tab would show up there).
    func tuckPlan(for item: LaneItem) -> TabAutoHide.Tuck? {
        guard let display = model.displays.first(where: { $0.frame.contains(item.rect.center) })?.frame else { return nil }
        let others = model.displays.map(\.frame).filter { $0 != display }
        return TabAutoHide.tuck(for: item.rect, side: item.first.side, display: display, otherDisplays: others)
    }

    /// Where a tab's panel belongs now (AppKit coordinates): its rest frame, out of the way of a
    /// neighbour being dragged, or of an open fan.
    func targetFrame(for item: LaneItem) -> CGRect {
        dragFrames[item.key] ?? fanRooms.values.lazy.compactMap { $0.frames[item.key] }.first ?? restFrame(for: item)
    }

    /// Its place; entirely past the edge while tucked or stepped aside for an open fan (a fading
    /// tab stays in place).
    func restFrame(for item: LaneItem) -> CGRect {
        var rect = item.rect
        if isAway(item), case let .slideOut(past)? = tuckPlan(for: item) { rect = past }
        return appKit(rect)
    }

    /// Tucked with its lane, or stepped aside for an open fan.
    func isAway(_ item: LaneItem) -> Bool {
        tucker.isTucked(item.laneKey) || fanRooms.values.contains { $0.aside.contains(item.key) }
    }

    func appKit(_ rect: ScreenRect) -> CGRect {
        Coordinates.flipped(rect, primaryHeight: model.primaryHeight).cgRect
    }

    /// Whether the panel should be invisible now: tucked or stepped aside, beside another display.
    func shouldFade(_ item: LaneItem) -> Bool {
        isAway(item) && tuckPlan(for: item) == .fadeInPlace
    }

    /// Where a new tab starts before it slides in: past the edge, unless that is where another
    /// display is (it then simply fades in).
    func entryFrame(for item: LaneItem) -> CGRect? {
        guard case let .slideOut(past)? = tuckPlan(for: item) else { return nil }
        return appKit(past)
    }

    /// Slides every panel to where it belongs now (tucked, called back). A lane that tucks (or
    /// steps aside for a window move) closes its open fans first.
    func slide() {
        for (group, fan) in fans where fan.isOpen && tucker.isTucked(group.lane) { closeFan(group, animated: true) }
        for item in items {
            panels[item.key]?.setTuck(fade: shouldFade(item), animated: true)
        }
        let moves = items.compactMap { item -> (SideTabPanel, CGRect)? in
            guard let panel = panels[item.key] else { return nil }
            let frame = targetFrame(for: item)
            guard targets[item.key] != frame else { return nil }
            targets[item.key] = frame
            return (panel, frame)
        }
        for (panel, frame) in moves where !panel.isDragging { panel.glide(to: frame) }
        onMouseNeedChanged?()
    }
}
