import AppKit
import CenterFrameCore

/// The drop after a move or resize (SPEC §4 "Drop", §6 "Join", §11 drop box): 60 ms after
/// mouse-up the window goes onto a shelf, stacks, docks to the zone lines, takes a zone's size
/// (F3 during the move), or keeps its new edges after a resize.
extension DragController {
    func mouseUp() {
        buttonDown = false
        let resizeStart = tracker.resizeStart
        let startFrame = dragStartFrame
        let wasMove = tracker.mouseUp() != nil
        let finalTarget = target
        let finalHit = hit
        let lastLive = liveFrame
        let fill = fillOnDrop
        let stackOnto = stackCandidate.flatMap { $0.armed ? $0.id : nil }
        // Released in the drop box against the very screen edge with macOS' edge tiling on: macOS
        // tiles the window at release, so let that settle before the window goes behind its tab.
        let tilingMayRun = finalTarget.map { macOSTilesAt(cursor, on: $0.display) } ?? false
        cancelStackCandidate()
        reset()
        shelves?.draggingWindow = nil
        if !wasMove, resizeStart == nil, finalHit == nil { bringBackCardToFront(at: downPoint) }
        if finalHit != nil, !wasMove, resizeStart == nil {
            Log.drag.debug("drop: nothing to do (no move or resize recognised)")
        }
        guard let finalHit, wasMove || resizeStart != nil else { return }
        Log.drag.debug("drop move: \(wasMove, privacy: .public) resize: \(resizeStart != nil, privacy: .public) fill: \(fill, privacy: .public) target: \(finalTarget.map { "\($0.rect)" } ?? "none", privacy: .public)")

        Task {
            // Let the window server finish its own drag first, or it can undo the placement.
            try? await Task.sleep(for: .milliseconds(60))
            // The setup assistant opened during the drag (SPEC §2): leave the window where it is.
            guard !model.isPausedForSetup else { return }
            let final = WindowServer.bounds(of: finalHit.id) ?? lastLive ?? finalHit.frame
            if let resizeStart {
                // A parked window keeps its place on the shelf with its new height, or leaves it.
                defer { if let after = WindowServer.bounds(of: finalHit.id) { shelves?.resized(finalHit.id, to: after) } }
                // Only when the lines were showing: not with ⌘ or Esc.
                guard finalTarget?.kind == .resize else { return }
                // Recompute from where the user actually let go; only edges that moved stick.
                guard let display = Displays.display(for: final, in: model.displays),
                      case let .success(layout)? = model.layout(for: display) else { return }
                let rect = Snapping.resizePlacement(start: resizeStart, current: final, zones: lines(layout, on: display)).alignedToPoints()
                guard !Snapping.matches(rect, final, tolerance: 0.5),
                      let window = await findWindow(finalHit, matching: final) else { return }
                // The user chose this size; a later drag-out keeps it.
                await worker.move(window, to: rect, within: display.visibleFrame, remember: false)
                return
            }
            // Held over a shelved window: stack with it (SPEC §6).
            if let stackOnto, wasMove, let shelves, shelves.isShelved(stackOnto) {
                guard let window = await findWindow(finalHit, matching: final) else { return }
                shelves.stack(window, id: finalHit.id, size: startFrame?.size ?? final.size, onto: stackOnto)
                return
            }
            guard var finalTarget else {
                // Dropped somewhere CenterFrame doesn't place it: it left any shelf it was on.
                shelves?.release(finalHit.id)
                return
            }
            // A drop with the mouse in a side zone parks the window on that zone's shelf (SPEC §6);
            // F3 during the drag does the same there.
            if let zone = finalTarget.zone, !zone.id.isFrame, finalTarget.kind == .keepSize || finalTarget.kind == .fill,
               let shelves {
                model.noteUsed(finalTarget.display)
                // The drop box on a MacBook that is not switched on takes the display in (in
                // memory only) before the window is parked, so the shelf is laid out there.
                if model.isTabsAdopted(finalTarget.display) || !model.isManaged(finalTarget.display) {
                    model.adoptForTabs(finalTarget.display)
                }
                if tilingMayRun { try? await Task.sleep(for: .seconds(TabsOnly.edgeTilingWait)) }
                // Right after the drop an app can take a while to list the window: look for up to
                // about a second, so a drop into the box never fails on a slow lookup.
                guard let window = await findWindow(finalHit, matching: final, attempts: 16) else {
                    Log.drag.notice("drop box: no Accessibility window for \(finalHit.id, privacy: .public); the window stays")
                    return
                }
                // The MacBook alone: a music app becomes its mini player, a real window beside the
                // lane (SPEC §10).
                if model.isTabsOnly(finalTarget.display), let miniPlayers = shelves.miniPlayers,
                   await miniPlayers.showBesideLane(window, id: finalHit.id, returnTo: startFrame, on: finalTarget.display) {
                    // Not a shelf window any more (it may have been one, out of its tab).
                    shelves.release(finalHit.id)
                    return
                }
                shelves.park(window, id: finalHit.id, size: startFrame?.size ?? final.size, in: zone, on: finalTarget.display,
                             asTab: finalTarget.asTab,
                             // macOS may be tiling it by now: its size while it was dragged.
                             shown: (tilingMayRun ? lastLive : nil)?.size ?? final.size)
                return
            }
            shelves?.release(finalHit.id)
            if finalTarget.kind == .keepSize, case let .success(layout)? = model.layout(for: finalTarget.display) {
                // Recompute from where the window really ended up, not where it was last seen.
                let rect = Snapping.dockPlacement(window: final, lines: lines(layout, on: finalTarget.display)).alignedToPoints()
                finalTarget = Target(display: finalTarget.display, zone: finalTarget.zone, rect: rect, kind: .keepSize)
            }
            if finalTarget.kind == .keepSize, Snapping.matches(finalTarget.rect, final, tolerance: 0.5) { return }
            guard let window = await findWindow(finalHit, matching: final) else {
                Log.drag.debug("drop: no Accessibility window for \(finalHit.id, privacy: .public)")
                return
            }
            model.noteUsed(finalTarget.display)
            switch finalTarget.kind {
            case .fill:
                await worker.snap(window, to: finalTarget.rect, within: finalTarget.display.visibleFrame)
            case .keepSize, .resize:
                await worker.move(window, to: finalTarget.rect, within: finalTarget.display.visibleFrame)
            }
        }
    }

    /// The Accessibility window for a dragged window. Right after mouse-up the app can take a
    /// moment to report it, so try a few times: 50 ms apart, 60 ms for longer waits (MACOS.md
    /// fact 12).
    func findWindow(_ hit: WindowServer.Hit, matching frame: ScreenRect, attempts: Int = 5) async -> WindowRef? {
        for attempt in 0..<attempts {
            if let window = await worker.window(pid: hit.pid, matching: frame, windowID: hit.id) { return window }
            if attempt < attempts - 1 { try? await Task.sleep(for: .milliseconds(attempt < 4 ? 50 : 60)) }
        }
        return nil
    }
}
