import AppKit
import CenterFrameCore

/// What a drop would do while the window is still moving, and the lines that show it (SPEC §4
/// "Lines"), and the drop boxes for tabs (SPEC §4, §11). Only the cursor decides the zone.
extension DragController {
    func updateTarget() {
        updateTargetCore()
        syncDropBox()
        reportWindowMove(tracker.isMoving)
    }

    /// Tells the tab lanes whether a window is being moved (they step aside meanwhile,
    /// `TabTucker.windowMoving`, which acts only on a change). A resize is not a move: the tabs stay.
    func reportWindowMove(_ moving: Bool) {
        onWindowMove?(moving)
    }

    /// Where the MacBook's drop box applies (SPEC §11): the built-in display when it is "tabs only",
    /// and also when it is not switched on at all (the box then takes the display in for as long
    /// as it holds a tab, `AppModel.adoptForTabs`) and windows can wait out of sight there.
    func dropBoxApplies(_ display: DisplayInfo) -> Bool {
        (model.isTabsOnly(display) || (display.isBuiltIn && !model.isManaged(display)))
            && shelves?.canHideTabs(on: display) == true
    }

    /// The sides of `display` with a drop box now: the left on the MacBook (`dropBoxApplies`), each
    /// side with a shelf on a monitor (maintainer, 2026-12-28: tabs on the monitor as on the MacBook).
    func dropBoxSides(on display: DisplayInfo) -> [ShelfSide] {
        dropBoxApplies(display) ? [.left] : shelves?.dropBoxSides(on: display) ?? []
    }

    /// The side whose drop box the cursor is in.
    func dropBoxUnderCursor(on display: DisplayInfo) -> ShelfSide? {
        dropBoxSides(on: display).first { TabsOnly.isOverDropBox(cursor, display: display, side: $0) }
    }

    /// The drop boxes (SPEC §4, §11): shown while a window is moved with the cursor anywhere on
    /// a display where they apply (maintainer, 2026-11-05: "when you drag a window at all"); highlighted
    /// while the cursor is in one.
    func syncDropBox() {
        guard tracker.isMoving, !modifiers.contains(.command), !modifiers.contains(.option),
              let display = Displays.display(at: cursor, in: model.displays) else {
            hideDropBoxes()
            return
        }
        let sides = dropBoxSides(on: display), hot = dropBoxUnderCursor(on: display)
        for (side, box) in dropBoxes {
            if sides.contains(side) {
                box.show(on: display, primaryHeight: model.primaryHeight, highlighted: side == hot)
            } else {
                box.hide()
            }
        }
    }

    func hideDropBoxes() {
        for box in dropBoxes.values { box.hide() }
    }

    /// A move on a "tabs only" display: released in the drop box the window becomes a tab;
    /// elsewhere it is a free move (no lines, no sticking; SPEC §11).
    private func updateTabsOnlyTarget(on display: DisplayInfo, zone: Zone?) {
        guard let zone, dropBoxApplies(display), TabsOnly.isOverDropBox(cursor, display: display) else {
            clearTarget()
            return
        }
        target = Target(display: display, zone: zone, rect: zone.rect, kind: .keepSize)
        if shown != nil {
            shown = nil
            overlay.hide()
        }
    }

    private func updateTargetCore() {
        // ⌘ held: a free drag or resize, CenterFrame stays out of it entirely.
        if modifiers.contains(.command) {
            clearTarget()
            return
        }
        if tracker.resizeStart != nil {
            updateResizeTarget()
            return
        }
        guard tracker.isMoving, let live = liveFrame,
              let display = Displays.display(at: cursor, in: model.displays) else {
            clearTarget()
            return
        }
        // macOS's own tiling has these: ⌥ while dragging, and the very edge of the screen when its
        // edge tiling is on. CenterFrame steps aside instead of fighting over the window.
        // The drop box reaches to the very screen edge, where macOS' edge tiling also acts; the box
        // wins there (the user is clearly aiming at it). Only the settle time after the drop
        // differs (see `mouseUp`).
        let boxSide = dropBoxUnderCursor(on: display)
        if modifiers.contains(.option)
            || (boxSide == nil && macOSTilesAt(cursor, on: display)) {
            clearTarget()
            return
        }
        if model.isTabsOnly(display) || dropBoxApplies(display) {
            // The strip zone is a fixed rectangle (`TabsOnly`), so a display that is not switched on
            // (no layout) has one too.
            let zone = model.layout(for: display).flatMap { result -> Zone? in
                if case let .success(layout) = result { return layout.zone(.left) }
                return nil
            } ?? Zone(id: .left, rect: TabsOnly.strip(display: display).alignedToPoints())
            updateTabsOnlyTarget(on: display, zone: zone)
            return
        }
        // Not a managed monitor (or no layout now): a free move.
        guard case let .success(layout)? = model.layout(for: display) else {
            clearTarget()
            return
        }

        // In a drop box: let go there, the window becomes a tab of that side.
        if let boxSide, let zone = layout.zone(boxSide.zone) {
            target = Target(display: display, zone: zone, rect: zone.rect, kind: .keepSize, asTab: true)
            show(display: display, zones: layout.zones, highlighted: nil)
            return
        }
        // Only the mouse decides: the zone under the cursor, never where the window is.
        let zone = Snapping.zone(at: cursor, in: layout.zones)
        if let zone, fillOnDrop {
            // F3 during the move: the window takes the zone's size.
            target = Target(display: display, zone: zone, rect: zone.rect, kind: .fill)
        } else {
            // Keep size and place; only edges close to a zone line dock to it.
            let docked = Snapping.dockPlacement(window: live, lines: lines(layout, on: display)).alignedToPoints()
            target = Target(display: display, zone: zone, rect: docked, kind: .keepSize)
        }
        show(display: display, zones: layout.zones, highlighted: zone?.id)
    }

    /// While a window is resized on a managed monitor: show the lines, and where the moved
    /// edges will stick.
    private func updateResizeTarget() {
        guard let start = tracker.resizeStart, let live = liveFrame,
              let display = Displays.display(for: live, in: model.displays), !model.isTabsOnly(display),
              case let .success(layout)? = model.layout(for: display) else {
            clearTarget()
            return
        }
        let lines = lines(layout, on: display)
        let rect = Snapping.resizePlacement(start: start, current: live, zones: lines).alignedToPoints()
        target = Target(display: display, zone: nil, rect: rect, kind: .resize)
        // Show which line the edge will stick to on release: that zone is drawn stronger.
        let snapZone = Snapping.resizeTargetZone(start: start, current: live, zones: lines)
        show(display: display, zones: layout.zones, highlighted: snapZone?.id)
    }

    /// The lines edges stick to: the zones as they are drawn (a shelf beside its tab lane).
    func lines(_ layout: LayoutResult, on display: DisplayInfo) -> [Zone] {
        shelves?.outlined(layout.zones, on: display) ?? layout.zones
    }

    /// Draws only when something visible changed.
    func show(display: DisplayInfo, zones: [Zone], highlighted: ZoneID?) {
        let state = OverlayState(displayKey: display.identity.key, highlighted: highlighted)
        guard state != shown else { return }
        shown = state
        overlay.show(display: display, zones: zones, highlighted: highlighted)
    }

    func clearTarget() {
        target = nil
        guard shown != nil else { return }
        shown = nil
        overlay.hide()
    }
}
