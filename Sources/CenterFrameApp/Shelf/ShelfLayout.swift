import AppKit
import CenterFrameCore

/// Laying out one strip (SPEC §6 "Calm placement", §7 tabs): every member goes where
/// `ShelfStrip.place` says, in the column or behind its tab; members that are gone, minimized or
/// moved off the strip leave it; app minimums are learned from what the windows really took.
extension ShelfController {
    func scheduleLayout(_ key: ShelfKey) {
        // Setup assistant open (SPEC §2): no window moves; laid out when it closes. Only a
        // shelf whose display, zone or hiding is gone gives up now: bringing windows back never
        // waits for the assistant (D7).
        if model.isPausedForSetup {
            strips[key, default: StripState()].waitsForSetup = true
            if strips[key]?.isRunning != true { _ = giveUpIfGone(key) }
            return
        }
        guard strips[key]?.isRunning != true else {
            strips[key, default: StripState()].runAgain = true
            return
        }
        strips[key, default: StripState()].isRunning = true
        Task {
            let placed = await performLayout(key)
            strips[key]?.isRunning = false
            // Every way onto a shelf makes its state, every way off goes through `forgetState`:
            // a window with one and not the other would be a bug.
            if let stray = shelved.keys.first(where: { book.shelf(of: $0) == nil }) {
                Log.shelf.fault("window \(stray, privacy: .public) has shelf state but is on no shelf")
            }
            if let bare = book.allMembers.first(where: { shelved[$0.window] == nil }) {
                Log.shelf.fault("window \(bare.window, privacy: .public) is on a shelf without its state")
            }
            saveRecord()
            rebuildMirrors()
            // Carried windows this layout placed have their new tab now. One carried in while it
            // ran keeps its grace until the run that places it.
            for id in placed { awaitingTab[id] = nil }
            // The tab lanes follow, and they run the hard rule's check (once per layout).
            onChange?()
            if strips[key]?.runAgain == true {
                strips[key]?.runAgain = false
                scheduleLayout(key)
            }
        }
    }

    /// The shelf's strip, as a zone with the side's ID.
    func zone(for key: ShelfKey) -> Zone? {
        guard let display = display(withKey: key.display),
              case let .success(result)? = model.layout(for: display),
              let strip = ShelfStrip.strips(zones: result.zones)[key.side] else { return nil }
        return Zone(id: key.side.zone, rect: strip)
    }

    /// Whether the shelf of `key` is a "tabs only" strip (the MacBook alone).
    func isTabsOnly(_ key: ShelfKey) -> Bool {
        display(withKey: key.display).map { model.isTabsOnly($0) } ?? false
    }

    /// Whether windows can wait out of sight on `display` (nothing lies beyond its left edge or
    /// below-right of it): the condition for tabs on the MacBook (SPEC §11). With an external
    /// monitor to its right or left the MacBook cannot hide windows, so the drop box stays away.
    func canHideTabs(on display: DisplayInfo) -> Bool {
        canHide(strip: TabsOnly.strip(display: display), side: .left, on: display)
    }

    /// Whether the windows of a strip may go out of sight (one rule for every caller, MACOS.md
    /// fact 64): the space beyond the outer edge and the bottom-right corner are free of other displays.
    func canHide(strip: ScreenRect, side: ShelfSide, on display: DisplayInfo) -> Bool {
        HidingSpot.canHide(strip: strip, side: side, display: display.frame,
                           otherDisplays: model.displays.filter { $0.identity.key != display.identity.key }.map(\.frame))
    }

    // MARK: One layout

    /// Puts every member where calm placement says (in the column or behind its tab) and raises
    /// stacks back to front. Members that are gone, minimized or moved off the shelf leave it.
    /// Returns the windows it placed.
    private func performLayout(_ key: ShelfKey) async -> Set<CGWindowID> {
        guard !giveUpIfGone(key), display(withKey: key.display) != nil, let zone = zone(for: key) else { return [] }
        let began = ProcessInfo.processInfo.systemUptime
        let newcomer = strips[key]?.newcomer
        strips[key]?.newcomer = nil
        unwatchTogether(pruneLeavers(key, strip: zone.rect, newcomer: newcomer))
        let (refs, movedSinceRejoin) = await lookUp(book.slots(of: key), on: key, strip: zone.rect)
        // Minimized while it waited behind its tab (read on the worker just now), or moved off
        // its shelf since it rejoined (its own frame): it leaves.
        unwatchTogether(book.prune(key) { member in
            if movedSinceRejoin.contains(member.window) { return false }
            guard shelved[member.window]?.isMinimized == true, member.window != draggingWindow else { return true }
            Log.shelf.notice("window \(member.window, privacy: .public) leaves its shelf: minimized")
            return false
        })
        // The display or zone may have gone while the worker was asked.
        guard !giveUpIfGone(key) else { return [] }
        let slots = book.slots(of: key)
        guard !slots.isEmpty else {
            // Its last window left: the layout is cleared, so the tabs and mirrors see an empty strip and centre again.
            strips[key]?.laidOut = []
            return []
        }
        guard let context = stripContext(key, newcomer: newcomer) else { return [] }
        var placements = packFirst(slots, context)
        // Dropped again meanwhile (a newcomer once more): the next layout still needs its size.
        defer {
            for member in slots.joined() where strips[key]?.newcomer != member.window { shelved[member.window]?.droppedSize = nil }
        }
        var placed: Set<CGWindowID> = []
        // Two rounds at most: an app that keeps a window larger than asked (a minimum size) tells
        // us so, and the column is packed again with that minimum.
        for round in 0..<2 {
            let tabbed = tabs(for: slots, placements, key: key)
            var moves: [Task<Bool, Never>] = []
            for (slot, members) in slots.enumerated() {
                for (card, member) in members.enumerated() {
                    guard let window = refs[member.window], book.shelf(of: member.window) == key, !isTerminating else { continue }
                    placed.insert(member.window)
                    // Pinned out on another desktop: only its tab follows the lane.
                    if isPinnedElsewhere(key, member.window), let old = shelved[member.window]?.tab, let new = tabbed[member.window] {
                        shelved[member.window]?.tab = TabSpot(key: key, tab: new.tab, out: old.out, group: new.group)
                        continue
                    }
                    moves.append(place(window, id: member.window, placement: placements[slot][card], tab: tabbed[member.window],
                                       in: context))
                }
            }
            // Tabs first: the panels exist and are on screen before any window goes out of
            // sight (the moves above only start once this function waits below; fact 75).
            rebuildMirrors()
            onChange?()
            // On disk before anything moves out of sight.
            saveRecord()
            var learned = false
            for move in moves where await move.value { learned = true }
            guard learned, round == 0 else { break }
            placements = packFirst(slots, context)
        }
        noteLayout(slots, placements, key: key, refs: refs, since: began)
        await raise(slots, key: key, refs: refs)
        return placed
    }

    /// Whether the strip can't be laid out because its display, its zone or (the MacBook alone)
    /// hiding is gone; then it is handled here: hidden windows come back (staggered) and the
    /// shelf ends or keeps only its visible windows (`layoutWithoutZone`).
    func giveUpIfGone(_ key: ShelfKey) -> Bool {
        guard let display = display(withKey: key.display), model.isManaged(display), let zone = zone(for: key) else {
            // Missing only briefly (reconnecting, waking; MACOS.md fact 62), or anything while
            // things are under way (a display's layout can be odd for a moment then): everything
            // waits, hidden windows too (their tabs are kept and the watchdog leaves them alone
            // meanwhile). A display gone for good has its tabs carried (`displaysGone`); the
            // layout once calm decides the rest.
            if !transitions.isCalm || (display(withKey: key.display) == nil && transitions.isBrieflyMissing(key.display)) {
                strips[key]?.newcomer = nil
                return true
            }
            layoutWithoutZone(key)
            return true
        }
        // The MacBook without a frame: every window waits behind a tab, always. If windows cannot
        // be hidden there (an external monitor lies beside it), the shelf is given up and its
        // windows come back to the screen rather than showing a strip (SPEC §11). Not while
        // things are under way: a monitor coming back can stand beside the MacBook for a moment.
        guard model.isTabsOnly(display), !canHide(strip: zone.rect, side: key.side, on: display) else { return false }
        guard transitions.isCalm else { return true }
        unwatchTogether(book.members(of: key).map(\.window))
        book.drop(key)
        strips[key]?.laidOut = nil
        strips[key]?.newcomer = nil
        return true
    }

    /// The display, CenterFrame on it, or the zone is gone. Hidden windows never wait for a
    /// display or layout that isn't there: back on screen and off the shelf (they have no tab
    /// then). The shelf ends when its display is there but CenterFrame is switched off for it, or
    /// the zone no longer exists in a valid layout; a display that is briefly missing
    /// (reconnecting, sleeping) or a layout that can't be computed now keeps its visible windows,
    /// and the next display change lays it out again.
    private func layoutWithoutZone(_ key: ShelfKey) {
        strips[key]?.newcomer = nil
        strips[key]?.laidOut = nil
        let display = display(withKey: key.display)
        let ends: Bool
        if let display {
            switch model.layout(for: display) {
            case nil: ends = true                          // switched off for this display
            case .success?: ends = zone(for: key) == nil   // its side has no zone now
            case .failure?: ends = false                   // no valid layout right now
            }
        } else {
            ends = false
        }
        let leaving = book.members(of: key).map(\.window).filter { ends || ledger.isHidden($0) }
        unwatchTogether(leaving)
        if ends {
            book.drop(key)
        } else {
            for id in leaving { book.release(id) }
        }
    }

    /// Takes the members off the book that left the strip; returns them. Every one is logged
    /// with its reason (two windows back from the record once left unseen, device log 2026-11-05).
    private func pruneLeavers(_ key: ShelfKey, strip: ScreenRect, newcomer: CGWindowID?) -> [CGWindowID] {
        book.prune(key) { member in
            let id = member.window
            if id == draggingWindow { return true }   // being dragged: decided on drop
            if motion.isMoving(id) { return true }   // on its way somewhere by CenterFrame
            // Behind a tab (hidden in the corner, or out of its tab on hover): it stays while it
            // exists and isn't minimized. It is nowhere near the strip then, so its position says
            // nothing (fact 27); only a drag or a command takes it off.
            // Whether it is minimized is read on the worker (`lookUp`), not here.
            let held = ledger.isHidden(id) || shelved[id]?.tab?.key == key
            if held, shelved[id]?.isMinimized == true {
                Log.shelf.notice("window \(id, privacy: .public) leaves its shelf: minimized behind its tab")
                return false
            }
            // Things under way (wake, a display coming back): macOS may be moving the window or
            // answer badly; it stays while it exists, and the layout after calm decides. A window
            // back from the record is judged by its own frame after the lookup (`lookUp`).
            let bounds = WindowServer.bounds(of: id)
            guard let why = ShelfStrip.leaving(bounds: bounds, onScreen: WindowServer.isOnScreen(id), held: held,
                                               calm: transitions.isCalm, rejoined: shelved[id]?.rejoined == true,
                                               newcomer: id == newcomer, strip: strip, side: key.side,
                                               lastPlaced: shelved[id]?.placed) else { return true }
            let text = switch why {
            case .gone: "its window is gone"
            case .notOnScreen: "not on screen"
            case .movedOff: "moved off its strip (window server: \(bounds.map { String(describing: $0) } ?? "?"), placed \(shelved[id]?.placed.map { String(describing: $0) } ?? "?"))"
            }
            Log.shelf.notice("window \(id, privacy: .public) leaves its shelf: \(text, privacy: .public)")
            return false
        }
    }

    /// Accessibility handles first (one call per window), the titles for the tabs, whether a
    /// window is minimized and whether one back from the record was moved off `strip` since, all
    /// on the worker.
    private func lookUp(_ slots: [[ShelfMember]], on key: ShelfKey, strip: ScreenRect) async
        -> (refs: [CGWindowID: WindowRef], movedSinceRejoin: Set<CGWindowID>) {
        var refs: [CGWindowID: WindowRef] = [:]
        var movedSinceRejoin: Set<CGWindowID> = []
        for member in slots.joined() {
            let id = member.window
            guard book.shelf(of: id) == key, id != draggingWindow, let current = WindowServer.bounds(of: id) else { continue }
            // Back from the record and not placed yet: only on the desktop the user is on. An
            // Accessibility move would carry it here from another one (fact 58); it waits in sight
            // where it is, and is laid out again once the user comes to it (`desktopChanged`).
            if shelved[id]?.rejoined == true, !ledger.isHidden(id), !WindowServer.isOnScreen(id),
               await worker.window(pid: member.pid, numbered: id).window == nil {
                Log.shelf.debug("window \(id, privacy: .public) rejoined on another desktop; laid out once the user is there")
                continue
            }
            // The element noted when the window was shelved is the fallback: a lookup that comes up
            // empty (the app is slow to list its windows right after a drop, fact 12) must not
            // leave a window behind that was meant to become a tab.
            guard let window = await worker.window(pid: member.pid, matching: current, windowID: id)
                    ?? windows.ref(of: id) else { continue }
            refs[id] = window
            // Read here on the worker: tabs are asked for on every mouse move, and an AX call on
            // the main thread can hang on a slow app (fact 7).
            let details = await worker.details(of: window)
            shelved[id]?.title = details.title
            if details.minimized == true { shelved[id]?.isMinimized = true }
            // Back from the record and not placed yet: its own frame says whether it was moved
            // off its shelf since the record pass (`ShelfStrip.rejoinedLeaves`).
            if shelved[id]?.rejoined == true, !ledger.isHidden(id) {
                let own = await worker.reportedFrame(of: window)
                if shelved[id]?.rejoined == true,
                   ShelfStrip.rejoinedLeaves(ownFrame: own, rejoinedAt: shelved[id]?.placed, strip: strip, side: key.side) {
                    Log.shelf.notice("window \(id, privacy: .public) leaves its shelf: moved since it rejoined (now \(own.map { String(describing: $0) } ?? "?", privacy: .public))")
                    shelved[id]?.rejoined = false
                    movedSinceRejoin.insert(id)
                }
            }
        }
        return (refs, movedSinceRejoin)
    }

    /// Per window behind a tab: its tab, where it comes out, and its place in a tab group.
    private func tabs(for slots: [[ShelfMember]], _ placements: [[ShelfPlacement]], key: ShelfKey) -> [CGWindowID: TabSpot] {
        var tabs: [CGWindowID: TabSpot] = [:]
        for (members, places) in zip(slots, placements) {
            for (member, place) in zip(members, places) {
                guard let tab = place.tab else { continue }
                tabs[member.window] = TabSpot(key: key, tab: tab, out: place.frame, group: place.group)
            }
        }
        return tabs
    }

    /// Notes where one window goes (in the column, out of its tab, or out of sight) and starts
    /// its move. The task returns whether it learned an app minimum.
    private func place(_ window: WindowRef, id: CGWindowID, placement: ShelfPlacement, tab: TabSpot?,
                       in context: StripContext) -> Task<Bool, Never> {
        let key = context.key, display = context.display
        let isRevealed = isRevealed(key, id)
        let isPinned = isPinned(key, id)
        let host = revealHost(key, id)
        var behindTab = tab
        // A member without state can't go out of sight: it would have no card, no tab and no
        // record (D7). Cannot happen (every way onto a shelf makes the state); if it does, it is
        // laid out as shown.
        if shelved[id] == nil {
            if tab != nil { Log.safety.fault("window \(id, privacy: .public) has no shelf state; kept on screen") }
            behindTab = nil
        }
        // Moved or resized by hand while out of its tab: it stays exactly there while out (a
        // pinned one: its left edge and size; its height in the lane is the pinned stack's).
        if !isRevealed { shelved[id]?.outPlace = nil }
        if let spot = behindTab, let kept = shelved[id]?.outPlace, isRevealed, !isPinned || host != nil {
            behindTab = TabSpot(key: spot.key, tab: spot.tab, out: kept, group: spot.group)
        }
        let shown = behindTab == nil || isRevealed
        // Called out on another display: it comes out beside that display's tab, which puts it on
        // that display's active desktop (fact 58).
        let revealedAt = (behindTab != nil && isRevealed)
            ? host.flatMap { host in mirrorTabs[MirrorKey(window: id, host: host)].map { (host, $0) } } : nil
        if let revealedAt { shelved[id]?.mirrorOrigin = (revealedAt.0, revealedAt.1.own) }
        let card = revealedAt?.1.out ?? behindTab?.out ?? placement.frame
        // Behind its tab it waits in the corner at the size it comes out at (SPEC §9), so the way
        // back is only a move.
        let target = shown ? onRealScreen(card, id: id)
            : HidingSpot.cornerFrame(display: display.frame, size: HidingSpot.parkingSize(card.size, display: display.frame))
        let wasHidden = ledger.isHidden(id)
        let wasOut = shelved[id]?.wasOut ?? false
        let sizeBefore = member(id)?.size
        // Behind a tab: tracked, recorded and brought back like any hidden window; it comes back
        // where it comes out of its tab.
        shelved[id]?.card = card
        shelved[id]?.tab = behindTab
        // Placed by a layout now: from here on it is judged like any shelf window.
        shelved[id]?.rejoined = false
        if behindTab != nil {
            ledger.hide(id, on: key)
            // Where it stood in the column says nothing about where it stands out of its tab; the
            // layout notes that once it is out (`noteLayout`).
            if !wasOut { shelved[id]?.placed = nil }
        } else {
            // No longer behind a tab: its picture goes. It stays counted as hidden until it really
            // is back on screen (below), so a move that gives up never leaves it out of sight and
            // forgotten (fact 75).
            shelved[id]?.picture = nil
        }
        let goesOut = !shown && (!wasHidden || wasOut)
        let comesIn = shown && behindTab != nil
        if goesOut {
            Log.safety.notice("hide: window \(id, privacy: .public) goes out of sight, target \(String(describing: target), privacy: .public)")
        } else if comesIn, !wasOut {
            Log.tabs.notice("reveal: window \(id, privacy: .public) comes out of its tab at \(String(describing: target), privacy: .public)")
        }
        // The display it comes out on (a mirror's host, or its own).
        let outDisplay = host ?? key.display
        return Task { [weak self] in
            guard let self else { return false }
            // Never two pouring at once on a display (SPEC §7): coming out waits until the one going
            // back there is fully in; by then the mouse may have moved on to yet another tab.
            if comesIn, !wasOut {
                await self.waitForTabTraffic(id, on: outDisplay)
                guard self.isRevealed(key, id) else { return false }
            }
            // Only a window going behind or coming out of its tab pours through the funnel (with a
            // picture); every other move steps the real window. The picture follows the tab the
            // window was called out of (a foreign one, maybe).
            // A member of a tab group pours into its own tab while the group's fan is open, else
            // into the group tab (`pourTarget`).
            let origin = revealedAt.map { ($0.0, $0.1.own) } ?? (goesOut ? self.shelved[id]?.mirrorOrigin.map { ($0.host, $0.tab) } : nil)
            let pour = origin.map { self.pourTarget?(id, $0.0) ?? $0.1 } ?? behindTab.map { self.pourTarget?(id, nil) ?? $0.tab }
            let completed = await self.move(window, id: id, key: key, side: origin == nil ? key.side : .left, to: target,
                                            tab: pour, tabHost: origin?.0, intoTab: goesOut,
                                            outOfTab: comesIn && (!wasOut || self.shelved[id]?.picture != nil))
            // Fully back in its tab, or back in the column (focus mode off), or its move gave up:
            // the next one may come out. Not when this move brought it out (a newer reveal elsewhere
            // asked it back meanwhile: the next layout takes it in).
            if !comesIn, !self.isRevealed(key, id) { self.traffic.finished(id) }
            if goesOut, completed { self.shelved[id]?.mirrorOrigin = nil }
            guard self.book.shelf(of: id) == key else {
                // Released while it moved: one on its way out of sight is owed a way back (unless
                // it joined a shelf again, or is owed already).
                guard self.book.shelf(of: id) == nil, !self.ledger.isOwed(id) else { return false }
                let now = await self.worker.reportedFrame(of: window)
                if !shown || now.map({ ScreenGuard.isOutOfSight($0, displays: self.model.displays.map(\.frame)) }) ?? true,
                   self.book.shelf(of: id) == nil {
                    Log.safety.notice("released while moving: window \(id, privacy: .public) is brought back on screen")
                    self.owe(Self.makeRecord(window: id, pid: window.pid, card: card, key: key, sizeBefore: sizeBefore,
                                             top: card.minY, behindTab: behindTab != nil), ref: window)
                }
                return false
            }
            if shown, behindTab == nil, wasHidden {
                let now = await self.worker.reportedFrame(of: window)
                if let now, !ScreenGuard.isOutOfSight(now, displays: self.model.displays.map(\.frame)) {
                    self.ledger.cameBack(id)
                    self.saveRecord()
                }
            }
            guard completed, shown else { return false }
            if id == context.newcomer { self.strips[key]?.runAgain = true }
            // Out of its tab: its own rules (it stands beside the lane, not in the strip). Where it
            // really landed is read back through Accessibility (fact 2): the window server can
            // still show the frame from before the move, and that stale frame, taken as "placed",
            // made the next mouse-up look like a hand resize (`handPlaced` stores it as its
            // tab-window size).
            guard behindTab == nil else {
                if self.isRevealed(key, id), !self.motion.isMoving(id), let now = await self.worker.reportedFrame(of: window),
                   self.isRevealed(key, id), !self.motion.isMoving(id) {
                    self.notePlaced(id, at: now)
                }
                return false
            }
            // App minimums are learned from a plain placement in the column (a reveal out of a tab
            // or a grown window teaches nothing; fact 102), the newcomer's too, so a window its
            // app keeps larger than the strip goes behind its tab without a second layout.
            return await self.learnMinimum(window, id: id, key: key, target: target, strip: context.strip)
        }
    }

    /// After the moves: where each window and slot stands now is where it stays (no closing up
    /// when one leaves), and the F10 rule learns where a column window was put.
    /// `since`: when this layout began. A frame read back through Accessibility after this
    /// layout's own moves (`notePlaced`) is kept: the window server can still show the old frame
    /// right after them (fact 2), and a stale "placed" frame made a settled window look moved.
    private func noteLayout(_ slots: [[ShelfMember]], _ placements: [[ShelfPlacement]], key: ShelfKey, refs: [CGWindowID: WindowRef],
                            since began: TimeInterval) {
        // Only this strip's windows: the others keep what their own layout noted.
        let shown = Set(revealedWindows(key))
        for member in slots.joined() { shelved[member.window]?.wasOut = shown.contains(member.window) }
        for member in slots.joined() where !ledger.isHidden(member.window) || shown.contains(member.window) {
            guard refs[member.window] != nil else { continue }
            let fresh = (shelved[member.window]?.placedAt ?? -.infinity) >= began ? shelved[member.window]?.placed : nil
            // A window out of its tab only ever takes the Accessibility read of this layout
            // (`place`): a window-server frame read right after the genie can be stale (fact 2).
            let isOut = shown.contains(member.window) && shelved[member.window]?.tab != nil
            guard let actual = fresh ?? (isOut ? nil : WindowServer.bounds(of: member.window)) else { continue }
            shelved[member.window]?.placed = actual
            // F10 rule (SPEC §6 "Leaves"): dragged out of the strip, the window gets its size from
            // before the shelf back. Not for a window out of its tab: it is at its tab-window size.
            if shelved[member.window]?.tab == nil {
                SizeMemory.shared.noteShelved(member.window, previous: member.size, placed: actual)
            } else {
                SizeMemory.shared.forget(member.window)
            }
        }
        strips[key, default: StripState()].laidOut = zip(slots, placements).map { members, places in
            zip(members, places).map { LaidOutCard(window: $0.window, placement: $1) }
        }
        for (members, places) in zip(slots, placements) {
            // A column window keeps its top and forgets its tab order (focus mode on again orders
            // the tabs by the column); a tab its own height (dragged, or where it landed), apart
            // from the column place, which focus mode off goes back to. Every
            // card of the slot gets the same kind of value (top + 0.01 per card), as the tab drag
            // writes it, so the order of a slot cannot flip on a later layout.
            let kept = ShelfStrip.remembered(places)
            for (index, member) in members.enumerated() {
                if let column = kept.columnTop {
                    shelved[member.window]?.columnTop = ShelfStrip.orderValue(top: column, index: index)
                    shelved[member.window]?.tabTop = nil
                }
                if let tab = kept.tabTop { shelved[member.window]?.tabTop = ShelfStrip.orderValue(top: tab, index: index) }
            }
        }
    }

    /// Stacks back cards first, so the front card ends up on top of its slot; a revealed window
    /// comes to the very front, once per reveal (not per mouse move or layout).
    private func raise(_ slots: [[ShelfMember]], key: ShelfKey, refs: [CGWindowID: WindowRef]) async {
        let shown = Set(revealedWindows(key))
        // Only the column's stacks: a window out of its tab (hovered or pinned) is raised once per
        // reveal below, never on later layouts. Raising it here on every layout brought pinned
        // windows back in front of windows the user had put over them (maintainer, 2026-11-10).
        for members in slots where members.count > 1 {
            for member in members where book.shelf(of: member.window) == key && !ledger.isHidden(member.window)
                && !shown.contains(member.window) {
                if let window = refs[member.window] { await worker.raise(window) }
            }
        }
        strips[key]?.raised.formIntersection(shown)
        for id in shown.sorted() where strips[key]?.raised.contains(id) == false && !isPinnedElsewhere(key, id) {
            guard let window = refs[id] else { continue }
            strips[key]?.raised.insert(id)
            Log.tabs.notice("raise: window \(id, privacy: .public) to the front (out of its tab, once per reveal)")
            // In front of every other window: macOS keeps another app's windows above one that is
            // only raised (fact 14), so its app is activated. The app that was in front is
            // remembered and gets the keyboard back when the window goes back without a click.
            await worker.raise(window)
            activate(id, rememberFront: true, byClick: false)
        }
    }
}
