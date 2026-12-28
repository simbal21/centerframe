import AppKit
import CenterFrameCore

/// The shelves (SPEC §6), the tabs' windows (§7), focus mode (§8) and the safety rules (§9). The
/// bookkeeping (who is on which shelf, in which order) is the Core's `ShelfBook` and the geometry
/// `ShelfStrip.place`; this class moves the real windows and keeps the book in step with reality:
/// - a window dropped into a side zone (or sent by ⇧F3) joins that shelf, its top where it was;
/// - a window that is dragged elsewhere, sent away by any keyboard command, minimized, closed, or
///   whose app quits leaves its shelf; the others do not close up;
/// - a member resized by the user keeps that size while it still stands on the shelf; one moved by
///   something else (macOS tiling, its app) leaves where it is;
/// - every shelved window is in the record on disk (`ShelfRecord`), so a relaunch finds it again.
/// Layouts run one at a time per shelf (a request during a layout is coalesced into one more run),
/// and the window being dragged is never moved by a layout.
///
/// This file holds the state and the membership rules. The rest is in extensions by job:
/// `ShelfLayout`, `ShelfPlan` and `ShelfMinimums` (placing a strip), `ShelfMotion` (moving one window), `ShelfMovedElsewhere` (moved by macOS or its app), `ShelfStacks` (stacks and their shuffle), `Tabs/ShelfTabs`, `Tabs/TabGroupEdits`,
/// `Tabs/TabReveal` and `Tabs/TabPins` (tabs, mirrors, tab groups, coming out, pinned out), `Safety/HiddenWindows`, `Safety/QuitReturns`, `Safety/StrayRescue`
/// and `Safety/ShelfRecordStore` (never lose a window). They stay in the folder of their job. Their shared state is internal for that reason; nothing outside them writes it.
@MainActor
final class ShelfController {
    let model: AppModel
    /// A window was called out by hover or goes back: the mouse is followed exactly meanwhile (`ShelfMouse`).
    var onRevealChanged: (() -> Void)?
    let worker: WindowWorker
    /// Sleep, lock and displays coming and going: nothing is given up while they are under way.
    let transitions: SystemTransitions
    var book = ShelfBook()
    /// Every shelved window's Accessibility element, and the close / minimize / focus notifications.
    let windows: ShelfWindowObserver

    // MARK: Set by the app delegate and the tab lanes

    /// Music apps switch to their own mini player on a shelf (SPEC §10).
    var miniPlayers: MiniPlayers?
    /// The Genie funnel (with Screen Recording; without it windows jump) and the stacking outline.
    var animator: WindowAnimator?
    /// The window being dragged right now; layouts leave it alone.
    var draggingWindow: CGWindowID?
    /// Called after a shelf changed (laid out, a window left): the tab panels follow.
    var onChange: (() -> Void)?
    /// Before a window's picture flows into or out of its tab: the tab lane makes the tab fully
    /// there first (untucked, in front, slid in).
    var prepareTab: ((CGWindowID, String?) async -> Void)?
    /// Where a window's picture pours into or out of its tab right now (a member of a tab group:
    /// its own tab while the fan is open, else the group tab). nil: its tab.
    var pourTarget: ((CGWindowID, String?) -> ScreenRect?)?
    /// Whether the user's desktop choice shows a window's tab on this desktop (`TabDesktops`).
    var showsTabHere: ((CGWindowID) -> Bool)?
    /// Where the mouse keeps a revealed window out besides the window itself: its tab (a member
    /// of a tab group: its own tab and the group tab while the fan is open, else the group tab).
    var revealArea: ((SideTab) -> ScreenRect)?
    /// A carry of this window by its pinned tab was ended from here (`stopCarry`): its picture goes.
    var onCarryStopped: ((CGWindowID) -> Void)?
    /// Called when the first window goes out of sight or the last one comes back (or is no
    /// longer owed a way back).
    var onHiddenPresenceChanged: (() -> Void)?

    // MARK: State, one type per lifetime

    /// Per shelved window, while it is on a shelf (`ShelvedWindow`).
    var shelved: [CGWindowID: ShelvedWindow] = [:]
    /// Per strip (`StripState`).
    var strips: [ShelfKey: StripState] = [:]
    /// Windows out of sight: hidden on a shelf, or owed a way back after they left it (D7).
    var ledger = HiddenLedger() {
        didSet { if oldValue.presence != ledger.presence { onHiddenPresenceChanged?() } }
    }
    /// The moves CenterFrame makes of shelf windows (a newer one, a release or quitting stops an older one).
    var motion = MotionTokens()
    /// Learned app minimum sizes (a window kept larger than its slot, MACOS.md fact 102).
    var minimums = LearnedMinimums()
    /// Tab groups the user made (SPEC §7 "Groups"), kept in `tab-groups.json` (`TabGroupEdits`).
    var tabGroups = TabGroupBook()
    /// The groups file was read at launch; before that it must not be overwritten.
    var tabGroupsLoaded = false
    /// Tabs of windows in the other displays' left lanes (every tab is reachable from every display).
    var mirrorTabs: [MirrorKey: MirrorTab] = [:]
    /// Who gets the keyboard back when a revealed window goes back (per window).
    var focusReturn = FocusReturn<CGWindowID, NSRunningApplication>()
    /// Keyboard returns waiting for the picture to cover the window (`handFocusBackSoon`).
    var pendingFocusReturns: [CGWindowID: PendingFocusReturn] = [:]
    struct PendingFocusReturn {
        var putAway: Bool
        /// Safety: releases the return if the picture never comes.
        var task: Task<Void, Never>?
    }
    /// Counts pins, so the oldest pinned window is known (`PinnedOut.age`).
    var pinAges = 0
    /// Apps CenterFrame activated itself just now: no tab opens for that (`AppOpen`).
    var ownActivations = AppOpen.OwnActivations()
    /// Windows going back into their tab right now (one pours at a time per display, `TabTraffic`).
    var traffic = TabTraffic()
    var loggedNoAnimation = false

    // MARK: Mouse

    /// The window a dragged window is held over for stacking (its outline shows).
    var hover: (key: ShelfKey, window: CGWindowID)?
    /// Shuffle: a back card the user activates comes to the front of its stack.
    var focusCheck: Task<Void, Never>?
    var lastShuffle = Date.distantPast

    // MARK: Safety

    var watchdog = HiddenWindowWatchdog()
    /// The record file was read at launch; before that it must not be overwritten (fact 75).
    var recordLoaded = false
    /// Passes over the owed windows run one at a time (`resumeFromRecord`).
    var passRunning = false
    var passWaiters: [CheckedContinuation<Bool, Never>] = []
    var forceNextPass = false
    /// The last waiting reason logged per record (a window waiting is logged once per reason,
    /// not at every pass).
    var recordWaitNotes: [CGWindowID: String] = [:]
    /// Owed windows Accessibility did not reach, with the window-server frame first seen and when
    /// (fact 166): forgotten from that view only once it stood still for `unconfirmedSettle`.
    var unconfirmedSeen: [CGWindowID: (frame: ScreenRect, at: Double)] = [:]
    static let unconfirmedSettle: Double = 5
    /// CenterFrame is quitting (or the Mac powering off): no more hiding.
    var isTerminating = false
    /// Bumped by every power-off and by quitting: only the latest power-off resumes the shelves.
    var powerOffGeneration = 0

    private var workspaceObservers: [NSObjectProtocol] = []

    /// Windows just carried to another shelf behind their tab (`ShelfCarry`): their new tab comes
    /// with the next layout of that shelf; until then (at most `carryGrace`) the watchdog leaves
    /// them alone. System uptime.
    var awaitingTab: [CGWindowID: Double] = [:]
    static let carryGrace: Double = 10

    init(model: AppModel, worker: WindowWorker, transitions: SystemTransitions) {
        self.model = model
        self.worker = worker
        self.transitions = transitions
        windows = ShelfWindowObserver(worker: worker)
        windows.onDestroyed = { [weak self] id in self?.windowDestroyed(id) }
        windows.onMinimized = { [weak self] id in self?.windowMinimized(id) }
        windows.onMoved = { [weak self] id in self?.windowMoved(id) }
        windows.onFocusChanged = { [weak self] in self?.focusMayHaveChanged() }
        let center = NSWorkspace.shared.notificationCenter
        workspaceObservers.append(center.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            let pid = app.processIdentifier
            MainActor.assumeIsolated { self?.appQuit(pid) }
        })
        workspaceObservers.append(center.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.focusMayHaveChanged() }
        })
        // ⌘H takes a window off its shelf (SPEC §6 "Leaves"): the strips with its windows are
        // laid out at once, not at their next layout.
        workspaceObservers.append(center.addObserver(
            forName: NSWorkspace.didHideApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            let pid = app.processIdentifier
            MainActor.assumeIsolated { self?.appHidden(pid) }
        })
    }

    // MARK: Queries

    /// The shelf of a side zone: its side's strip; nil for the frame.
    static func key(_ display: DisplayInfo, _ zone: ZoneID) -> ShelfKey? {
        ShelfSide(zone: zone).map { ShelfKey(display: display.identity.key, side: $0) }
    }

    func display(withKey key: String) -> DisplayInfo? { model.displays.first { $0.identity.key == key } }

    /// Whether a window is on a shelf.
    func isShelved(_ id: CGWindowID) -> Bool { book.shelf(of: id) != nil }

    /// The process of a shelved window.
    func pid(of id: CGWindowID) -> pid_t? { member(id)?.pid }

    func member(_ id: CGWindowID) -> ShelfMember? { book.allMembers.first { $0.window == id } }

    /// The size a shelved window had before it was parked (F3 from a shelf brings it back at
    /// that size, centred in the frame), nil when it isn't shelved.
    func shelvedSize(of id: CGWindowID) -> ScreenSize? { member(id)?.size }

    /// Windows on a shelf and out of sight right now.
    var hiddenWindows: Set<CGWindowID> { ledger.hiddenIDs }

    /// The standard tab size (SPEC §7 "Tab-window size"): 40 % of the MacBook screen's width at
    /// 4:3, the same on every display.
    var standardTabSize: ScreenSize {
        TabLane.standardSize(macBookWidth: model.config.builtInReference?.displaySize.width ?? TabLane.defaultMacBookWidth)
    }

    /// A shelved window's tab-window size: the size it had when it was put into its tab, or the user
    /// gave it while out; else the standard tab size.
    func tabWindowSize(of id: CGWindowID) -> ScreenSize { shelved[id]?.tabSize ?? standardTabSize }

    /// Its tab-window size while it is shown smaller only because pinned windows share the room; else nil.
    func sizeBeforeShrinking(of id: CGWindowID) -> ScreenSize? { shelved[id]?.fitScaled == true ? tabWindowSize(of: id) : nil }

    /// What a window's app keeps at least out of its tab: its column minimum on `shelf` and what
    /// was learned coming out of its tab (`RevealFit`), per axis the larger.
    func outMinimum(of id: CGWindowID, on shelf: ShelfKey) -> ScreenSize? {
        RevealFit.floor(minimums.size(of: id, on: shelf), shelved[id]?.outMinimum)
    }

    /// Notes where CenterFrame just placed a column window or a window out of its tab (read back
    /// through Accessibility, fact 2) and when: its app may settle its size in place for a
    /// moment after that.
    func notePlaced(_ id: CGWindowID, at frame: ScreenRect) {
        shelved[id]?.placed = frame
        shelved[id]?.placedAt = ProcessInfo.processInfo.systemUptime
    }

    /// Whether any strip is being laid out.
    var isLayingOut: Bool { strips.values.contains { $0.isRunning } }

    /// Whether focus mode is on (SPEC §8): every shelved window waits behind a tab.
    var isFocusMode: Bool { model.config.focusMode && model.isTrusted }

    /// Whether the shelf may react to the mouse right now.
    var reactsToMouse: Bool {
        model.isTrusted && !model.isPausedForSetup && draggingWindow == nil && NSEvent.pressedMouseButtons == 0
    }

    /// Displays that still hold shelved windows or have a layout running (an adopted MacBook
    /// display stays adopted while they do).
    var displaysInUse: Set<String> {
        Set(book.shelves.filter { !$0.value.isEmpty }.keys.map(\.display))
            .union(strips.filter { $0.value.isRunning }.keys.map(\.display))
    }

    /// Where a shelved window stands in its strip's last layout.
    func placement(of window: CGWindowID) -> (key: ShelfKey, placement: ShelfPlacement)? {
        for (key, strip) in strips where book.shelf(of: window) == key {
            for slot in strip.laidOut ?? [] {
                if let card = slot.first(where: { $0.window == window }) { return (key, card.placement) }
            }
        }
        return nil
    }

    /// The strip a shelved window stands in, while it stands in the column (not behind or out of
    /// a tab). Dragged out of the strip it gets its size from before the shelf back; moved within
    /// it, it keeps its shelf size and takes its new top (SPEC §6 "Leaves").
    func columnStrip(of id: CGWindowID) -> ScreenRect? {
        guard let key = book.shelf(of: id), shelved[id]?.tab == nil, !ledger.isHidden(id) else { return nil }
        return zone(for: key)?.rect
    }

    // MARK: Membership

    /// Puts a window on the shelf of `zone` (a side zone) as the newest member. `size`: its size
    /// before the shelf (it gets it back when it leaves; a window already shelved keeps the one
    /// from before its first shelf). Its top stays where it is now (where it was dropped), or
    /// `top` (a window set), or, back with ⇧F3 at `index`, where it was before. `shown`: its size as
    /// the user put it there: straight into a tab, it keeps that size (SPEC §7 "Tab-window size").
    func park(_ window: WindowRef, id: CGWindowID, size: ScreenSize, in zone: Zone, on display: DisplayInfo,
              at index: Int? = nil, top: Double? = nil, asTab: Bool = false, shown: ScreenSize? = nil) {
        guard let key = Self.key(display, zone.id) else {
            Log.shelf.fault("park: window \(id, privacy: .public) asked for the frame zone, which is no shelf")
            return
        }
        // Owed a way back and parked again: the shelf holds it now, no return may move it.
        ledger.settle(id)
        // A carried tab put on another shelf by the user belongs there now (`ShelfCarry`).
        if let old = book.shelf(of: id), old != key {
            shelved[id]?.carriedFrom = nil
            // Out of a tab there: that is over, or the old lane would wait for it to go back.
            endReveal(old, id)
        } else if asTab || isTabsOnly(key) {
            // Out of its tab here (pinned or hovered) and dropped into the drop box: it goes back in.
            endReveal(key, id)
        }
        let left = book.park(ShelfMember(window: id, pid: window.pid, size: size), on: key, at: index)
        let here = WindowServer.bounds(of: id)?.minY
        shelved[id, default: ShelvedWindow()].columnTop = top ?? (index != nil ? (book.lastTop(of: id) ?? here) : here)
        shelved[id]?.asTab = asTab
        // Not a size it only has because several pinned windows share the room.
        if let shown, asTab || isFocusMode || isTabsOnly(key), shelved[id]?.fitScaled != true { shelved[id]?.tabSize = shown }
        shelved[id]?.droppedSize = shown
        strips[key, default: StripState()].anchor = id
        strips[key, default: StripState()].newcomer = id
        windows.watch(window, id: id)
        Log.shelf.debug("park window \(id, privacy: .public) on \(String(describing: key.side), privacy: .public): \(self.book.members(of: key).count, privacy: .public) parked")
        scheduleLayout(key)
        if let left { scheduleLayout(left) }
        miniPlayers?.parked(pid: window.pid, window: id, in: zone, on: display)
    }

    /// ⇧F3: puts a window back where it came from — its side and its place in the column — or,
    /// for a window never shelved, on the side with fewer windows (ties: the closer side). See
    /// `ShelfBook.returnShelf`.
    func parkBack(_ window: WindowRef, id: CGWindowID, size: ScreenSize, frame: ScreenRect? = nil,
                  shown: ScreenSize? = nil, on display: DisplayInfo) {
        let zones = ShelfSide.allCases.compactMap { zone(for: ShelfKey(display: display.identity.key, side: $0)) }
        let centre = frame?.midX ?? display.frame.midX
        let closer = zones.min { abs($0.rect.midX - centre) < abs($1.rect.midX - centre) }.flatMap { ShelfSide(zone: $0.id) }
        guard let key = book.returnShelf(for: id, on: display.identity.key, available: zones.compactMap { ShelfSide(zone: $0.id) },
                                         closerSide: closer),
              let zone = zones.first(where: { $0.id == key.side.zone }) else {
            NSSound.beep()
            return
        }
        park(window, id: id, size: size, in: zone, on: display, at: book.lastIndex(of: id), shown: shown ?? frame?.size)
    }

    /// A window left its shelf (dragged elsewhere, moved by a command). The others stay put. A
    /// hidden one comes back at its card, or at `comingBackAt` (a stagger, a tear-out).
    func release(_ id: CGWindowID, comingBackAt place: ScreenRect? = nil) {
        stopAnimation(id)
        guard let pid = member(id)?.pid, let key = book.shelf(of: id) else { return }
        // Its record is made before the book forgets its size from before the shelf.
        unwatch(id, comingBackAt: place)
        book.release(id)
        miniPlayers?.left(window: id, pid: pid)
        Log.shelf.debug("release window \(id, privacy: .public)")
        scheduleLayout(key)
    }

    /// For keyboard commands, which know the window through Accessibility: by its window number
    /// when known, else by pid and frame (±2 pt).
    func release(pid: pid_t, windowID: CGWindowID?, frame: ScreenRect) {
        if let windowID, book.shelf(of: windowID) != nil {
            release(windowID)
            return
        }
        for member in book.allMembers where member.pid == pid {
            if let bounds = WindowServer.bounds(of: member.window), Snapping.matches(bounds, frame, tolerance: 2) {
                release(member.window)
                return
            }
        }
    }

    /// The user resized a window. A shelved one keeps that size on its shelf while it still stands
    /// on the shelf by the same rule as the layout's (`ShelfStrip.stillOnShelf`: its outer top
    /// corner in the strip, so a window widened past the strip stays; SPEC §6 "Hand resize");
    /// otherwise it leaves.
    func resized(_ id: CGWindowID, to frame: ScreenRect) {
        guard let key = book.shelf(of: id) else { return }
        if isRevealed(key, id), shelved[id]?.tab != nil {
            // Sized by hand while out of its tab: it stays out exactly there, and comes out at this
            // size next time. (It sits beside the lane, so its centre says nothing about the shelf.)
            handPlaced(id, at: frame)
            return
        }
        guard let zone = zone(for: key),
              ShelfStrip.stillOnShelf(frame, strip: zone.rect, side: key.side, lastPlaced: nil) else {
            release(id)
            return
        }
        // Its size there from now on; it stays where it is, and only neighbours it now overlaps
        // move aside.
        shelved[id]?.shelfSize = shelfSize(frame.size, on: key)
        // The slot keeps its top where the user left it: a stack's top is its first card's, so a
        // card further down counts back by its cascade step.
        if shelved[id]?.tab == nil, let slot = book.slots(of: key).first(where: { $0.contains { $0.window == id } }),
           let first = slot.first, let index = slot.firstIndex(where: { $0.window == id }) {
            shelved[first.window]?.columnTop = frame.minY - Double(index) * ShelfStrip.stackOffset
        }
        strips[key, default: StripState()].anchor = id
        scheduleLayout(key)
    }

    // MARK: Changes around the shelves

    /// The setup assistant closed: lay out what waited.
    func resumeAfterSetup() {
        let waited = strips.filter(\.value.waitsForSetup).map(\.key)
        for key in waited { strips[key]?.waitsForSetup = false }
        for key in waited { scheduleLayout(key) }
        layoutAll()
    }

    /// Displays or monitor settings changed: lay every shelf out again.
    func layoutAll() {
        for key in book.shelves.keys { scheduleLayout(key) }
    }

    /// Displays came or went (call after `model.refreshDisplays()` and before `layoutAll()`).
    /// `disconnected`: displays not connected now, missing briefly or for good. A window called
    /// out on a mirror tab of such a display is on a remaining display already: that reveal ends.
    /// Their shelves are not touched here: they wait while the display is missing briefly, and
    /// one gone for good has its tabs carried (`displaysGone`, called by `SystemTransitions`).
    func displaysChanged(disconnected: Set<String>) {
        // Only the windows called out on such a display's mirror tabs; everything else stays out.
        for (key, _) in strips {
            for id in revealedWindows(key) where revealHost(key, id).map(disconnected.contains) ?? false { endReveal(key, id) }
        }
        for (id, window) in shelved where window.mirrorOrigin.map({ disconnected.contains($0.host) }) ?? false {
            shelved[id]?.mirrorOrigin = nil
        }
        rebuildMirrors()
    }

    /// ⌃⇧F3 (SPEC §8): every shelved window goes behind a tab, or all come back to the column.
    func toggleFocusMode() {
        let on = !model.config.focusMode
        model.setFocusMode(on)
        Log.shelf.notice("focus mode \(on ? "on" : "off", privacy: .public)")
        if !on { for key in strips.keys { clearReveal(key) } }
        layoutAll()
        onChange?()
    }

    /// An app quit: its windows are gone, so nothing needs to come back on screen.
    private func appQuit(_ pid: pid_t) {
        let gone = book.allMembers.filter { $0.pid == pid }.map(\.window)
        for id in gone { forgetState(id) }
        windows.appQuit(pid, windows: gone)
        miniPlayers?.appQuit(pid)
        for key in book.release(pid: pid) { scheduleLayout(key) }
        // Owed windows of that app are gone too; the next pass confirms it.
        if ledger.owed.records.contains(where: { $0.pid == pid }) { Task { await resumeFromRecord(force: true) } }
    }

    /// An app was hidden (⌘H): its shelf windows' strips are laid out, which takes them off.
    private func appHidden(_ pid: pid_t) {
        unpin(pid: pid)
        for key in Set(book.allMembers.filter { $0.pid == pid }.compactMap { book.shelf(of: $0.window) }) { scheduleLayout(key) }
    }

    /// A shelved window was minimized: its strip is laid out, which takes it off (SPEC §6).
    private func windowMinimized(_ id: CGWindowID) {
        shelved[id]?.isMinimized = true
        if let key = book.shelf(of: id) { scheduleLayout(key) }
    }

    // MARK: Watching and forgetting

    /// Forgets everything kept about a window except its Accessibility element and observer: one
    /// cleanup for every way off a shelf, so none forgets less than another. The book is the
    /// caller's; a hidden one is owed a way back by `unwatch`, not here.
    func forgetState(_ id: CGWindowID) {
        if hover?.window == id { hover = nil }
        // ⇧F3 puts it back at this top (the book keeps it after it left, with the shelf).
        if let top = shelved[id]?.columnTop ?? shelved[id]?.tabTop { book.noteTop(top, of: id) }
        shelved[id] = nil
        leaveTabGroup(id)
        for (key, strip) in strips {
            if isRevealed(key, id) { endReveal(key, id) }
            if strip.anchor == id { strips[key]?.anchor = nil }
        }
        motion.cancel(id)
        traffic.finished(id)
        minimums.forget(id)
        ledger.cameBack(id)
    }

    /// Takes a window off every list (the book is the caller's). Whatever takes a window off its
    /// shelf, a hidden one is owed a way back at once (in the ledger and the record file) and the
    /// worker brings it back at its card, or at `comingBackAt`. A keyboard command that moves the
    /// window waits for that first (`finishReturns`).
    func unwatch(_ id: CGWindowID, comingBackAt place: ScreenRect? = nil) {
        var owed: (record: ShelfRecord, ref: WindowRef?)?
        // Hidden is owed, whatever the window server shows right now (fact 166): a window already
        // on screen is simply let go by the pass that reads its own frame.
        if ledger.isHidden(id) {
            if var record = record(for: id) {
                if let place { record.card = place }
                owed = (record, windows.ref(of: id))
            } else {
                // Cannot happen (a hidden window always has a card, a shelf and a process); if it
                // does, the stray rescue is what is left.
                Log.safety.fault("window \(id, privacy: .public) leaves out of sight without a record")
            }
        }
        forgetState(id)
        windows.unwatch(id)
        if let owed { owe(owed.record, ref: owed.ref) }
    }

    /// Waits until a window owed a way back had its try (a command about to move it must not be
    /// overtaken by its return).
    func finishReturns(for id: CGWindowID?) async {
        guard let id, ledger.isOwed(id) else { return }
        await resumeFromRecord(force: true)
    }
}
