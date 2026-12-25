import AppKit
import CenterFrameCore

/// Runs Accessibility calls off the main thread, so a slow or hung app can never freeze the
/// menu bar, the overlay or the cursor handling.
actor WindowWorker {
    /// The system-wide element, only for asking which app and window have the keyboard focus.
    /// Never for hit tests on clicks: that made Mission Control lag (MACOS.md fact 8).
    private let systemWide: AXUIElement = {
        let element = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(element, AX.messagingTimeout)
        return element
    }()

    private let ownPID = ProcessInfo.processInfo.processIdentifier

    /// The movable Accessibility window of `pid` whose frame matches `frame`. Asks only that app,
    /// never the system-wide element, so clicks elsewhere (Dock, Mission Control) cost nothing.
    func window(pid: pid_t, matching frame: ScreenRect, windowID: CGWindowID?) -> WindowRef? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, AX.messagingTimeout)
        guard let windows = AX.attribute(app, "AXWindows") as? [AXUIElement] else { return nil }
        // Exact match by window number first: right even when two windows share a frame or
        // AXPosition is still stale right after a drag.
        if let windowID {
            for window in windows {
                if AX.windowID(of: window) == windowID, AX.isMovable(window) {
                    AXUIElementSetMessagingTimeout(window, AX.messagingTimeout)
                    return WindowRef(element: window, pid: pid, windowID: windowID)
                }
            }
        }
        var best: (element: AXUIElement, distance: Double)?
        for window in windows {
            guard let f = AX.frame(of: window) else { continue }
            let d = abs(f.minX - frame.minX) + abs(f.minY - frame.minY) + abs(f.width - frame.width) + abs(f.height - frame.height)
            if d < (best?.distance ?? .infinity) { best = (window, d) }
        }
        guard let best, best.distance <= 8, AX.isMovable(best.element) else { return nil }
        AXUIElementSetMessagingTimeout(best.element, AX.messagingTimeout)
        return WindowRef(element: best.element, pid: pid, windowID: windowID)
    }

    /// The movable Accessibility window of `pid` with exactly this window number (D6). Never a
    /// match by frame: a frame match could be another window of the app (fact 166 checks need the
    /// window itself). `answered` is false when the app did not answer at all (hung, fact 7), as
    /// opposed to answering without this window (another desktop, fact 140).
    func window(pid: pid_t, numbered windowID: CGWindowID) -> (answered: Bool, window: WindowRef?) {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, AX.messagingTimeout)
        guard let windows = AX.attribute(app, "AXWindows") as? [AXUIElement] else { return (false, nil) }
        for window in windows where AX.windowID(of: window) == windowID && AX.isMovable(window) {
            AXUIElementSetMessagingTimeout(window, AX.messagingTimeout)
            return (true, WindowRef(element: window, pid: pid, windowID: windowID))
        }
        return (true, nil)
    }

    /// The Accessibility subrole of `pid`'s window with this number (`AXStandardWindow` for an
    /// ordinary document window; panels, sheets and dialogs differ), nil when not found.
    func subrole(pid: pid_t, windowID: CGWindowID) -> String? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, AX.messagingTimeout)
        guard let windows = AX.attribute(app, "AXWindows") as? [AXUIElement] else { return nil }
        for window in windows where AX.windowID(of: window) == windowID {
            AXUIElementSetMessagingTimeout(window, AX.messagingTimeout)
            return AX.string(window, "AXSubrole")
        }
        return nil
    }

    /// Titles of an app's windows by window number, as far as the app tells. `windows` are the
    /// app's window-server windows; each Accessibility window is matched by its window number
    /// (D6), else by its frame (±3 pt) among the windows not matched yet, so two windows of one
    /// size never swap titles.
    func windowTitles(pid: pid_t, windows hits: [(id: CGWindowID, frame: ScreenRect)]) -> [CGWindowID: String] {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, AX.messagingTimeout)
        guard let windows = AX.attribute(app, "AXWindows") as? [AXUIElement] else { return [:] }
        var result: [CGWindowID: String] = [:]
        var unmatched: [(AXUIElement, String)] = []
        for window in windows {
            AXUIElementSetMessagingTimeout(window, AX.messagingTimeout)
            guard let title = AX.string(window, "AXTitle"), !title.isEmpty else { continue }
            if let id = AX.windowID(of: window), hits.contains(where: { $0.id == id }) {
                result[id] = title
            } else {
                unmatched.append((window, title))
            }
        }
        for (window, title) in unmatched {
            guard let frame = AX.frame(of: window),
                  let hit = hits.first(where: { result[$0.id] == nil && Snapping.matches($0.frame, frame, tolerance: 3) }) else { continue }
            result[hit.id] = title
        }
        return result
    }

    /// The focused window of the frontmost app, if it can be moved.
    func focusedWindow(frontPID: pid_t? = nil) -> WindowHit? {
        if let hit = accessibilityFocusedWindow() { return hit }
        // Accessibility's focus answer can be missing (an app slow to answer, a window it doesn't
        // report as focused). Fall back to the front app's front window from the window server.
        guard let pid = frontPID, pid != ownPID, let front = WindowServer.frontWindow(pid: pid),
              let ref = window(pid: pid, matching: front.frame, windowID: front.id) else {
            Log.ax.notice("no focused window to act on (front pid \(frontPID.map { "\($0)" } ?? "?", privacy: .public))")
            return nil
        }
        Log.ax.debug("focused window via window server: \(front.id, privacy: .public)")
        return WindowHit(window: ref, frame: front.frame)
    }

    private func accessibilityFocusedWindow() -> WindowHit? {
        guard let app = AX.element(systemWide, "AXFocusedApplication") else {
            Log.ax.debug("focus: no focused application")
            return nil
        }
        guard let window = AX.element(app, "AXFocusedWindow"), let pid = AX.pid(of: window), pid != ownPID else {
            Log.ax.debug("focus: no focused window")
            return nil
        }
        AXUIElementSetMessagingTimeout(window, AX.messagingTimeout)
        guard AX.isMovable(window), let frame = AX.frame(of: window) else {
            Log.ax.debug("focus: focused window not movable or no frame")
            return nil
        }
        return WindowHit(window: WindowRef(element: window, pid: pid, windowID: AX.windowID(of: window)), frame: frame)
    }

    /// The window's current frame. During a title-bar drag on macOS 27, AXPosition keeps the
    /// position from before the drag until the mouse goes up; the window server's bounds move live.
    func frame(of window: WindowRef) -> ScreenRect? {
        if let id = window.windowID, let live = WindowServer.bounds(of: id) { return live }
        return AX.frame(of: window.element)
    }

    /// Moves a window into a zone. If the app refuses the exact size (minimum sizes, size
    /// increments), the window is centered in the zone with the size the app accepted.
    /// `bounds`: where a window its app keeps larger than `zone` must stay; `screen`: the usable
    /// area, for one larger than `bounds` too.
    func snap(_ window: WindowRef, to zone: ScreenRect, within bounds: ScreenRect, screen: ScreenRect? = nil, remember: Bool = true) {
        // An app that doesn't answer the first read won't answer the rest either; don't wait on it.
        guard let before = AX.frame(of: window.element) else { return }
        defer { if remember { self.remember(window, before: before) } }
        AX.withoutEnhancedUI(pid: window.pid) {
            AX.setFrame(window.element, zone)
            var actual = AX.frame(of: window.element)
            // Coming from a smaller display, some apps still hold the window to that display's
            // size while they take in the move: one more try once they have.
            if let got = actual, got.width < zone.width - 1 || got.height < zone.height - 1 {
                Thread.sleep(forTimeInterval: 0.08)
                AX.setSize(window.element, zone.size)
                AX.setPosition(window.element, zone.origin)
                actual = AX.frame(of: window.element)
            }
            Log.ax.debug("snap to \(String(describing: zone), privacy: .public) got \(actual.map { "\($0)" } ?? "nil", privacy: .public)")
            if let actual, !Snapping.matches(actual, zone) {
                let placed = Snapping.placement(of: actual.size, in: zone, within: bounds).movedInside(screen ?? bounds)
                AX.setPosition(window.element, placed.origin)
            }
        }
    }

    /// Sets a window's frame to `rect` as is (guide-line drops). If the app keeps a larger size
    /// than asked, the window is moved back inside `bounds`.
    func move(_ window: WindowRef, to rect: ScreenRect, within bounds: ScreenRect, remember: Bool = true) {
        guard let before = AX.frame(of: window.element) else { return }
        defer { if remember { self.remember(window, before: before) } }
        AX.withoutEnhancedUI(pid: window.pid) {
            AX.setFrame(window.element, rect)
            if let actual = AX.frame(of: window.element), !Snapping.matches(actual, rect) {
                AX.setPosition(window.element, ScreenRect(origin: rect.origin, size: actual.size).movedInside(bounds).origin)
            }
        }
    }

    /// Restore on drag-out (F10 rule, SPEC §13): notes what CenterFrame just did to a window.
    private func remember(_ window: WindowRef, before: ScreenRect) {
        guard let after = AX.frame(of: window.element),
              let id = window.windowID ?? WindowServer.windowID(pid: window.pid, frame: before) else { return }
        SizeMemory.shared.record(id, before: before, after: after)
    }

    /// The frame as the app reports it right now. Right after CenterFrame moved or resized a
    /// window this is current, while the window server's bounds can still show the old frame.
    func reportedFrame(of window: WindowRef) -> ScreenRect? {
        AX.frame(of: window.element)
    }

    /// What a layout needs to know of a shelved window: its title (for its tab) and whether it
    /// is minimized (nil: the app did not answer).
    func details(of window: WindowRef) -> (title: String?, minimized: Bool?) {
        (AX.string(window.element, "AXTitle"), AX.bool(window.element, "AXMinimized"))
    }

    /// Brings a window out of sight back to `frame` (SPEC §9). Reads first: an app that does not
    /// answer that read will not answer the rest (fact 7), so it is not asked three times more.
    /// A window the app reports in sight on `displays` already is left where it is (the app's own
    /// frame decides, not the window server's, which can be transformed for seconds: fact 166).
    /// Returns the frame the app reports afterwards and whether it was moved; nil when it did not answer.
    func bringOnScreen(_ window: WindowRef, to frame: ScreenRect, unlessSeenOn displays: [ScreenRect]) -> (frame: ScreenRect, moved: Bool)? {
        guard let current = AX.frame(of: window.element) else { return nil }
        if !ScreenGuard.isOutOfSight(current, displays: displays) { return (current, false) }
        AX.setFrame(window.element, frame)
        return AX.frame(of: window.element).map { ($0, true) }
    }

    /// Runs one Accessibility call that has no answer to wait for (observer registrations), in
    /// turn with the others, off the main thread.
    func perform(_ body: @Sendable () -> Void) {
        body()
    }

    /// The app's menu item that switches its mini player in `direction`, found by title in the
    /// menu bar (top menus and one level of submenus; the Apple menu is skipped).
    private func miniPlayerItem(pid: pid_t, _ direction: MiniPlayer.Direction) -> (title: String, element: AXUIElement)? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, AX.messagingTimeout)
        guard let bar = AX.element(app, "AXMenuBar") else { return nil }
        var items: [(title: String, element: AXUIElement)] = []
        func collect(_ menu: AXUIElement, depth: Int) {
            for item in AX.children(menu) {
                if let title = AX.string(item, "AXTitle"), !title.isEmpty { items.append((title, item)) }
                if depth > 0 { for submenu in AX.children(item) { collect(submenu, depth: depth - 1) } }
            }
        }
        for top in AX.children(bar).dropFirst() {
            for menu in AX.children(top) { collect(menu, depth: 1) }
        }
        guard let index = MiniPlayer.pick(direction, in: items.map(\.title)) else {
            Log.ax.notice("mini player: no \(direction == .open ? "open" : "close", privacy: .public) item among \(items.count, privacy: .public) menu items")
            return nil
        }
        return items[index]
    }

    /// Mini players (SPEC §10): presses the app's menu item that switches its mini player in
    /// `direction`. Returns the item's title, or nil when the app has none right now.
    func pressMiniPlayerItem(pid: pid_t, _ direction: MiniPlayer.Direction) -> String? {
        guard let item = miniPlayerItem(pid: pid, direction) else { return nil }
        guard AX.bool(item.element, "AXEnabled") != false,
              AXUIElementPerformAction(item.element, "AXPress" as CFString) == .success else { return nil }
        Log.ax.notice("mini player: pressed \(item.title, privacy: .public)")
        return item.title
    }

    /// The Dock item under `point` (top-left coordinates): its subrole, the file path of what it
    /// opens (`AXURL`) and its title. Asks the Dock alone, never the
    /// system-wide element (fact 8), and only for a click near the Dock's edge (`TabFromAnywhere`).
    func dockItem(dockPID: pid_t, at point: ScreenPoint) -> DockItem? {
        let dock = AXUIElementCreateApplication(dockPID)
        AXUIElementSetMessagingTimeout(dock, AX.messagingTimeout)
        var hit: AXUIElement?
        let result = AXUIElementCopyElementAtPosition(dock, Float(point.x), Float(point.y), &hit)
        guard result == .success, let hit else {
            Log.tabs.debug("dock: no Dock element at \(String(describing: point), privacy: .public) (AX error \(result.rawValue, privacy: .public))")
            return nil
        }
        let url = AX.attribute(hit, "AXURL").flatMap { $0 as? NSURL }
        // Symbolic links resolved, as for the running app's bundle (`TabFromAnywhere`).
        let path = url?.isFileURL == true ? (url as URL?)?.resolvingSymlinksInPath().path : nil
        return DockItem(subrole: AX.string(hit, "AXSubrole"), path: path, title: AX.string(hit, "AXTitle"))
    }

    struct DockItem: Sendable {
        let subrole: String?
        let path: String?
        let title: String?
    }

    /// Makes the window's app frontmost and the window its main, focused window, raised.
    func focus(_ window: WindowRef) {
        let app = AXUIElementCreateApplication(window.pid)
        AXUIElementSetMessagingTimeout(app, AX.messagingTimeout)
        AXUIElementSetAttributeValue(app, "AXFrontmost" as CFString, kCFBooleanTrue)
        AXUIElementSetAttributeValue(window.element, "AXMain" as CFString, kCFBooleanTrue)
        AXUIElementSetAttributeValue(window.element, "AXFocused" as CFString, kCFBooleanTrue)
        AXUIElementPerformAction(window.element, "AXRaise" as CFString)
    }

    /// One animation step: position and size, nothing else (no remembering, no settling).
    func place(_ window: WindowRef, to frame: ScreenRect) {
        AX.setPosition(window.element, frame.origin)
        AX.setSize(window.element, frame.size)
    }

    /// Returns once every call queued before it has finished (the worker runs one at a time).
    func idle() {}

    /// Brings a window to the front of its app's windows without activating the app.
    func raise(_ window: WindowRef) {
        AXUIElementPerformAction(window.element, "AXRaise" as CFString)
    }

    /// Puts a window in a hiding spot (SPEC §9) at `frame`'s size: moved there first and only then
    /// sized, so a window that changes size does so out of sight (`setFrame` sizes first, which is
    /// right for the way back out of the corner). macOS lifts it there (MACOS.md fact 68).
    func park(_ window: WindowRef, at frame: ScreenRect) {
        AX.withoutEnhancedUI(pid: window.pid) {
            AX.setPosition(window.element, frame.origin)
            AX.setSize(window.element, frame.size)
            AX.setPosition(window.element, frame.origin)
        }
    }

    /// Sets a window's frame exactly (desktop hops, landings, rescues, restores). Unlike `snap`
    /// (fill, centred if refused), `move` (kept inside) and `place` (one animation step).
    /// `recordForF10`: the frame before is remembered for the F10 rule (SPEC §13).
    func setFrame(_ window: WindowRef, to frame: ScreenRect, recordForF10: Bool = false) {
        guard let before = AX.frame(of: window.element) else { return }
        defer { if recordForF10 { self.remember(window, before: before) } }
        AX.withoutEnhancedUI(pid: window.pid) {
            AX.setFrame(window.element, frame)
        }
    }
}
