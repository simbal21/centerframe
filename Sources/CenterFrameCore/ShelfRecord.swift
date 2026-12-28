import Foundation

/// One shelved window as kept on disk (`shelf-stash.json`), so a relaunch finds every shelf
/// window again, visible or behind a tab (SPEC §9 "Record"). Written before anything goes out of
/// sight. Window numbers only mean something within one boot session (`BootSession`).
public struct ShelfRecord: Codable, Equatable, Sendable {
    public var window: UInt32
    public var pid: Int32
    /// The app, when known (records of older versions have none).
    public var bundleID: String?
    /// Where it shows when it is on screen: its place in the column, or where it comes out of
    /// its tab. Its size is the card size, asked for again on every way back.
    public var card: ScreenRect
    /// Its size before it joined the shelf (restored when it leaves); nil when unknown.
    public var sizeBefore: ScreenSize?
    /// Display key and side of its shelf.
    public var display: String
    public var side: ShelfSide
    /// Its place in the column's order: the top it keeps (a tab's top for a window behind a tab).
    public var top: Double
    /// Waiting out of sight behind a tab.
    public var behindTab: Bool
    /// The window already left its shelf (a release, a gone zone, the watchdog, "Bring All
    /// Windows Back") while out of sight, and could not be brought back at once: it is only ever
    /// brought back on screen, never put behind a tab again.
    public var bringBackOnly: Bool
    /// The tab-window size the user gave it by hand while it was out of its tab (SPEC §7), kept
    /// through a relaunch. nil: the standard tab size (also every record of an older version).
    public var tabSize: ScreenSize?
    /// Behind a tab: its tab's place in the lane's order (a tab dragged up or down), kept through
    /// a relaunch. nil: ordered by `top` (also every record of an older version).
    public var tabTop: Double?
    /// Carried behind its tab from a display that went away (`TabCarry`): the shelf it goes back
    /// to when that display is back, kept through a relaunch.
    public var carriedFrom: CarriedFrom?
    /// Its app's minimum size learned on this shelf (`LearnedMinimums`), kept through a relaunch
    /// so a window too wide for the column goes behind its tab at once, without standing in the
    /// column first. nil: none learned (also every record of an older version).
    public var minimum: ScreenSize?
    /// Brought back on screen from behind its tab by quitting (or power-off): the frame it really
    /// took there (its app's minimum may make it larger than asked). The next launch puts it
    /// behind its tab again while it still stands exactly there; moved or resized by the user
    /// meanwhile, it is an ordinary window (SPEC §9 "Record, relaunch"). nil: not brought back by
    /// quitting (also every record of an older version).
    public var returnedOnQuit: ScreenRect?
    /// Dropped into a monitor's drop box: it stays behind a tab whatever the column would do (SPEC §6).
    /// nil: not (also every record of an older version).
    public var asTab: Bool?

    /// Where a carried window came from, and its places there.
    public struct CarriedFrom: Codable, Equatable, Sendable {
        public var display: String
        public var side: ShelfSide
        public var columnTop: Double?
        public var tabTop: Double?

        public init(display: String, side: ShelfSide, columnTop: Double? = nil, tabTop: Double? = nil) {
            self.display = display
            self.side = side
            self.columnTop = columnTop
            self.tabTop = tabTop
        }

        public var key: ShelfKey { ShelfKey(display: display, side: side) }
    }

    public init(window: UInt32, pid: Int32, bundleID: String? = nil, card: ScreenRect, sizeBefore: ScreenSize? = nil,
                display: String, side: ShelfSide, top: Double, behindTab: Bool, bringBackOnly: Bool = false,
                tabSize: ScreenSize? = nil, tabTop: Double? = nil, carriedFrom: CarriedFrom? = nil, minimum: ScreenSize? = nil,
                returnedOnQuit: ScreenRect? = nil, asTab: Bool? = nil) {
        self.window = window
        self.pid = pid
        self.bundleID = bundleID
        self.card = card
        self.sizeBefore = sizeBefore
        self.display = display
        self.side = side
        self.top = top
        self.behindTab = behindTab
        self.bringBackOnly = bringBackOnly
        self.tabSize = tabSize
        self.tabTop = tabTop
        self.carriedFrom = carriedFrom
        self.minimum = minimum
        self.returnedOnQuit = returnedOnQuit
        self.asTab = asTab
    }

    private enum CodingKeys: String, CodingKey {
        case window, pid, bundleID, card, sizeBefore, display, side, top, behindTab, bringBackOnly, tabSize, tabTop, carriedFrom, minimum, returnedOnQuit, zone, asTab
    }

    /// Tolerant: a record of the first file version (hidden windows only: `zone` instead of
    /// `side`, no top) reads as a window behind a tab whose top is its card's top. The app before
    /// the rebuild wrote it (D7: its hidden windows must come back after the update). A record
    /// lives one boot session only, so this can go after the first install of the rebuild.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        window = try c.decode(UInt32.self, forKey: .window)
        pid = try c.decode(Int32.self, forKey: .pid)
        bundleID = try? c.decodeIfPresent(String.self, forKey: .bundleID)
        card = try c.decode(ScreenRect.self, forKey: .card)
        sizeBefore = try? c.decodeIfPresent(ScreenSize.self, forKey: .sizeBefore)
        display = try c.decode(String.self, forKey: .display)
        if let side = try? c.decode(ShelfSide.self, forKey: .side) {
            self.side = side
        } else {
            // Version 1 zones: "left", "leftTop", "leftBottom", "right", ...
            let zone = try c.decode(String.self, forKey: .zone)
            side = zone.hasPrefix("left") ? .left : .right
        }
        top = (try? c.decodeIfPresent(Double.self, forKey: .top)) ?? card.minY
        behindTab = (try? c.decodeIfPresent(Bool.self, forKey: .behindTab)) ?? true
        bringBackOnly = (try? c.decodeIfPresent(Bool.self, forKey: .bringBackOnly)) ?? false
        tabSize = try? c.decodeIfPresent(ScreenSize.self, forKey: .tabSize)
        tabTop = try? c.decodeIfPresent(Double.self, forKey: .tabTop)
        carriedFrom = try? c.decodeIfPresent(CarriedFrom.self, forKey: .carriedFrom)
        minimum = try? c.decodeIfPresent(ScreenSize.self, forKey: .minimum)
        returnedOnQuit = try? c.decodeIfPresent(ScreenRect.self, forKey: .returnedOnQuit)
        asTab = try? c.decodeIfPresent(Bool.self, forKey: .asTab)
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(window, forKey: .window)
        try c.encode(pid, forKey: .pid)
        try c.encodeIfPresent(bundleID, forKey: .bundleID)
        try c.encode(card, forKey: .card)
        try c.encodeIfPresent(sizeBefore, forKey: .sizeBefore)
        try c.encode(display, forKey: .display)
        try c.encode(side, forKey: .side)
        try c.encode(top, forKey: .top)
        try c.encode(behindTab, forKey: .behindTab)
        if bringBackOnly { try c.encode(true, forKey: .bringBackOnly) }
        try c.encodeIfPresent(tabSize, forKey: .tabSize)
        try c.encodeIfPresent(tabTop, forKey: .tabTop)
        try c.encodeIfPresent(carriedFrom, forKey: .carriedFrom)
        try c.encodeIfPresent(minimum, forKey: .minimum)
        try c.encodeIfPresent(returnedOnQuit, forKey: .returnedOnQuit)
        if asTab == true { try c.encode(true, forKey: .asTab) }
    }
}

/// The file `shelf-stash.json`, next to `config.json`.
public enum ShelfRecordCodec {
    public static let fileName = "shelf-stash.json"
    static let currentVersion = 2

    private struct File: Encodable {
        var version: Int
        var windows: [ShelfRecord]
    }

    /// Reads a record, or nothing for one that can't be read (the others still count).
    private struct Lenient: Decodable {
        let value: ShelfRecord?
        init(from decoder: any Decoder) throws { value = try? ShelfRecord(from: decoder) }
    }

    private struct Raw: Decodable {
        var windows: [Lenient]?
        /// Version 1 kept only the hidden windows, under this key.
        var hidden: [Lenient]?
        init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            windows = try? c.decodeIfPresent([Lenient].self, forKey: .windows)
            hidden = try? c.decodeIfPresent([Lenient].self, forKey: .hidden)
        }
        enum CodingKeys: String, CodingKey { case windows, hidden }
    }

    public static func encode(_ records: [ShelfRecord]) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(File(version: currentVersion, windows: records))
    }

    /// The records in `data`, whatever the version; unreadable records and broken files give
    /// none (a window left in a hiding spot is still found by `StrayWindows`). One window is
    /// listed once.
    public static func decode(_ data: Data) -> [ShelfRecord] {
        guard let raw = try? JSONDecoder().decode(Raw.self, from: data) else { return [] }
        var seen = Set<UInt32>()
        return ((raw.windows ?? []) + (raw.hidden ?? [])).compactMap(\.value).filter { seen.insert($0.window).inserted }
    }
}

/// What a relaunch does with one record (SPEC §9: hidden windows that still exist come back to
/// their shelf, visible ones rejoin it, windows quitting brought back go behind their tab again).
public enum ShelfRelaunch {
    public enum Decision: Equatable, Sendable {
        /// Nothing more to do: the record goes.
        case forget(Forget)
        /// Back onto its shelf, at its top (behind its tab again if it was).
        case rejoin
        /// Its shelf is not there now (display gone or not managed): bring it back on screen.
        case bringBack
        /// Not now: the record stays and is tried again (a desktop change, the backstop).
        case wait(Wait)

        /// One line for the log: what happens and why.
        public var note: String {
            switch self {
            case let .forget(why): "forgotten: \(why.rawValue)"
            case .rejoin: "rejoins its shelf"
            case .bringBack: "comes back on screen: its shelf is not there now"
            case let .wait(why): "waits: \(why.rawValue)"
            }
        }
    }

    public enum Forget: String, Sendable {
        case gone = "the window or its app is gone"
        case onScreenAgain = "it already left its shelf and is on screen"
        case noShelf = "it is on screen and its shelf is not there now"
        case movedSinceQuit = "moved or resized since quitting brought it back, an ordinary window now"
        case leftShelf = "on screen, no longer on its shelf"
    }

    public enum Wait: String, Sendable {
        case otherDesktop = "on another desktop (or minimized, or its app hidden); tried again when it can be seen"
        /// Only the window server shows it, and that view can be transformed for seconds (MACOS.md
        /// fact 166): it is never forgotten on that alone; Accessibility must see where it stands.
        case unconfirmed = "Accessibility does not reach it to confirm where it stands; tried again"
    }

    /// - windowFrame: the window's current frame, nil when the window server doesn't know it.
    /// - strip: the record's shelf strip right now, nil when that display is not connected and managed.
    /// - displays: the frames of the connected displays.
    /// - onActiveDesktop: the window server shows it on the desktop the user is on
    ///   (`kCGWindowIsOnscreen`). Only counted for a window in sight: for a parked window "not on
    ///   screen" proves nothing (MACOS.md fact 131).
    public static func decide(_ record: ShelfRecord, windowFrame: ScreenRect?, appRunning: Bool,
                              strip: ScreenRect?, displays: [ScreenRect], onActiveDesktop: Bool = true) -> Decision {
        guard appRunning, let frame = windowFrame else { return .forget(.gone) }
        let outOfSight = ScreenGuard.isOutOfSight(frame, displays: displays)
        // It already left its shelf: back on screen, or nothing more to do once it is there.
        if record.bringBackOnly {
            return outOfSight ? .bringBack : .forget(.onScreenAgain)
        }
        if outOfSight {
            return strip == nil ? .bringBack : .rejoin
        }
        guard let strip else { return .forget(.noShelf) }
        if let returned = record.returnedOnQuit {
            // Quitting put it here: only exactly here (±4 pt, its size too) is it still the
            // window CenterFrame left; the user moving or resizing it made it an ordinary window.
            guard standsWhereQuitLeftIt(frame, returned: returned) else { return .forget(.movedSinceQuit) }
        } else {
            // On screen: only while it still stands on its shelf; moved away, it is an ordinary window.
            guard ShelfStrip.stillOnShelf(frame, strip: strip, side: record.side, lastPlaced: record.card) else {
                return .forget(.leftShelf)
            }
        }
        // A window in sight on another desktop is left alone until the user is there: an
        // Accessibility move would carry it to the active desktop (fact 58), and Accessibility
        // often cannot see it at all from here (fact 140).
        return onActiveDesktop ? .rejoin : .wait(.otherDesktop)
    }

    /// Whether a window quitting brought back still stands where it landed (±4 pt, size included).
    /// A decision made from the window server's view alone (Accessibility did not reach the
    /// window): forgetting a window that is still there waits until its own frame confirms it.
    public static func unconfirmed(_ decision: Decision) -> Decision {
        if case let .forget(why) = decision, why != .gone { return .wait(.unconfirmed) }
        return decision
    }

    public static func standsWhereQuitLeftIt(_ frame: ScreenRect, returned: ScreenRect) -> Bool {
        Snapping.matches(frame, returned, tolerance: 4)
    }
}

/// A new boot or login: after a restart CenterFrame remembers no shelves; window numbers start
/// over (MACOS.md fact 30) and apps reopen their windows on their own, maybe in a hiding spot
/// (fact 72).
public enum BootSession {
    /// `stored`: the boot time (`kern.boottime`) saved by the last run (nil: none). A difference
    /// of more than a couple of seconds means the Mac was restarted since.
    public static func isNew(stored: Double?, current: Double) -> Bool {
        guard let stored else { return true }
        return abs(stored - current) > 2
    }
}
