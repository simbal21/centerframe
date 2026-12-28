import AppKit
import CenterFrameCore

/// Watches mouse drags system-wide, shows the zone lines while a window is moved or resized on a
/// managed monitor, and places the window on release (SPEC §4); on the MacBook alone it shows
/// the drop box (SPEC §11).
///
/// Cost model: a plain click does nothing at all. Only once the button is down *and* the cursor
/// has moved a few points does CenterFrame ask the window server (one cheap query, no messages to
/// other apps) which window is under the cursor. System UI such as the Dock and Mission Control
/// ends the gesture right there. The window's Accessibility element is looked up only on release,
/// and only when there is something to do. This keeps Mission Control, the Dock and every other
/// app free of extra Accessibility traffic.
///
/// Global event monitors only observe events; they cannot change or swallow them.
@MainActor
final class DragController {
    /// Plain values copied out of an NSEvent, so they can cross into the main actor.
    private struct EventInfo {
        let type: NSEvent.EventType
        let location: ScreenPoint
        let keyCode: UInt16
        let modifiers: NSEvent.ModifierFlags
    }

    struct Target {
        enum Kind { case fill, keepSize, resize }
        let display: DisplayInfo
        /// nil for resizes.
        let zone: Zone?
        /// Where the window ends up.
        let rect: ScreenRect
        let kind: Kind
        /// Released in a monitor's drop box: the window becomes a tab (SPEC §6).
        var asTab = false
    }

    /// What the overlay currently shows, so unchanged drag events don't redraw it.
    struct OverlayState: Equatable {
        let displayKey: String
        let highlighted: ZoneID?
    }

    /// Escape cancels a snap.
    private static let escapeKeyCode: UInt16 = 53
    /// Where tracking began: a drag that goes far without the window moving is not a window move
    /// (`DragTracker.shouldGiveUp`, MACOS.md fact 45).
    private var trackStartCursor = ScreenPoint(x: 0, y: 0)
    private var trackStartTime = Date.distantPast
    /// macOS's own edge-tiling setting is re-read at most this often (fact 49).
    private static let edgeTilingRefreshInterval: TimeInterval = 10

    let model: AppModel
    let overlay: OverlayController
    let worker: WindowWorker
    private let ownPID = ProcessInfo.processInfo.processIdentifier

    private var monitor: Any?
    /// Esc, ⌘ and ⌥ during a drag: there only while one runs, so typing never wakes CenterFrame's
    /// main thread (MACOS.md fact 33).
    private var keyMonitor: Any?
    var tracker = DragTracker() { didSet { publishDetent() } }
    /// The window being dragged, from the window server; nil until the drag started.
    var hit: WindowServer.Hit? { didSet { publishDetent() } }
    /// True once this gesture was looked at (moved far enough with the button down).
    private var lookedUp = false
    /// Esc ended this drag; until the next mouse-down.
    private(set) var wasCancelled = false
    /// `dragStep`: when the last step ran, and the one that waits.
    private var lastStep: TimeInterval = 0
    private var laterStep: Task<Void, Never>?
    var buttonDown = false { didSet { publishDetent() } }
    var cursor = ScreenPoint(x: 0, y: 0)
    var downPoint = ScreenPoint(x: 0, y: 0) { didSet { publishDetent() } }
    /// What the detent tap was last given (`publishDetent`).
    private var publishedDetent: (gesture: DragSnapshot.Gesture?, tracking: Bool, down: ScreenPoint)?
    var modifiers: NSEvent.ModifierFlags = []
    var target: Target?
    var shown: OverlayState?
    /// F3 pressed during this drag: the window takes the whole zone on drop.
    var fillOnDrop = false
    /// The window's latest frame from the window server.
    var liveFrame: ScreenRect?
    /// A shelf window's strip: its size from before the shelf comes back once the cursor leaves it.
    private var restoreOutside: ScreenRect?
    /// A shelved window the dragged one is held over (SPEC §6 "Stacks").
    struct StackCandidate {
        let id: CGWindowID
        /// Where the cursor was when the hold began: it must stay within `stackHoldStillness`.
        let anchor: ScreenPoint
        let since: Date
        /// Held long enough: a drop now stacks (the outline pulses).
        var armed = false
    }
    var stackCandidate: StackCandidate?
    private var lastEdgeTilingRefresh = Date.distantPast

    /// Side zones are shelves; set by the app delegate.
    var shelves: ShelfController?
    /// The drop boxes while a window is dragged (SPEC §4, §11), one per side.
    let dropBoxes: [ShelfSide: DropBoxController] = [.left: DropBoxController(side: .left), .right: DropBoxController(side: .right)]
    /// Whether a window is being moved, on every drag step; the tab lanes step aside meanwhile.
    var onWindowMove: ((Bool) -> Void)?

    init(model: AppModel, overlay: OverlayController, worker: WindowWorker) {
        self.model = model
        self.overlay = overlay
        self.worker = worker
    }

    func start() {
        guard monitor == nil else { return }
        monitor = watch([.leftMouseDown, .leftMouseDragged, .leftMouseUp])
    }

    private func watch(_ events: NSEvent.EventTypeMask) -> Any? {
        NSEvent.addGlobalMonitorForEvents(matching: events) { [weak self] event in
            // Prefer the CoreGraphics location: it is already in top-left coordinates.
            let cgLocation = event.cgEvent?.location
            let appKitLocation = NSEvent.mouseLocation
            let info = (type: event.type, keyCode: event.type == .keyDown ? event.keyCode : 0,
                        modifiers: event.modifierFlags)
            MainActor.assumeIsolated {
                guard let self else { return }
                let location = cgLocation.map { ScreenPoint($0) }
                    ?? Coordinates.flipped(ScreenPoint(appKitLocation), primaryHeight: self.model.primaryHeight)
                self.handle(EventInfo(type: info.type, location: location, keyCode: info.keyCode, modifiers: info.modifiers))
            }
        }
    }

    private func handle(_ event: EventInfo) {
        modifiers = event.modifiers
        switch event.type {
        case .leftMouseDown:
            reset()
            wasCancelled = false
            buttonDown = true
            cursor = event.location
            downPoint = event.location
        case .leftMouseDragged:
            guard buttonDown else { return }
            cursor = event.location
            dragStep()
        case .leftMouseUp:
            // The last step may still wait: the drop goes by where the mouse really was.
            if laterStep != nil { mouseDragged() }
            mouseUp()
        case .keyDown where event.keyCode == Self.escapeKeyCode:
            guard tracker.phase != .idle else { return }
            tracker.cancel()
            wasCancelled = true
            clearTarget()
            syncDropBox()
            reportWindowMove(tracker.isMoving)
        case .flagsChanged:
            if tracker.isMoving || tracker.resizeStart != nil { updateTarget() }
        default:
            break
        }
    }

    // MARK: Gesture

    /// At most one step per refresh of a 120 Hz display, the last one always: a mouse reports up to
    /// 1000 times a second, and every step asks the window server and works out zones and bands.
    private func dragStep() {
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastStep < 0.007 else {
            lastStep = now
            mouseDragged()
            return
        }
        guard laterStep == nil else { return }
        laterStep = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(7))
            guard let self, !Task.isCancelled else { return }
            self.laterStep = nil
            self.lastStep = ProcessInfo.processInfo.systemUptime
            if self.buttonDown { self.mouseDragged() }
        }
    }

    private func mouseDragged() {
        if !lookedUp {
            guard Self.distance(cursor, downPoint) >= DragTracker.startDistance else { return }
            lookedUp = true
            beginDrag()
        }
        guard let hit else { return }
        switch tracker.phase {
        case .pending, .moving, .resizing: break
        case .idle, .ignored: return
        }

        // The window server moves and resizes windows live; Accessibility lags during a drag.
        guard let frame = WindowServer.bounds(of: hit.id) else {
            Log.drag.debug("drag: no window-server bounds for \(hit.id, privacy: .public)")
            return
        }
        liveFrame = frame
        let before = tracker.phase
        tracker.mouseDragged(windowFrame: frame)
        if case .moving = tracker.phase, before != tracker.phase {
            // A shelf window moved within its strip keeps its shelf size (SPEC §6 "Leaves"): its
            // size from before the shelf comes back only once the cursor leaves the strip.
            if let strip = shelves?.columnStrip(of: hit.id), strip.contains(cursor) {
                restoreOutside = strip
            } else {
                restoreOnDragOut(frame)
            }
        }
        if let strip = restoreOutside, !strip.contains(cursor) {
            restoreOutside = nil
            restoreOnDragOut(frame)
        }
        if tracker.phase != before {
            Log.drag.debug("drag phase \(String(describing: self.tracker.phase), privacy: .public) frame \(String(describing: frame), privacy: .public) cursor \(self.cursor.x, privacy: .public),\(self.cursor.y, privacy: .public)")
        }

        // A size change counts as a resize only when the drag started at the window's border;
        // a title-bar drag that un-zooms a window also changes its size, and is still a move:
        // lines, dock, shelf and drop box as for any move (SPEC §4).
        if let start = tracker.resizeStart, !Snapping.isOnResizeBorder(downPoint, of: start) {
            if DragTracker.isUnzoom(from: start, to: frame) {
                Log.drag.debug("drag: title-bar drag that un-zoomed the window, treated as a move")
                // Measured from the original mouse-down, as the detent tap does (B3).
                tracker.mouseDown(windowFrame: DragTracker.rebasedStart(now: frame, cursor: cursor, down: downPoint))
                trackStartCursor = cursor
                trackStartTime = Date()
                return
            }
            Log.drag.debug("drag cancelled: size changed but the drag did not start at the border (down \(self.downPoint.x, privacy: .public),\(self.downPoint.y, privacy: .public) start \(String(describing: start), privacy: .public))")
            tracker.cancel()
            clearTarget()
            return
        }
        // The cursor went far, yet the window stayed put: text selection, a slider, a tab drag ...
        // Measured from where tracking began and only after a short while: on a quick grab the
        // first drag event already arrives 30 pt away, before the window server moved the window.
        if case .pending = tracker.phase,
           DragTracker.shouldGiveUp(cursorTravel: Self.distance(cursor, trackStartCursor),
                                    elapsed: Date().timeIntervalSince(trackStartTime)) {
            Log.drag.debug("drag cancelled: cursor moved \(Self.distance(self.cursor, self.trackStartCursor), privacy: .public) pt in \(Date().timeIntervalSince(self.trackStartTime), privacy: .public) s, window still \(String(describing: frame), privacy: .public)")
            tracker.cancel()
            return
        }
        updateTarget()
        updateStackCandidate()
    }

    /// Stacks (SPEC §6) happen on purpose only: the cursor held still on a shelved window's title-bar
    /// band for a moment shows the stack ring; only then does a drop stack.
    private func updateStackCandidate() {
        guard let shelves, let hit, tracker.isMoving, !modifiers.contains(.command), target?.asTab != true,
              let id = stackBandTarget(at: cursor, excluding: hit.id, shelves: shelves) else {
            cancelStackCandidate()
            return
        }
        if let candidate = stackCandidate, candidate.id == id,
           ShelfStrip.isHeldStill(cursor, since: candidate.anchor) { return }
        cancelStackCandidate()
        let since = Date()
        stackCandidate = StackCandidate(id: id, anchor: cursor, since: since)
        DispatchQueue.main.asyncAfter(deadline: .now() + ShelfStrip.stackHoldDelay) { [weak self] in
            guard let self, let candidate = self.stackCandidate, candidate.id == id, candidate.since == since,
                  ShelfStrip.isHeldStill(self.cursor, since: candidate.anchor),
                  let found = self.shelves?.placement(of: id) else { return }
            self.stackCandidate?.armed = true
            self.shelves?.setHover((found.key, id))
            self.shelves?.animator?.pulseHighlight()
        }
    }

    /// A plain click on a back card's title band also brings it to the front.
    func bringBackCardToFront(at point: ScreenPoint) {
        guard let shelves else { return }
        let hitCard = shelves.stackCards().last { card in
            !card.isFront && point.x >= card.frame.minX && point.x <= card.frame.maxX
                && point.y >= card.frame.minY && point.y <= card.frame.minY + ShelfStrip.stackOffset
        }
        // Only when the click lands on that card, not on another window standing in front of it.
        guard let hitCard, WindowServer.window(at: point, excludingPID: ownPID)?.id == hitCard.window else { return }
        Log.shelf.debug("stack card: bring \(hitCard.window, privacy: .public) to front")
        shelves.bringToFrontOfStack(hitCard.window)
    }

    func cancelStackCandidate() {
        if stackCandidate?.armed == true { shelves?.setHover(nil) }
        stackCandidate = nil
    }

    /// The front card of the stack (or lone card) whose title-bar band is under the point.
    private func stackBandTarget(at point: ScreenPoint, excluding dragged: CGWindowID, shelves: ShelfController) -> CGWindowID? {
        guard let id = shelves.stackTarget(at: point, excluding: dragged),
              let front = shelves.placement(of: id)?.placement.frame else { return nil }
        // Back cards sit above the front card, so one test covers both.
        return point.y <= front.origin.y + ShelfStrip.stackOffset ? id : nil
    }

    /// Restore on drag-out (SPEC §13, F10 rule): a window CenterFrame resized (shelf, zone fill,
    /// F3, halves ...) and still sitting where CenterFrame left it gets its earlier size back as
    /// soon as the user starts dragging it away (a shelf window: once the cursor leaves its strip),
    /// under the cursor. Not with ⌘ (free drag).
    private func restoreOnDragOut(_ frame: ScreenRect) {
        // Compare with the frame at mouse-down: by now the window server has already moved the
        // window a few points (or many, on a quick flick), so the live frame no longer matches.
        guard let hit, !modifiers.contains(.command),
              let previous = SizeMemory.shared.take(hit.id, current: hit.frame) else { return }
        rebaseForRestore(previous: previous, current: frame)
        Task {
            guard let window = await findWindow(hit, matching: frame) else { return }
            // The drag went on while the window was looked up: place it under the cursor as it is now.
            guard self.hit?.id == hit.id, case .moving = tracker.phase else { return }
            let rect = rebaseForRestore(previous: previous, current: liveFrame ?? frame)
            await worker.setFrame(window, to: rect)
        }
    }

    /// The restored frame under the current cursor. Moving continues as if the drag had started
    /// with that size, so docking and the sticky edges measure from the right frame.
    @discardableResult
    private func rebaseForRestore(previous: ScreenSize, current: ScreenRect) -> ScreenRect {
        let rect = Restore.dragOutRect(current: current, previous: previous, cursor: cursor).alignedToPoints()
        tracker.rebaseMove(start: DragTracker.rebasedStart(now: rect, cursor: cursor, down: downPoint))
        Log.drag.debug("restore on drag-out: \(self.hit?.id ?? 0, privacy: .public) to \(String(describing: rect), privacy: .public)")
        return rect
    }

    /// Called once per real drag (never for plain clicks): find the window under the cursor.
    private func beginDrag() {
        guard model.isTrusted, !model.isPausedForSetup else {
            tracker.mouseDown(windowFrame: nil)
            return
        }
        // Window server first: Dock, Mission Control and system UI end the gesture before
        // anything else runs.
        // Mission Control shows extra screen-sized Dock windows: drags there are not ours.
        let windows = WindowServer.snapshot()
        let missionControl = MissionControl.check(in: windows)
        if missionControl.showing {
            Log.drag.notice("drag ignored: Mission Control showing (count \(missionControl.count, privacy: .public), baseline \(missionControl.baseline.map(String.init) ?? "?", privacy: .public))")
            tracker.mouseDown(windowFrame: nil)
            return
        }
        guard let found = draggedWindow(in: windows) else {
            tracker.mouseDown(windowFrame: nil)
            return
        }
        // Cheap enough once per real window drag; picks up Dock or resolution changes.
        model.refreshDisplays()
        if Date().timeIntervalSince(lastEdgeTilingRefresh) > Self.edgeTilingRefreshInterval {
            model.refreshEdgeTiling()
            lastEdgeTilingRefresh = Date()
        }
        guard model.hasActiveDisplay || model.displays.contains(where: dropBoxApplies) else {
            tracker.mouseDown(windowFrame: nil)
            return
        }
        hit = found
        if keyMonitor == nil { keyMonitor = watch([.keyDown, .flagsChanged]) }
        shelves?.draggingWindow = found.id
        trackStartCursor = cursor
        trackStartTime = Date()
        liveFrame = found.frame
        tracker.mouseDown(windowFrame: found.frame)
        Log.drag.debug("drag start at \(self.downPoint.x, privacy: .public),\(self.downPoint.y, privacy: .public) window \(found.id, privacy: .public) \(String(describing: found.frame), privacy: .public)")
    }

    /// The dragged window. Usually the one under the mouse-down point, but after a fast flick it
    /// has already left that point and the window below shows there. The dragged window is in
    /// front, so of the windows under the mouse-down point and under the cursor, take the front one.
    private func draggedWindow(in windows: WindowServer.Snapshot) -> WindowServer.Hit? {
        let atDown = WindowServer.window(at: downPoint, excludingPID: ownPID, in: windows)
        guard let atCursor = WindowServer.window(at: cursor, excludingPID: ownPID, in: windows) else { return atDown }
        guard let atDown else { return atCursor }
        return atCursor.order < atDown.order ? atCursor : atDown
    }


    /// Sticky edges (SPEC §4): hands the drag to the detent tap, which runs on its own thread
    /// (MACOS.md fact 161) and computes the position there (Core `DragSnapshot.detent`). Called on
    /// every change of the gesture; does something only when the gesture, the button or the
    /// mouse-down point changed. The zones are read when a move or resize begins.
    private func publishDetent() {
        let gesture: DragSnapshot.Gesture?
        switch tracker.phase {
        case let .moving(start): gesture = .moving(start: start)
        case let .resizing(start): gesture = .resizing(start: start)
        case .idle, .pending, .ignored: gesture = nil
        }
        let tracking = buttonDown && hit != nil
        if let last = publishedDetent, last.gesture == gesture, last.tracking == tracking, last.down == downPoint { return }
        publishedDetent = (gesture, tracking, downPoint)
        guard gesture != nil else {
            DetentTap.shared.publish(DragSnapshot(down: downPoint))
            return
        }
        var zones: [String: [Zone]] = [:], drawn: [String: [Zone]] = [:]
        for display in model.displays where !model.isTabsOnly(display) {
            guard case let .success(layout)? = model.layout(for: display) else { continue }
            zones[display.identity.key] = layout.zones
            drawn[display.identity.key] = lines(layout, on: display)
        }
        DetentTap.shared.publish(DragSnapshot(gesture: gesture, tracking: tracking, down: downPoint, displays: model.displays,
                                              zones: zones, lines: drawn, edgeTilingIsOn: model.edgeTilingIsOn))
    }

    /// Whether macOS' own edge tiling acts at `cursor`: it is on and the cursor is at the very
    /// edge of `display`'s screen (not toward a neighbour). CenterFrame steps aside there (SPEC §4).
    func macOSTilesAt(_ cursor: ScreenPoint, on display: DisplayInfo) -> Bool {
        model.edgeTilingIsOn && EdgeTiling.isAtScreenEdge(
            cursor, of: display.frame, neighbours: model.displays.filter { $0.identity != display.identity }.map(\.frame))
    }

    /// F3 while a window is being dragged on a managed monitor: it will take the whole zone on
    /// drop. Returns false otherwise, so F3 keeps its normal meaning.
    func f3Pressed() -> Bool {
        guard case .moving = tracker.phase,
              let display = Displays.display(at: cursor, in: model.displays), !model.isTabsOnly(display),
              case let .success(layout)? = model.layout(for: display),
              Snapping.zone(at: cursor, in: layout.zones) != nil else { return false }
        // A tick, so the key is felt to have counted (nothing changes on screen until the drop).
        if !fillOnDrop { Motion.haptic() }
        fillOnDrop = true
        updateTarget()
        return true
    }

    func reset() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        laterStep?.cancel()
        laterStep = nil
        stackCandidate = nil
        tracker = DragTracker()
        hit = nil
        shelves?.draggingWindow = nil
        lookedUp = false
        fillOnDrop = false
        liveFrame = nil
        restoreOutside = nil
        clearTarget()
        hideDropBoxes()
        reportWindowMove(false)
    }

    // MARK: Helpers

    /// The window's frame when this move started (before the drop changes anything).
    var dragStartFrame: ScreenRect? {
        if case let .moving(start) = tracker.phase { return start }
        return nil
    }

    static func distance(_ a: ScreenPoint, _ b: ScreenPoint) -> Double {
        ((a.x - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y)).squareRoot()
    }
}
