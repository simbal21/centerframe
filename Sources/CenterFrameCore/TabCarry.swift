/// A display gone for good (SPEC §9 "Sleep, lock and displays coming and going", §11): the tabs
/// made there come back on screen as ordinary windows; tabs carried there from another display
/// stay tabs. They are carried to another display's left lane (the
/// MacBook's first) and wait in that display's hiding spot, at their tab-window size; when their
/// own display comes back they go back to the shelf they came from. Only windows behind tabs
/// are carried: the visible shelf windows are moved by macOS onto a remaining display and are
/// ordinary windows from then on. Where no display can hide them, they come back on screen (D7).
/// Pure; the app owns the windows.
public enum TabCarry {
    /// A display that could take carried tabs into its left lane.
    public struct Host: Equatable, Sendable {
        public var key: String
        public var isBuiltIn: Bool
        /// Its left strip exists (a managed display, or the MacBook, which can be taken in for
        /// tabs) and windows can hide there (`HidingSpot.canHide`).
        public var canHideLeft: Bool
        /// Its left edge, to prefer the leftmost display after the MacBook.
        public var minX: Double

        public init(key: String, isBuiltIn: Bool, canHideLeft: Bool, minX: Double) {
            self.key = key
            self.isBuiltIn = isBuiltIn
            self.canHideLeft = canHideLeft
            self.minX = minX
        }
    }

    /// Where the tabs of the gone displays go: the MacBook if it can hide them, else the leftmost
    /// other display that can; nil when none can (they come back on screen).
    public static func host(among hosts: [Host], gone: Set<String>) -> String? {
        let usable = hosts.filter { $0.canHideLeft && !gone.contains($0.key) }
        if let macBook = usable.first(where: \.isBuiltIn) { return macBook.key }
        return usable.min { ($0.minX, $0.key) < ($1.minX, $1.key) }?.key
    }

    /// What becomes of one member of a gone display's shelf.
    public enum Fate: Equatable, Sendable {
        /// Behind a tab: carried to `host`'s left lane, still behind a tab.
        case carry(host: String)
        /// Behind a tab, but no display can hide it: back on screen (D7).
        case bringBack
        /// Standing in the column: macOS moved it; it leaves its shelf where it is.
        case leave
    }

    /// Whether a tab was made on the gone display itself: not carried there, and not on a MacBook
    /// panel (its tabs are carried as before; only external monitors' tabs become windows).
    public static func createdHere(carriedFrom: Bool, goneIsBuiltIn: Bool) -> Bool { !carriedFrom && !goneIsBuiltIn }

    /// `createdHere`: the tab was made on the gone display itself (not carried there from another
    /// one): it loses its tab state and comes back on screen as an ordinary window (SPEC §9).
    public static func fate(behindTab: Bool, host: String?, createdHere: Bool = false) -> Fate {
        guard behindTab else { return .leave }
        if createdHere { return .bringBack }
        return host.map { .carry(host: $0) } ?? .bringBack
    }

    /// The carried windows that go back to the shelf they came from now: their display is
    /// there again and that shelf can take them (`available`: shelves whose strip exists and
    /// can hide windows). The others keep waiting where they are.
    public static func returns(carried: [UInt32: ShelfKey], available: Set<ShelfKey>) -> [UInt32: ShelfKey] {
        carried.filter { available.contains($0.value) }
    }
}
