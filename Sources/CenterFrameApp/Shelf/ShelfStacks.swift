import AppKit
import CenterFrameCore

/// Stacks on a shelf (SPEC §6 "Stacks"): a window held over a shelf window's title band joins its
/// slot as the front card; cards cascade 44 pt. Activating a back card (a click on its band,
/// ⌘Tab, a click inside it) brings it to the front once the click is over.
extension ShelfController {
    /// A window dropped onto a shelved window joins its slot as the front card.
    func stack(_ window: WindowRef, id: CGWindowID, size: ScreenSize, onto target: CGWindowID) {
        let previous = book.shelf(of: id)
        guard let key = book.stack(ShelfMember(window: id, pid: window.pid, size: size), onto: target) else { return }
        if shelved[id] == nil { shelved[id] = ShelvedWindow() }
        // Stacked by the user: it stands in the column now, no longer behind a tab by a drop or a carry,
        // and nothing of it is out of a tab.
        shelved[id]?.asTab = false
        shelved[id]?.carriedFrom = nil
        if let previous { endReveal(previous, id) }
        strips[key, default: StripState()].anchor = id
        strips[key, default: StripState()].newcomer = id
        windows.watch(window, id: id)
        setHover(nil)
        Log.shelf.debug("stack window \(id, privacy: .public) onto \(target, privacy: .public)")
        scheduleLayout(key)
        if let previous, previous != key { scheduleLayout(previous) }
    }

    /// One card of a stack (a slot with more than one window).
    struct StackCard {
        let window: CGWindowID
        /// The card's frame as laid out.
        let frame: ScreenRect
        let isFront: Bool
    }

    /// Every card of every stack, from the last layouts (back cards first per stack).
    func stackCards() -> [StackCard] {
        strips.flatMap { key, strip -> [StackCard] in
            (strip.laidOut ?? []).flatMap { slot -> [StackCard] in
                guard slot.count > 1 else { return [] }
                return slot.enumerated().compactMap { index, card -> StackCard? in
                    guard !card.placement.isBehindTab, !ledger.isHidden(card.window),
                          book.shelf(of: card.window) == key else { return nil }
                    return StackCard(window: card.window, frame: card.placement.frame, isFront: index == slot.count - 1)
                }
            }
        }
    }

    /// A click on a back card's title band: it comes to the front of its stack.
    func bringToFrontOfStack(_ id: CGWindowID) {
        guard let key = book.bringToFront(id) else { return }
        Log.shelf.debug("stack: window \(id, privacy: .public) to the front")
        scheduleLayout(key)
        // Cards of different apps: only activating its app puts it in front of the others. A
        // moment later, so the layout (started just now) raises the other cards first.
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            self?.activate(id)
        }
    }

    /// The shelved window (a front card in the column, not behind a tab) under `point` that a
    /// dragged window would stack onto.
    func stackTarget(at point: ScreenPoint, excluding dragged: CGWindowID) -> CGWindowID? {
        for (key, strip) in strips {
            // Tabs only: the windows are hidden behind tabs, there is nothing to drop onto.
            guard !isTabsOnly(key), let laidOut = strip.laidOut,
                  let found = ShelfStrip.hitTest(point, in: laidOut.map { $0.map(\.placement) }),
                  !laidOut[found.slot][found.card].placement.isBehindTab else { continue }
            let ids = laidOut[found.slot].map(\.window)
            let id = ids[ids.count - 1]   // the slot's front card stands for the stack
            return id == dragged || ids.contains(dragged) ? nil : id
        }
        return nil
    }

    /// Drag-and-hold stacking feedback (and nothing else): the target gets an outline.
    func setHover(_ new: (key: ShelfKey, window: CGWindowID)?) {
        guard new?.key != hover?.key || new?.window != hover?.window else { return }
        hover = new
        if let new, let found = placement(of: new.window) {
            strips[new.key, default: StripState()].anchor = new.window
            animator?.showHighlight(found.placement.frame)
        } else {
            animator?.hideHighlight()
        }
    }

    /// An app was activated or changed its focused window. When that window is a back card, it
    /// comes to the front of its stack once the click is over (a press may start a drag out).
    func focusMayHaveChanged() {
        guard !book.shelves.isEmpty else { return }
        focusCheck?.cancel()
        focusCheck = Task { [weak self] in
            // The button held (at most 15 s), then a little longer than the drop's own delay
            // (60 ms after mouse-up, SPEC §4), so a drag out of the stack is decided first.
            var waited = 0
            while NSEvent.pressedMouseButtons != 0, waited < 300 {
                try? await Task.sleep(for: .milliseconds(50))
                waited += 1
            }
            try? await Task.sleep(for: .milliseconds(80))
            guard !Task.isCancelled else { return }
            await self?.shuffleFocused(retries: 3)
        }
    }

    private func shuffleFocused(retries: Int) async {
        guard draggingWindow == nil, NSEvent.pressedMouseButtons == 0, !isFocusMode, !model.isPausedForSetup else { return }
        // A layout is moving and raising cards (which changes focus inside an app): look again
        // once it is done; by then the focused window is the real one.
        if isLayingOut {
            guard retries > 0 else { return }
            try? await Task.sleep(for: .milliseconds(250))
            await shuffleFocused(retries: retries - 1)
            return
        }
        let frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        guard let pid = frontPID, pid != ProcessInfo.processInfo.processIdentifier,
              let hit = await worker.focusedWindow(frontPID: pid),
              let id = hit.window.windowID ?? WindowServer.windowID(pid: hit.window.pid, frame: hit.frame),
              let key = book.shelf(of: id), draggingWindow == nil, !isLayingOut else { return }
        // A click just makes it the active window (SPEC §6 "Click"): nothing moves for that.
        guard Date().timeIntervalSince(lastShuffle) > 0.3 else { return }
        // Still where the shelf put it: a card on its way out (dragged, sent by a command) is
        // not shuffled; its own rules decide.
        guard let bounds = WindowServer.bounds(of: id), let placed = shelved[id]?.placed,
              Snapping.matches(bounds, placed, tolerance: 4) else { return }
        guard book.bringToFront(id) != nil else { return }
        lastShuffle = Date()
        Log.shelf.debug("shuffle: window \(id, privacy: .public) to the front of \(String(describing: key.side), privacy: .public)")
        scheduleLayout(key)
    }
}
