import AppKit
import CenterFrameCore

/// Window bounds as the window server sees them. Reading bounds (not titles or contents) needs
/// no Screen Recording permission. Coordinates are top-left, like Accessibility.
enum WindowServer {
    /// One entry of the window server's list, parsed in one place.
    fileprivate struct Info {
        let id: CGWindowID?
        let pid: pid_t?
        let layer: Int?
        /// 1 when not listed.
        let alpha: Double
        let owner: String
        let frame: ScreenRect?
        let isOnScreen: Bool

        init(_ info: [String: Any]) {
            id = (info[kCGWindowNumber as String] as? NSNumber).map { CGWindowID($0.uint32Value) }
            pid = (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value
            layer = (info[kCGWindowLayer as String] as? NSNumber)?.intValue
            alpha = (info[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1
            owner = info[kCGWindowOwnerName as String] as? String ?? ""
            frame = (info[kCGWindowBounds as String] as? NSDictionary)
                .flatMap { CGRect(dictionaryRepresentation: $0) }.map(ScreenRect.init)
            isOnScreen = (info[kCGWindowIsOnscreen as String] as? NSNumber)?.boolValue ?? false
        }

        /// An ordinary app window (layer 0).
        var isNormal: Bool { layer == 0 }
        /// Not fully transparent.
        var isVisible: Bool { alpha > 0 }

        /// A visible normal window with everything a `Hit` needs.
        func hit(order: Int) -> Hit? {
            guard isNormal, isVisible, let id, let pid, let frame else { return nil }
            return Hit(id: id, pid: pid, frame: frame, order: order)
        }
    }

    /// The windows on screen, front to back (one window-server call).
    private static func onScreen() -> [Info] { list([.optionOnScreenOnly, .excludeDesktopElements]) }

    /// One look at the windows on screen, for several questions about the same moment (a drag
    /// start asks three, SPEC §4: one window-server query).
    struct Snapshot {
        fileprivate let windows: [Info]
    }

    static func snapshot() -> Snapshot { Snapshot(windows: onScreen()) }

    private static func list(_ options: CGWindowListOption, window: CGWindowID = kCGNullWindowID) -> [Info] {
        (CGWindowListCopyWindowInfo(options, window) as? [[String: Any]] ?? []).map(Info.init)
    }

    /// The on-screen, normal-level window of `pid` whose bounds match `frame` (front-most first).
    static func windowID(pid: pid_t, frame: ScreenRect) -> CGWindowID? {
        onScreen().first { $0.pid == pid && $0.isNormal && $0.id != nil && $0.frame.map { Snapping.matches($0, frame, tolerance: 2) } == true }?.id
    }

    struct Hit {
        let id: CGWindowID
        let pid: pid_t
        let frame: ScreenRect
        /// Position in the window server's front-to-back list; lower is further in front.
        var order = 0
    }

    /// How far outside its border a window can be grabbed for resizing.
    private static let resizeMargin = 6.0

    /// Apps whose windows are never moved: system UI, including the Mission Control overlay.
    private static let systemOwners: Set<String> = [
        "Dock", "Window Server", "WindowManager", "SystemUIServer", "Control Center", "Notification Center",
        "Spotlight", "loginwindow", "screencaptureui",
    ]

    /// The front-most normal window under `point`, straight from the window server: one cheap
    /// query, no messages to other apps. nil for system UI, our own windows and the desktop.
    static func window(at point: ScreenPoint, excludingPID ownPID: pid_t, in snapshot: Snapshot? = nil) -> Hit? {
        for (order, info) in (snapshot?.windows ?? onScreen()).enumerated() {
            guard let frame = info.frame else { continue }
            // macOS starts a resize a few points outside a window's border, so ordinary windows
            // count with that margin; everything else only where it really is.
            let area = info.isNormal ? frame.insetBy(dx: -resizeMargin, dy: -resizeMargin) : frame
            guard area.contains(point) else { continue }
            // Invisible windows (alpha 0) and other tools' floating overlays don't take clicks
            // away from the window below; the Dock (Mission Control), menu bar and system UI do.
            guard info.isVisible else { continue }
            // The Dock keeps a transparent window over its whole display; clicks fall through it
            // except on the Dock itself. Only the Dock's smaller windows (the Dock bar) block.
            if info.owner == "Dock", !info.isNormal, coversAScreen(frame) { continue }
            if systemOwners.contains(info.owner) { return nil }
            guard info.isNormal else { continue }
            guard let pid = info.pid, pid != ownPID, let id = info.id else { return nil }
            return Hit(id: id, pid: pid, frame: frame, order: order)
        }
        return nil
    }

    /// What a left click at `point` landed on, for telling who brought an app forward
    /// (`TabFromAnywhere`).
    enum ClickTarget: Equatable {
        /// No window there: the wallpaper or its icons (desktop elements are not listed).
        case desktop
        /// An ordinary (layer 0) window of that app.
        case window(pid_t)
        /// Anything else: a menu, a panel, the menu bar, system UI.
        case other
    }

    /// One window-server call. The Dock's screen-sized transparent window does not count (fact
    /// 22), so a click on the Dock bar reads as whatever lies under it; the caller asks the Dock.
    /// CenterFrame's own windows are skipped: a click on one never reaches the global monitor, so
    /// one there lets clicks through (the corner cover, a picture).
    static func clickTarget(at point: ScreenPoint, ownPID: pid_t) -> ClickTarget {
        for info in onScreen() {
            guard let frame = info.frame, frame.contains(point), info.isVisible, info.pid != ownPID else { continue }
            if info.owner == "Dock", !info.isNormal, coversAScreen(frame) { continue }
            if info.isNormal, let pid = info.pid { return .window(pid) }
            return .other
        }
        return .desktop
    }

    /// What `pid` holds a revealed window open with, from ONE window-server call: `window`: a
    /// popover, dropdown or menu of the app under `point`, or an ordinary window of it that overlaps
    /// `revealed` (a sheet; see `RevealHold.sameAppWindowHolds`); `menu`: a pop-up menu window is
    /// open. Shelf members (`isMember`), transparent windows and ones as large as a screen
    /// (invisible overlays) do not count.
    static func revealHolds(pid: pid_t, at point: ScreenPoint, revealed: ScreenRect,
                            isMember: (CGWindowID) -> Bool) -> (window: Bool, menu: Bool) {
        let menuLevel = Int(CGWindowLevelForKey(.popUpMenuWindow))
        var window = false, menu = false
        for info in onScreen() where info.pid == pid && info.isVisible {
            let layer = info.layer ?? 0
            if layer == menuLevel { menu = true }
            if window { continue }
            if let id = info.id, isMember(id) { continue }
            guard let frame = info.frame, frame.width > 1, frame.height > 1, !coversAScreen(frame) else { continue }
            window = RevealHold.sameAppWindowHolds(layer: layer, frame: frame, revealed: revealed, mouse: point)
        }
        return (window, menu)
    }

    /// Every visible normal (layer 0) window on screen, front to back, except `ownPID`'s.
    /// `.strayRescue`: also windows the window server doesn't count as on screen (entirely off
    /// every display, but also on other Spaces or minimized), of any size (`WindowListing`).
    static func normalWindows(excludingPID ownPID: pid_t, for purpose: WindowListing.Purpose = .work,
                              in snapshot: Snapshot? = nil) -> [Hit] {
        let windows = purpose == .strayRescue ? list([.optionAll, .excludeDesktopElements]) : snapshot?.windows ?? onScreen()
        return windows.enumerated().compactMap { order, info in
            guard info.pid != ownPID, let hit = info.hit(order: order), WindowListing.includes(hit.frame, for: purpose) else { return nil }
            return hit
        }
    }

    /// The topmost visible normal (layer 0) window on screen, of any app.
    static func topNormalWindow() -> Hit? {
        onScreen().enumerated().lazy.compactMap { $1.hit(order: $0) }.first
    }

    /// The front-most normal window of an app, e.g. the one a keyboard command acts on.
    static func frontWindow(pid: pid_t) -> Hit? {
        onScreen().enumerated().lazy.compactMap { $1.pid == pid ? $1.hit(order: $0) : nil }.first
    }

    /// How many screen-sized windows the Dock shows above the desktop. Normally one (the
    /// transparent window over its own display); Mission Control adds more. Window server only.
    static func dockScreenWindowCount(in snapshot: Snapshot? = nil, screens: [ScreenRect]) -> Int {
        (snapshot?.windows ?? onScreen()).filter { window in
            window.owner == "Dock" && (window.layer ?? 0) > 0
                && window.frame.map { KeyTarget.coversAScreen($0, screens: screens) } == true
        }.count
    }

    /// Whether a window is as large as one of the screens (within 2 pt).
    private static func coversAScreen(_ frame: ScreenRect) -> Bool {
        KeyTarget.coversAScreen(frame, screens: Screens.frames)
    }

    /// Whether a window is on screen right now (not minimized, hidden or on another Space).
    static func isOnScreen(_ id: CGWindowID) -> Bool {
        list([.optionIncludingWindow], window: id).first?.isOnScreen ?? false
    }

    /// Every window on screen and where it is, from one call.
    static func onScreenFrames() -> [CGWindowID: ScreenRect] {
        Dictionary(onScreen().compactMap { info in info.id.flatMap { id in info.frame.map { (id, $0) } } },
                   uniquingKeysWith: { first, _ in first })
    }

    /// Whether the window server knows the window at all (on any desktop, hidden or not).
    static func exists(_ id: CGWindowID) -> Bool {
        !list([.optionIncludingWindow], window: id).isEmpty
    }

    static func bounds(of id: CGWindowID) -> ScreenRect? {
        list([.optionIncludingWindow], window: id).first?.frame
    }
}
