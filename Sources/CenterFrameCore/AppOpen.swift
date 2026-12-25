/// An app the user opens from anywhere whose windows wait only behind tabs opens its tab, pinned
/// (SPEC §7 "From anywhere"; maintainer, 2026-11-06: "when I open the app from anywhere else and
/// its only window is in a tab, it should open the tab"). Pure; the app watches
/// activations, the Dock, clicks, desktops and the key tap.
///
/// Any activation counts (the Dock, ⌘-Tab, Spotlight, a link, Finder's "Open in Terminal", `open`,
/// another app), except what macOS or CenterFrame do by themselves: CenterFrame's own activations,
/// the next app after the one in front quit, hid or lost its last window, Finder after a click on
/// the wallpaper, the app in front on a desktop just switched to, anything during Mission Control.
/// Those never open a tab (review 2026-11-05: each of them popped a tab out).
public enum AppOpen {
    /// CenterFrame activates apps itself (a window coming out of its tab, the keyboard handed
    /// back): such an activation is ignored this long for that app, counted from the activation.
    public static let ownActivationWindow: Double = 1.5
    /// A click on an app's Dock item counts for that app's activation this long (a launch or a
    /// busy app may take a while; another app's activation never counts for it).
    public static let dockClickWindow: Double = 3
    /// ⌘-Tab: an activation this soon after ⌘ was let go counts.
    public static let switcherWindow: Double = 1
    /// The app in front quit or was hidden: activations this soon after are macOS' own.
    public static let appLeftWindow: Double = 0.5
    /// ⌘W, ⌘M or a click on a window (its close or minimize button), or one of CenterFrame's own
    /// windows closed: activations this soon after may be macOS bringing the next app forward.
    public static let windowClosedWindow: Double = 0.5
    /// A click on the wallpaper activates Finder: this soon after.
    public static let wallpaperWindow: Double = 0.5
    /// macOS activates the app in front on a desktop just switched to: this soon after.
    public static let desktopChangeWindow: Double = 1

    /// How long after an activation the decision waits: a moment for the app to show a window of
    /// its own (a new document, its last window) and for a Dock click to be told which item it
    /// was. A Dock click or ⌘-Tab: 0.25 s. Anything else waits longer, so an app that opens its
    /// OWN new window for the request (Terminal's "New Terminal at Folder" always does) shows it
    /// first and no tab opens beside it (never two windows from us; CenterFrame never closes one).
    public static let quickWait: Double = 0.25
    public static let otherWait: Double = 0.6

    /// An app and when (system uptime).
    public struct Stamp: Equatable, Sendable {
        public var pid: Int32
        public var at: Double

        public init(pid: Int32, at: Double) {
            self.pid = pid
            self.at = at
        }
    }

    /// What CenterFrame knows about an activation when it decides (times are system uptime).
    public struct Clues: Equatable, Sendable {
        /// CenterFrame activated the app itself just now (`OwnActivations`).
        public var own = false
        /// Mission Control was showing at the activation or the decision.
        public var missionControl = false
        /// The app whose Dock item was clicked last.
        public var dockItem: Stamp?
        /// When ⌘ was let go after ⌘-Tab.
        public var switcherEnded: Double?
        /// The app that quit or was hidden last, and when (macOS often tells it only after the
        /// next app's activation; a slow app quits seconds later).
        public var appLeft: Stamp?
        /// The app in front before this one.
        public var previousApp: Int32?
        /// That app has quit or is hidden now (asked at the decision: order-independent).
        public var previousAppLeft = false
        /// When ⌘W, ⌘M, ⌘Q or ⌘H was pressed last.
        public var closeKey: Double?
        /// The app whose ordinary window was clicked last (maybe its close or minimize button).
        public var windowClick: Stamp?
        /// When one of CenterFrame's own windows (Settings, setup) closed last.
        public var ownWindowClosed: Double?
        /// Whether the app in front before this one still shows an ordinary window here.
        public var previousAppShowsWindow = true
        /// When the user last clicked the wallpaper (no window there, not the Dock).
        public var wallpaperClick: Double?
        /// When the active desktop last changed.
        public var desktopChanged: Double?
        /// Only the MacBook (tabs on their own desktop): none of the app's tabbed windows was on
        /// this desktop when it was activated, so a desktop change after the activation is macOS
        /// going to its windows. Always false with tabs on every desktop (a monitor).
        public var activatedOnOtherDesktop = false

        public init() {}
    }

    /// Why the user's activation opens the tab.
    public enum Cause: String, Sendable {
        case dockItem = "a click on its Dock item"
        case appSwitcher = "⌘-Tab"
        case elsewhere = "from elsewhere (Spotlight, a link, Finder, open, another app)"
    }

    /// What macOS or CenterFrame did by themselves.
    public enum Exclusion: String, Sendable {
        case own = "CenterFrame activated it itself"
        case missionControl = "Mission Control is showing"
        case appLeft = "the app in front quit or was hidden just before"
        case windowClosed = "the app in front closed, minimized, quit or hid its last window here just before (⌘W, ⌘M, ⌘Q, ⌘H, a click)"
        case wallpaper = "a click on the wallpaper just before (Finder)"
        case desktopChange = "it came with a desktop change"
    }

    public enum Verdict: Equatable, Sendable {
        case opens(Cause)
        case ignored(Exclusion)

        /// Decided only after the longer wait (`otherWait`): anything but the Dock or ⌘-Tab, and
        /// any exclusion a Dock click told late could still overrule (the Dock is asked on the
        /// worker). CenterFrame's own activations and Mission Control are final at once.
        public var waitsLonger: Bool {
            switch self {
            case .opens(.dockItem), .opens(.appSwitcher), .ignored(.own), .ignored(.missionControl): false
            default: true
            }
        }
    }

    /// Whether `pid`, activated at `at`, opens its tab, as known at `now`. The user's explicit
    /// asks for that very app (its Dock item, ⌘-Tab) win over every exclusion but CenterFrame's
    /// own activations and Mission Control; ⌘-Tab not right after an app quit or hid (the
    /// switcher may end on the app macOS brings forward).
    public static func classify(_ pid: Int32, activatedAt at: Double, now: Double, clues: Clues) -> Verdict {
        func justBefore(_ time: Double?, _ window: Double) -> Bool {
            time.map { at - $0 >= 0 && at - $0 < window } ?? false
        }
        if clues.own { return .ignored(.own) }
        if clues.missionControl { return .ignored(.missionControl) }
        if let dock = clues.dockItem, dock.pid == pid, justBefore(dock.at, dockClickWindow) { return .opens(.dockItem) }
        // The app in front quit or hid: before the activation (any app, as macOS tells it), or
        // after it up to now (the app that was in front), or that app is gone or hidden by now.
        let left = clues.previousAppLeft
            || clues.appLeft.map { stamp in
                justBefore(stamp.at, appLeftWindow) || (stamp.pid == clues.previousApp && stamp.at >= at && stamp.at <= now)
            } ?? false
        if justBefore(clues.switcherEnded, switcherWindow) { return left ? .ignored(.appLeft) : .opens(.appSwitcher) }
        if left { return .ignored(.appLeft) }
        if justBefore(clues.ownWindowClosed, windowClosedWindow) { return .ignored(.windowClosed) }
        let closeInput = justBefore(clues.closeKey, windowClosedWindow)
            || (clues.windowClick.map { $0.pid != pid && justBefore($0.at, windowClosedWindow) } ?? false)
        if closeInput, !clues.previousAppShowsWindow { return .ignored(.windowClosed) }
        if justBefore(clues.wallpaperClick, wallpaperWindow) { return .ignored(.wallpaper) }
        if let changed = clues.desktopChanged, changed <= now {
            // Switched to a desktop, macOS activates the app in front there; switched after the
            // activation, only a switch to the app's own windows belongs to it (MacBook alone:
            // "When switching to an application, switch to a Space with open windows").
            if changed <= at, at - changed < desktopChangeWindow { return .ignored(.desktopChange) }
            if changed > at, !clues.activatedOnOtherDesktop { return .ignored(.desktopChange) }
        }
        return .opens(.elsewhere)
    }

    /// A Dock item under a click: only an app's item counts (not a folder or stack, the Trash, a
    /// minimized window, a document, a separator).
    public static let appItemSubrole = "AXApplicationDockItem"

    /// Whether a clicked Dock item is that app's: by its bundle's file path (from `AXURL`), else
    /// by its title and the app's name. On macOS 27.2 `AXURL` is a file URL of the bundle with a
    /// trailing slash and `AXTitle` the localized name ("Kalender"), as `localizedName` has it.
    public static func itemMatches(subrole: String?, itemPath: String?, itemTitle: String?, appPath: String?, appName: String?) -> Bool {
        guard subrole == appItemSubrole else { return false }
        if let itemPath, let appPath { return trimmed(itemPath) == trimmed(appPath) }
        guard let itemTitle, let appName, !itemTitle.isEmpty else { return false }
        return itemTitle == appName
    }

    /// How far from its edge a click may still be on the Dock: its bar, an icon grown by
    /// magnification, or a Dock that hides itself and is shown (largest icons 128 pt).
    public static let dockReach: Double = 160

    /// Whether a click may be on the Dock, before the Dock is asked (cheap, no window list). The
    /// Dock's only window covers its whole display on macOS 27 (MACOS.md fact 22), so the window
    /// server cannot tell the bar from the rest; the usable area tells which edge of which display
    /// the Dock is on (it is cut off there, by a few points when the Dock hides itself). That edge
    /// counts on every display: with two displays macOS moves a bottom Dock to the one the mouse
    /// pushes against, and the usable areas known may be from before. With no edge cut off
    /// anywhere, any of the three Dock edges counts.
    public static func mayBeOnDock(_ point: ScreenPoint, displays: [(frame: ScreenRect, visible: ScreenRect)]) -> Bool {
        guard let display = displays.first(where: { $0.frame.contains(point) }) else { return false }
        let cut = displays.flatMap { dockEdges($0.frame, $0.visible) }
        let edges = cut.isEmpty ? [(Edge.bottom, 0.0), (Edge.left, 0.0), (Edge.right, 0.0)] : cut
        let frame = display.frame
        return edges.contains { edge, cut in
            let reach = max(cut, dockReach)
            switch edge {
            case .bottom: return point.y >= frame.maxY - reach
            case .left: return point.x < frame.minX + reach
            case .right: return point.x >= frame.maxX - reach
            }
        }
    }

    private enum Edge { case bottom, left, right }

    /// The edges where the usable area is cut off (top-left coordinates; the top is the menu bar).
    private static func dockEdges(_ frame: ScreenRect, _ visible: ScreenRect) -> [(Edge, Double)] {
        [(Edge.bottom, frame.maxY - visible.maxY), (.left, visible.minX - frame.minX), (.right, frame.maxX - visible.maxX)]
            .filter { $0.1 >= 1 }
    }

    private static func trimmed(_ path: String) -> Substring {
        var path = Substring(path)
        while path.count > 1, path.hasSuffix("/") { path.removeLast() }
        return path
    }

    /// The apps CenterFrame activated itself, and when (system uptime).
    public struct OwnActivations: Equatable, Sendable {
        private var at: [Int32: Double] = [:]

        public init() {}

        public mutating func note(_ pid: Int32, now: Double) {
            at = at.filter { now - $0.value < AppOpen.ownActivationWindow }
            at[pid] = now
        }

        public func isOwn(_ pid: Int32, now: Double) -> Bool {
            at[pid].map { now - $0 < AppOpen.ownActivationWindow } ?? false
        }
    }

    /// One of the app's windows behind a tab.
    public struct Candidate: Equatable, Sendable {
        public var window: UInt32
        /// When it last came out of its tab (system uptime), nil when never since it went behind it.
        public var lastOut: Double?

        public init(window: UInt32, lastOut: Double?) {
            self.window = window
            self.lastOut = lastOut
        }
    }

    /// The tab that opens, or nil: the app has an ordinary window in sight here already, or one
    /// of its windows is out of its tab already, or none waits behind a tab. Else the window that
    /// was out last; never out since it went behind its tab: the first in lane order
    /// (`candidates` are in lane order).
    public static func tabToOpen(_ candidates: [Candidate], hasVisibleWindow: Bool, hasWindowOut: Bool) -> UInt32? {
        guard !hasVisibleWindow, !hasWindowOut, let first = candidates.first else { return nil }
        let recent = candidates.filter { $0.lastOut != nil }.max { ($0.lastOut ?? 0) < ($1.lastOut ?? 0) }
        return (recent ?? first).window
    }
}

/// ⌘W, ⌘M, ⌘Q and ⌘H as the key tap sees them: they close, minimize, quit or hide what is in
/// front, and macOS may then bring the next app forward by itself (`AppOpen.Clues.closeKey`). By
/// key code (W 13, M 46, Q 12, H 4).
public struct WindowKeyWatch: Equatable, Sendable {
    /// When one of them was pressed last (system uptime).
    public private(set) var at: Double?

    static let codes: Set<Int64> = [13, 46, 12, 4]

    public init() {}

    public mutating func keyDown(code: Int64, command: Bool, now: Double) {
        if command, Self.codes.contains(code) { at = now }
    }
}

/// ⌘-Tab as the key tap sees it (on its own thread): Tab pressed with ⌘ held opens the app
/// switcher, and the app chosen comes to the front when ⌘ is let go.
public struct AppSwitcherWatch: Equatable, Sendable {
    private var open = false
    /// When ⌘ was let go after a ⌘-Tab (system uptime).
    public private(set) var endedAt: Double?

    public init() {}

    /// A key went down: Tab (key code 48) with ⌘ held opens or steps the switcher.
    public mutating func keyDown(code: Int64, command: Bool) {
        if code == 48, command { open = true }
    }

    /// The modifier keys changed: ⌘ let go ends a switch.
    public mutating func modifiersChanged(command: Bool, now: Double) {
        guard !command, open else { return }
        open = false
        endedAt = now
    }
}
