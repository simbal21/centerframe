import AppKit
import CenterFrameCore

/// The mouse over the shelves (SPEC §6, §7).
/// - A window brought out of its tab (not one pinned by a click) goes back once the mouse has left it and its tab (32 pt
///   margin) for 0.35 s (`RevealHold`).
/// - A click inside a revealed window gives it the keyboard.
/// Clicks have one global monitor. Mouse moves have their own, there only while something follows the
/// mouse (a window out of its tab, an open fan, a lane called back): every move over any app wakes
/// CenterFrame while it listens, so it does not listen otherwise (MACOS.md facts 33, 44). Work at
/// most every 25 ms, with a trailing check so the last move counts.
@MainActor
final class ShelfMouse {
    private let model: AppModel
    private let shelves: ShelfController
    /// Every (throttled) mouse move, for the tabs' auto-hide: same monitor, no second one.
    var onMouseMoved: ((ScreenPoint) -> Void)?
    /// A click in another app (global events never include CenterFrame's own windows): a group
    /// name being edited is kept and the field closes.
    var onMouseDown: (() -> Void)?
    /// A left click in another app or the Dock, where (an app opened from the Dock may open its tab).
    var onLeftClick: ((ScreenPoint) -> Void)?
    /// The left button let go in another app (a close button acts on mouse-up).
    var onLeftRelease: (() -> Void)?

    /// The last left mouse-down landed on a revealed window (or its edge): a move or resize by hand may follow.
    private var downOnRevealed = false
    private var monitor: Any?
    private var moveMonitor: Any?
    /// Whether the tabs follow the mouse now (`TabLaneController.needsMouseMoves`).
    var tabsNeedMoves: (() -> Bool)?
    /// Esc ended the window drag that is going on: its drop decides nothing (`DragController`).
    var dragCancelled: (() -> Bool)?
    private var lastCheck = Date.distantPast
    private var trailing: Task<Void, Never>?
    private let ownPID = ProcessInfo.processInfo.processIdentifier

    /// Per window hovered out: its pending going back.
    private var concealing: [CGWindowID: Task<Void, Never>] = [:]

    init(model: AppModel, shelves: ShelfController) {
        self.model = model
        self.shelves = shelves
    }

    func start() {
        guard monitor == nil else { return }
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .leftMouseUp]) { [weak self] event in
            let type = event.type
            MainActor.assumeIsolated { self?.handle(type) }
        }
        updateMoves()
    }

    /// Listens to mouse moves exactly while something follows the mouse.
    func updateMoves() {
        let needed = monitor != nil && (!concealing.isEmpty || tabsNeedMoves?() == true
            || shelves.strips.values.contains { $0.reveal != nil } || shelves.sideTabs().contains { $0.isOut && !$0.isPinned })
        if needed, moveMonitor == nil {
            moveMonitor = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) { [weak self] _ in
                MainActor.assumeIsolated { self?.handle(.mouseMoved) }
            }
            // The mouse may have left already, before anything listened.
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.moveMonitor != nil else { return }
                    self.moved(to: self.mouse)
                }
            }
        } else if !needed, let old = moveMonitor {
            NSEvent.removeMonitor(old)
            moveMonitor = nil
            trailing?.cancel()
            trailing = nil
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if let moveMonitor { NSEvent.removeMonitor(moveMonitor) }
        moveMonitor = nil
        trailing?.cancel()
        trailing = nil
        for task in concealing.values { task.cancel() }
        concealing.removeAll()
    }

    private var mouse: ScreenPoint { MouseLocation.topLeft }

    private func handle(_ type: NSEvent.EventType) {
        switch type {
        case .leftMouseDown, .rightMouseDown:
            onMouseDown?()
            // A click inside a revealed window is when it takes the keyboard (hovering never does).
            downOnRevealed = false
            if type == .leftMouseDown {
                onLeftClick?(mouse)
                // Any click while a window is out: it keeps the keyboard where the user clicked.
                shelves.noteClickWhileOut()
                let tabs = shelves.sideTabs().filter(\.isOut)
                // Only a click that really lands on the window counts: another window may stand in
                // front of it there (a pinned window the user put another window over). Taking the
                // click for the window behind brought it in front of the one clicked (maintainer,
                // 2026-11-11). The window server tells which window is in front at the point.
                let near = tabs.filter { $0.out.insetBy(dx: -8, dy: -8).contains(mouse) }
                let front = near.isEmpty ? nil : WindowServer.window(at: mouse, excludingPID: ownPID)?.id
                func reaches(_ tab: SideTab) -> Bool { front == tab.window || (front == nil && !tab.out.contains(mouse)) }
                downOnRevealed = near.contains(where: reaches)
                if let tab = near.first(where: { $0.out.contains(mouse) && front == $0.window }) {
                    shelves.activate(tab.window, rememberFront: true)
                }
            }
        case .leftMouseUp:
            onLeftRelease?()
            // A resize or drag just ended: the mouse may be outside by now, and no move will tell us.
            // The window was moved or resized by hand: that is where it stays while out.
            let hand = downOnRevealed
            downOnRevealed = false
            for tab in shelves.sideTabs() where tab.isOut && hand {
                if let bounds = WindowServer.bounds(of: tab.window),
                   !Snapping.matches(bounds, shelves.outFrame(of: tab.window) ?? tab.out, tolerance: 1),
                   // Dragged to another display: the drop decides (`DragDrop`, 60 ms later), and the old
                   // lane must not pull the window back meanwhile.
                   dragCancelled?() == true || Displays.display(for: bounds, in: shelves.model.displays)?.identity.key == tab.host {
                    shelves.handPlaced(tab.window, at: bounds)
                }
            }
            if shelves.reactsToMouse {
                concealIfLeft(mouse)
            }
        case .mouseMoved:
            let now = Date()
            guard now.timeIntervalSince(lastCheck) >= 0.025 else {
                if trailing == nil {
                    trailing = Task { [weak self] in
                        try? await Task.sleep(for: .milliseconds(30))
                        guard let self, !Task.isCancelled else { return }
                        self.trailing = nil
                        self.lastCheck = Date()
                        self.moved(to: self.mouse)
                    }
                }
                return
            }
            lastCheck = now
            moved(to: mouse)
        default:
            break
        }
    }

    private func moved(to point: ScreenPoint) {
        onMouseMoved?(point)
        defer { updateMoves() }
        // A button held (a drag, a resize) or setup open: nothing goes back now.
        guard shelves.reactsToMouse else { return }
        concealIfLeft(point)
    }

    // MARK: Windows out of their tab

    /// Whether a revealed window stays out: the buffer margin, a button down, another window of
    /// the same app under the mouse (dropdowns, popovers, sheets) or a menu of that app open.
    private func keepsRevealed(_ tab: SideTab, at point: ScreenPoint) -> Bool {
        // Where it really stands: its app may keep it larger than asked (its minimum).
        let window = shelves.outFrame(of: tab.window).map { $0.union(tab.out) } ?? tab.out
        // A member of a tab group: its own tab and the group tab while the fan is open, else the group tab.
        let area = shelves.revealArea?(tab) ?? tab.tab
        let near = RevealHold.keepRevealed(mouse: point, tab: area, window: window, buttonDown: NSEvent.pressedMouseButtons != 0,
                                           overSameAppWindow: false, menuOpen: false)
        if near { return true }
        let holds = WindowServer.revealHolds(pid: tab.pid, at: point, revealed: window, isMember: { self.shelves.isShelved($0) })
        return RevealHold.keepRevealed(mouse: point, tab: area, window: window, buttonDown: false,
                                       overSameAppWindow: holds.window, menuOpen: holds.menu)
    }

    private func concealIfLeft(_ point: ScreenPoint) {
        let out = shelves.sideTabs().filter(\.isOut)
        for (id, task) in concealing where !out.contains(where: { $0.window == id && !$0.isPinned }) {
            task.cancel()
            concealing[id] = nil
        }
        for tab in out {
            let key = tab.key, id = tab.window
            // Pinned by a click: only another click on its tab puts it away (SPEC §7 "Pinned").
            if tab.isPinned || keepsRevealed(tab, at: point) {
                concealing[id]?.cancel()
                concealing[id] = nil
                continue
            }
            guard concealing[id] == nil else { continue }
            // Its picture is taken when it goes back: the window list that needs is asked for now, while
            // it waits anyway, so it leaves without a pause (about 0.1 s, device log 2026-12-23).
            ShareableContent.warm(for: RevealHold.delay)
            // Away for RevealHold.delay (0.35 s); small moves never restart it. A button held down
            // (a resize) postpones it; the check repeats only while this task is pending.
            concealing[id] = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(Int(RevealHold.delay * 1000)))
                while NSEvent.pressedMouseButtons != 0, !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(100))
                }
                guard let self, !Task.isCancelled else { return }
                self.concealing[id] = nil
                guard let now = self.shelves.sideTabs().first(where: { $0.window == id && $0.isOut }),
                      !now.isPinned, !self.keepsRevealed(now, at: self.mouse),
                      self.shelves.strips[key]?.reveal?.window == id else { return }
                self.shelves.setRevealedWindow(key, nil)
            }
        }
    }
}
