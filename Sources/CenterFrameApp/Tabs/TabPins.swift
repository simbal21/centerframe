import AppKit
import CenterFrameCore

/// Windows pinned out of their tabs (SPEC §7 "Pinned"; maintainer, 2026-11-05: "several tabs
/// open at once … if there is room"). Several per lane, one below the other at their
/// sizes, each tab centred on its window (`PinnedStack`, laid out by `ShelfStrip.layout`). A pin
/// is refused when its window does not fit beside the pinned ones (the tab wobbles); a hover
/// comes out only in a gap between them. Lanes and displays never touch each other's pins.
/// A pinned window counts as behind its tab for the record and the watchdog like any (D7).
extension ShelfController {
    /// A click on a tab: its window comes out (or stays out) pinned, until its tab is clicked
    /// again, whatever the mouse does. Returns false when there is no room for it (nothing changes).
    @discardableResult
    func pin(_ key: ShelfKey, _ window: CGWindowID, host: String?) -> Bool {
        guard book.shelf(of: window) == key else { return false }
        if isPinned(key, window) { return true }
        let foreign = host == key.display ? nil : host
        guard let top = roomForPin(key, window, host: foreign) else {
            Log.tabs.notice("window \(window, privacy: .public) not pinned: no room beside the pinned windows")
            return false
        }
        let now = ProcessInfo.processInfo.systemUptime
        if strips[key]?.reveal?.window == window {
            // Out on hover already: it stays exactly where it is.
            strips[key]?.reveal = nil
        } else {
            traffic.finished(window)
            shelved[window]?.lastOut = now
            if let old = strips[key]?.reveal {
                traffic.startsClosing(old.window, on: old.host ?? key.display, now: now, hurried: true)
                focusReturn.handOver(from: old.window, to: window)
                strips[key]?.reveal = nil
            }
        }
        endHovers(on: foreign ?? key.display, except: key, for: window)
        pinAges += 1
        strips[key, default: StripState()].pins[window] = PinnedOut(host: foreign, top: top, age: pinAges)
        if foreign == nil { strips[key]?.pinAnchor = window }
        Log.tabs.notice("window \(window, privacy: .public) pinned out (\(self.strips[key]?.pins.count ?? 0, privacy: .public) pinned in its lane)")
        // The tab shows it at once, also when the window was out already.
        onChange?()
        scheduleLayout(key)
        return true
    }

    /// The pinned tab clicked again: its window goes back into its tab, and the app that had the
    /// keyboard before it came out gets it back (as after ⌘H), even though it was clicked. The
    /// other pinned windows stay where they are.
    func putPinnedAway(_ key: ShelfKey, _ window: CGWindowID) {
        guard let pin = strips[key]?.pins[window] else { return }
        Log.tabs.notice("window \(window, privacy: .public) put away")
        handFocusBackSoon(window, putAway: true)
        strips[key]?.pins[window] = nil
        if strips[key]?.pinAnchor == window { strips[key]?.pinAnchor = nil }
        stopCarry(key, window)
        traffic.startsClosing(window, on: pin.host ?? key.display, now: ProcessInfo.processInfo.systemUptime)
        scheduleLayout(key)
    }

    /// With a monitor: whether a window pinned on another desktop has room at the tab clicked here.
    func hasRoomToHop(_ key: ShelfKey, _ window: CGWindowID, host: String?) -> Bool {
        isAlone || roomForPin(key, window, host: host) != nil
    }

    /// With a monitor, a pinned window came from another desktop by a hop (`hopToCurrentDesktop`): it
    /// waits in the hiding corner now, so the next layout brings it out of the clicked tab like any
    /// window behind one. (With the MacBook alone it came along where it stood.)
    func pinHopped(_ key: ShelfKey, _ window: CGWindowID, host: String?) {
        guard !isAlone, strips[key]?.pins[window] != nil else { return }
        strips[key]?.pins[window]?.host = host
        shelved[window]?.wasOut = false
        shelved[window]?.outPlace = nil
        shelved[window]?.placed = nil
    }

    /// An app was hidden (⌘H): its pinned windows are no longer pinned. macOS hands the keyboard
    /// on itself, so their claims go (`endReveal`).
    func unpin(pid: pid_t) {
        for (key, strip) in strips {
            for id in strip.pins.keys where self.pid(of: id) == pid {
                endReveal(key, id)
                Log.tabs.notice("window \(id, privacy: .public) no longer pinned: its app was hidden")
            }
        }
    }

    // MARK: Windows out of their tabs

    /// Whether a window of a strip is out of its tab (on hover, or pinned).
    func isRevealed(_ key: ShelfKey, _ id: CGWindowID) -> Bool {
        strips[key]?.reveal?.window == id || strips[key]?.pins[id] != nil
    }

    /// Whether a window of a strip is pinned out of its tab (SPEC §7 "Pinned").
    func isPinned(_ key: ShelfKey, _ id: CGWindowID) -> Bool { strips[key]?.pins[id] != nil }

    /// The windows of a strip out of their tabs: the hovered one and the pinned ones.
    func revealedWindows(_ key: ShelfKey) -> [CGWindowID] {
        guard let strip = strips[key] else { return [] }
        return strip.pins.keys.sorted() + [strip.reveal?.window].compactMap { $0 }
    }

    /// The display whose mirror tab called a revealed window out (nil: its own lane's tab).
    func revealHost(_ key: ShelfKey, _ id: CGWindowID) -> String? {
        strips[key]?.pins[id].map(\.host) ?? (strips[key]?.reveal?.window == id ? strips[key]?.reveal?.host : nil)
    }

    /// Where a window out of its tab really stands: where the user put it, else where it landed
    /// coming out (its app may have chosen another size than asked).
    func outFrame(of id: CGWindowID) -> ScreenRect? {
        guard let key = book.shelf(of: id), isRevealed(key, id), shelved[id]?.tab != nil else { return nil }
        // Shown smaller to fit: where it really stands, not its full-size hand place.
        if shelved[id]?.fitScaled == true, let placed = shelved[id]?.placed { return placed }
        return shelved[id]?.outPlace ?? shelved[id]?.placed
    }

    /// The user moved or resized a window that is out of its tab: that is where it stays while
    /// out, and a new size is the size it comes out at from now on. A layout then has nothing to
    /// snap back. One that went full screen leaves instead (`leavesIfFullScreen`).
    func handPlaced(_ id: CGWindowID, at frame: ScreenRect) {
        guard isHandPlaceable(id) else { return }
        if leavesIfFullScreen(id, at: frame, otherwise: { [weak self] in self?.placedByHand(id, at: frame) }) { return }
        placedByHand(id, at: frame)
    }

    private func isHandPlaceable(_ id: CGWindowID) -> Bool {
        guard let key = book.shelf(of: id) else { return false }
        return isRevealed(key, id) && shelved[id]?.tab != nil && !motion.isMoving(id) && strips[key]?.carried[id] == nil
    }

    private func placedByHand(_ id: CGWindowID, at frame: ScreenRect) {
        guard isHandPlaceable(id), let key = book.shelf(of: id), let spot = shelved[id]?.tab else { return }
        // Compared with where it really stood once out: an app that took another size coming out
        // (its minimum) did not resize it by hand.
        if shelved[id]?.fitScaled == true, shelved[id]?.placed == nil { return }
        let before = outFrame(of: id) ?? spot.out
        let resized = abs(before.width - frame.width) > 1 || abs(before.height - frame.height) > 1
        // Smaller only because several pinned windows share the room: that size is never kept (it
        // would not grow back). Resized by the user meanwhile, it is theirs again.
        if shelved[id]?.fitScaled == true, !resized {
            Log.tabs.debug("window \(id, privacy: .public) moved while shown smaller to fit; its size is not kept")
        } else {
            if resized { shelved[id]?.tabSize = frame.size }
            shelved[id]?.fitScaled = false
            shelved[id]?.outPlace = frame
        }
        Log.tabs.debug("window \(id, privacy: .public) placed by hand at \(String(describing: frame), privacy: .public)")
        // Pinned: wished there from now on; the other pinned windows move aside, its tab follows.
        if isPinned(key, id), revealHost(key, id) == nil {
            strips[key]?.pins[id]?.top = frame.minY
            strips[key]?.pinAnchor = id
            scheduleLayout(key)
        }
    }

    /// D5: macOS' own full screen keeps its result. A window out of its tab that fills a display
    /// may have gone full screen (the green button, ⌃⌘F): its app is asked, and if so it leaves
    /// its shelf where it is, like a window macOS tiles (SPEC §6 "Leaves"), never parked behind
    /// its tab or in the hiding corner. It is on screen, so its record only learns it is back
    /// (D7, `release`). Returns whether the answer decides (`otherwise` runs when the app says no).
    @discardableResult
    func leavesIfFullScreen(_ id: CGWindowID, at frame: ScreenRect, otherwise: (() -> Void)? = nil) -> Bool {
        guard let candidate = TabFullScreen.mayBeFullScreen(frame, displays: model.displays.map(\.frame)),
              let ref = windows.ref(of: id), let key = book.shelf(of: id) else { return false }
        Task { [weak self] in
            guard let self else { return }
            let answer = await self.worker.isFullScreen(pid: ref.pid, windowID: id, frame: frame)
            guard self.book.shelf(of: id) == key, self.isRevealed(key, id) else { return }
            guard TabFullScreen.isFullScreen(candidate, answer: answer) else {
                otherwise?()
                return
            }
            Log.tabs.notice("window \(id, privacy: .public) went full screen out of its tab; it leaves its shelf there")
            self.shelved[id]?.card = frame
            self.stopAnimation(id)
            self.release(id)
            self.saveRecord()
        }
        return true
    }

    // MARK: Room

    /// Whether `window` could be pinned out of the tab used now (`host`: the display of that tab).
    func canPin(_ key: ShelfKey, _ window: CGWindowID, host: String?) -> Bool {
        isPinned(key, window) || roomForPin(key, window, host: host == key.display ? nil : host) != nil
    }

    /// Whether `window` may come out on hover now: in its own lane only in a gap between the
    /// pinned windows, never pushing one; out of a mirror tab only where it overlaps none.
    func canHover(_ key: ShelfKey, _ window: CGWindowID, host: String?) -> Bool {
        if isRevealed(key, window) { return true }
        if let host, host != key.display {
            guard let out = mirrorTabs[MirrorKey(window: window, host: host)]?.out else { return false }
            return isFree(out, inLane: ShelfKey(display: host, side: .left), except: window)
        }
        guard let strip = strips[key] else { return true }
        if strip.pins.isEmpty, fixedRanges(for: key).isEmpty { return true }
        return preview(key, pins: strip.pins, anchor: strip.pinAnchor, hovered: window)?.placed.hoverFits ?? false
    }

    /// Where the top of `window` stands once pinned (where it is out now, else centred on its
    /// tab), or nil when it does not fit beside the windows pinned in that lane.
    private func roomForPin(_ key: ShelfKey, _ window: CGWindowID, host: String?) -> Double? {
        if let host {
            guard let out = mirrorTabs[MirrorKey(window: window, host: host)]?.out,
                  isFree(out, inLane: ShelfKey(display: host, side: .left), except: window) else { return nil }
            return out.minY
        }
        guard let spot = shelved[window]?.tab else { return nil }
        let top = (strips[key]?.reveal?.window == window ? outFrame(of: window)?.minY : nil) ?? spot.out.minY
        var pins = strips[key]?.pins ?? [:]
        pins[window] = PinnedOut(host: nil, top: top, age: pinAges + 1)
        // No room only when not even all of them smaller (each down to its floor) fit.
        guard let preview = preview(key, pins: pins, anchor: window, hovered: nil), preview.placed.unpinned.isEmpty else { return nil }
        return top
    }

    /// Whether `frame` (a window out of a mirror tab in `lane`) overlaps no window pinned there.
    /// A hovered one never counts: it goes back when another comes out on that display
    /// (`endHovers`), so a hover can always switch between a mirror tab and a tab of the lane.
    private func isFree(_ frame: ScreenRect, inLane lane: ShelfKey, except window: CGWindowID) -> Bool {
        var taken = fixedRanges(for: lane, except: window)
        for id in ownPins(lane).keys where id != window {
            if let out = shelved[id]?.card { taken.append(out.minY...out.maxY) }
        }
        return !taken.contains { $0.lowerBound < frame.maxY && frame.minY < $0.upperBound }
    }

    /// The heights taken in `lane` by windows pinned out of mirror tabs there (they never move for
    /// the lane's own pinned windows). Hovered ones never count (see `isFree`).
    func fixedRanges(for lane: ShelfKey, except window: CGWindowID? = nil) -> [ClosedRange<Double>] {
        guard lane.side == .left else { return [] }
        var result: [ClosedRange<Double>] = []
        for (key, strip) in strips where key.display != lane.display {
            let foreign = strip.pins.filter { $0.value.host == lane.display }.map(\.key)
            for id in foreign where id != window {
                if let out = mirrorTabs[MirrorKey(window: id, host: lane.display)]?.out { result.append(out.minY...out.maxY) }
            }
        }
        return result
    }

    // MARK: A pinned tab carries its window (`PinnedCarry`)

    /// The layout of `key` as it would be with these pins, nothing moved. `held`: during a drag,
    /// the tops the pinned windows had when it began (none crosses a mirror's window).
    func preview(_ key: ShelfKey, pins: [CGWindowID: PinnedOut], anchor: CGWindowID?, hovered: CGWindowID?,
                 held: [CGWindowID: Double] = [:], real: [CGWindowID: ScreenRect] = [:]) -> (slots: [[ShelfMember]], placed: ShelfStrip.Placed)? {
        guard let context = stripContext(key, newcomer: nil) else { return nil }
        let slots = book.slots(of: key)
        return (slots, pack(slots, context, pins: pins, anchor: anchor, hovered: hovered, held: held, real: real))
    }

    /// Where the pinned windows of `key` and every tab of its lane stand while the pinned tab of
    /// `dragged` is dragged so that its window's top is wished at `top` (the others wished where
    /// they stood when the drag began, `start`). The dragged window stops where it meets the
    /// usable area's edge or a mirror's window, or where a window it pushes along does. A drag
    /// never sends a pinned window back: should the lane have no room for them all, it stops.
    func pinnedDragPreview(_ key: ShelfKey, dragged: CGWindowID, top: Double,
                           start: [CGWindowID: PinnedOut]) -> (outs: [CGWindowID: ScreenRect], tabs: [CGWindowID: ScreenRect])? {
        var pins = start
        pins[dragged]?.top = top
        let held = start.mapValues(\.top)
        // The windows' real heights count (an app may keep a window larger than asked), so the
        // tab and its window stop together at the edge.
        let real = start.keys.reduce(into: [CGWindowID: ScreenRect]()) { if let frame = outFrame(of: $1) { $0[$1] = frame } }
        guard var (slots, placed) = preview(key, pins: pins, anchor: dragged, hovered: nil, held: held, real: real) else { return nil }
        if !placed.unpinned.isEmpty {
            guard let still = preview(key, pins: start, anchor: dragged, hovered: nil, held: held, real: real),
                  still.placed.unpinned.isEmpty else { return nil }
            (slots, placed) = still
        }
        var outs: [CGWindowID: ScreenRect] = [:], tabs: [CGWindowID: ScreenRect] = [:]
        for (members, places) in zip(slots, placed.placements) {
            for (member, place) in zip(members, places) where place.isBehindTab {
                tabs[member.window] = place.hit
                if pins[member.window].map({ $0.host == nil }) ?? false { outs[member.window] = place.frame }
            }
        }
        return (outs, tabs)
    }

    /// The pinned windows of `key` out of its own lane on this desktop, as they stand now.
    func ownPins(_ key: ShelfKey) -> [CGWindowID: PinnedOut] {
        (strips[key]?.pins ?? [:]).filter { $0.value.host == nil && !isPinnedElsewhere(key, $0.key) }
    }

    /// A drag of a pinned tab ended: each window's new top, `dragged` stays where it was put.
    func setPinnedTops(_ key: ShelfKey, _ tops: [CGWindowID: Double], dragged: CGWindowID) {
        for (id, top) in tops where strips[key]?.pins[id] != nil { strips[key]?.pins[id]?.top = top }
        strips[key]?.pinAnchor = dragged
    }

    /// A pinned window is carried by a tab drag: layouts leave it alone until `endCarry`. Only
    /// for a window pinned out of its own lane. `token` names this carry: a later carry of the
    /// same window has another, so an earlier carry's late landing can never end it.
    func beginCarry(_ key: ShelfKey, _ window: CGWindowID, token: Int) -> Bool {
        guard let pin = strips[key]?.pins[window], pin.host == nil, !isTerminating else { return false }
        strips[key]?.carried[window] = token
        return true
    }

    /// Whether carry `token` of `window` still runs: not ended, taken over, put away or quitting.
    /// Checked before every move it makes of the real window.
    func carries(_ key: ShelfKey, _ window: CGWindowID, token: Int) -> Bool {
        strips[key]?.carried[window] == token && isPinned(key, window) && book.shelf(of: window) == key && !isTerminating
    }

    /// The carry is over; `frame`: where the window was put (nil: torn out, given back
    /// elsewhere). It is wished there from now on (a window placed by hand stays placed by hand,
    /// now there); the strip is laid out once more.
    func endCarry(_ key: ShelfKey, _ window: CGWindowID, token: Int, at frame: ScreenRect?) {
        guard strips[key]?.carried[window] == token else { return }
        strips[key]?.carried[window] = nil
        if let frame, isPinned(key, window) {
            if shelved[window]?.outPlace != nil, shelved[window]?.fitScaled != true { shelved[window]?.outPlace = frame }
            strips[key]?.pins[window]?.top = frame.minY
            notePlaced(window, at: frame)
        }
        scheduleLayout(key)
    }

    /// A reveal ends some other way (put back, ⇧F3, focus mode off, its window gone, quitting):
    /// a carry of its window ends with it and moves the window no more (`carries`). nil: every
    /// carry of the strip.
    func stopCarry(_ key: ShelfKey, _ window: CGWindowID? = nil) {
        for (id, _) in strips[key]?.carried ?? [:] where window == nil || id == window {
            strips[key]?.carried[id] = nil
            onCarryStopped?(id)
        }
    }
}
