import AppKit
import CenterFrameCore

/// What a drop would do while the window is still moving, and the lines that show it (SPEC §4
/// "Lines"); on the MacBook the drop box (SPEC §11). Only the cursor decides the zone.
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

    /// The MacBook's drop box (SPEC §11): shown while a window is moved with the cursor anywhere on
    /// a display where it applies (maintainer, 2026-11-05: "when you drag a window at all"); highlighted
    /// while the cursor is in it.
    func syncDropBox() {
        guard tracker.isMoving, !modifiers.contains(.command), !modifiers.contains(.option),
              let display = Displays.display(at: cursor, in: model.displays), dropBoxApplies(display) else {
            dropBox.hide()
            return
        }
        dropBox.show(on: display, primaryHeight: model.primaryHeight, highlighted: TabsOnly.isOverDropBox(cursor, display: display))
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
        let inDropBox = dropBoxApplies(display) && TabsOnly.isOverDropBox(cursor, display: display)
        if modifiers.contains(.option)
            || (!inDropBox && macOSTilesAt(cursor, on: display)) {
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

        // Only the mouse decides: the zone under the cursor, never where the window is.
        let zone = Snapping.zone(at: cursor, in: layout.zones)
        if let zone, fillOnDrop {
            // F3 during the move: the window takes the zone's size.
            target = Target(display: display, zone: zone, rect: zone.rect, kind: .fill)
        } else {
            // Keep size and place; only edges close to a zone line dock to it.
            let docked = Snapping.dockPlacement(window: live, lines: layout.zones).alignedToPoints()
            target = Target(display: display, zone: zone, rect: docked, kind: .keepSize)
        }
        // The tab band in the middle of a side zone: let go there, the window becomes a tab.
        let bands = shelves?.bands(on: display) ?? [:]
        let hotSide = zone.flatMap { ShelfSide(zone: $0.id) }
        let hot = hotSide.flatMap { bands[$0] }?.contains(cursor) ?? false
        target?.asTab = hot
        let overlayBands = bands.map { side, rect in
            OverlayController.Band(rect: rect, lane: TabLane.lane(strip: rect, side: side, display: display.visibleFrame),
                                   hot: side == hotSide && hot)
        }.sorted { $0.rect.minX < $1.rect.minX } // fixed order: each band keeps its view
        show(display: display, zones: layout.zones, highlighted: zone?.id, bands: overlayBands, bandHot: hot)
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
        let rect = Snapping.resizePlacement(start: start, current: live, zones: layout.zones).alignedToPoints()
        target = Target(display: display, zone: nil, rect: rect, kind: .resize)
        // Show which line the edge will stick to on release: that zone is drawn stronger.
        let snapZone = Snapping.resizeTargetZone(start: start, current: live, zones: layout.zones)
        show(display: display, zones: layout.zones, highlighted: snapZone?.id)
    }

    /// Draws only when something visible changed.
    func show(display: DisplayInfo, zones: [Zone], highlighted: ZoneID?, bands: [OverlayController.Band] = [], bandHot: Bool = false) {
        let state = OverlayState(displayKey: display.identity.key, highlighted: highlighted, bandHot: bandHot)
        guard state != shown else { return }
        shown = state
        overlay.show(display: display, zones: zones, highlighted: highlighted, bands: bands)
    }

    func clearTarget() {
        target = nil
        guard shown != nil else { return }
        shown = nil
        overlay.hide()
    }
}
