/// Which shelf: one side of one display.
public struct ShelfKey: Hashable, Sendable {
    public var display: String
    public var side: ShelfSide

    public init(display: String, side: ShelfSide) {
        self.display = display
        self.side = side
    }
}

/// A window on a shelf. Window number and process id are plain integers here, so the Core stays
/// free of CoreGraphics.
public struct ShelfMember: Equatable, Sendable {
    public var window: UInt32
    public var pid: Int32
    /// The window's size before it joined the shelf: it gets it back when it leaves (F10, F3,
    /// tear-out), and a window too wide for the strip comes out of its tab at it.
    public var size: ScreenSize
    /// The stack it belongs to (the window number of the stack's first card); nil: on its own.
    public var group: UInt32?

    public init(window: UInt32, pid: Int32, size: ScreenSize, group: UInt32? = nil) {
        self.window = window
        self.pid = pid
        self.size = size
        self.group = group
    }

    /// The slot it is in: its stack, or itself.
    public var slotKey: UInt32 { group ?? window }
}

/// Bookkeeping for all shelves: who is on which shelf, in which order. Pure value type; the app
/// moves the windows.
public struct ShelfBook: Equatable, Sendable {
    public private(set) var shelves: [ShelfKey: [ShelfMember]] = [:]
    /// The shelf a window was last on, kept after it leaves (for ⇧F3).
    public private(set) var lastShelf: [UInt32: ShelfKey] = [:]
    /// The place in its shelf's member list a window had when it left (for ⇧F3).
    public private(set) var lastIndexes: [UInt32: Int] = [:]
    /// The top its slot had when it left (for ⇧F3: back at its old place in the column).
    public private(set) var lastTops: [UInt32: Double] = [:]
    /// Windows the ⇧F3 memory knows, least recently used first.
    private var memoryOrder: [UInt32] = []
    /// At most this many windows are remembered after they left a shelf; beyond it the ones
    /// used longest ago are forgotten first (windows on a shelf now are always kept).
    static let memoryLimit = 64

    public init() {}

    /// The shelf a window is on.
    public func shelf(of window: UInt32) -> ShelfKey? {
        shelves.first { $0.value.contains { $0.window == window } }?.key
    }

    /// Members of a shelf, oldest first.
    public func members(of key: ShelfKey) -> [ShelfMember] {
        shelves[key] ?? []
    }

    /// Every window on any shelf.
    public var allMembers: [ShelfMember] { shelves.values.flatMap { $0 } }

    /// The index in its shelf's member list the window had when it last left a shelf.
    public func lastIndex(of window: UInt32) -> Int? {
        lastIndexes[window]
    }

    /// Puts a window on `key`: as the newest member, or at `index` (clamped to the member count)
    /// when given. A window already on a shelf moves here and keeps the size it had before it
    /// first joined one. Returns the shelf it left, if another one.
    @discardableResult
    public mutating func park(_ member: ShelfMember, on key: ShelfKey, at index: Int? = nil) -> ShelfKey? {
        var kept = member
        kept.group = nil
        var left: ShelfKey?
        if let (from, previous) = take(member.window) {
            kept.size = previous.size
            if from != key { left = from }
        }
        let count = shelves[key]?.count ?? 0
        shelves[key, default: []].insert(kept, at: index.map { max(0, min($0, count)) } ?? count)
        lastShelf[member.window] = key
        remember(member.window)
        return left
    }

    /// The top a window's slot had when it last left a shelf.
    public func lastTop(of window: UInt32) -> Double? { lastTops[window] }

    /// Notes where a leaving window's slot stood (the app knows the tops, the book the order).
    public mutating func noteTop(_ top: Double, of window: UInt32) {
        lastTops[window] = top
        remember(window)
    }

    /// Marks a window as just used by the ⇧F3 memory, and forgets the ones used longest ago that
    /// are not shelved now while more than `memoryLimit` are known.
    private mutating func remember(_ window: UInt32) {
        memoryOrder.removeAll { $0 == window }
        memoryOrder.append(window)
        guard memoryOrder.count > Self.memoryLimit else { return }
        var excess = memoryOrder.count - Self.memoryLimit
        var kept: [UInt32] = []
        for id in memoryOrder {
            guard excess > 0, shelf(of: id) == nil else {
                kept.append(id)
                continue
            }
            excess -= 1
            lastShelf[id] = nil
            lastIndexes[id] = nil
            lastTops[id] = nil
        }
        memoryOrder = kept
    }

    /// Shuffles a stack (the user activated a back card): the window becomes the front card of
    /// its stack, and the cards that were in front of it move one step back. Returns the shelf
    /// when the order changed; nil when the window is not shelved, alone, or already in front.
    @discardableResult
    public mutating func bringToFront(_ window: UInt32) -> ShelfKey? {
        guard let key = shelf(of: window), var members = shelves[key],
              let index = members.firstIndex(where: { $0.window == window }) else { return nil }
        let slot = members[index].slotKey
        guard let last = members.lastIndex(where: { $0.slotKey == slot }), last != index else { return nil }
        let member = members.remove(at: index)
        members.insert(member, at: last)
        shelves[key] = members
        return key
    }

    /// The shelf's slots in column order (a slot is a stack, back card first), as the members
    /// appear: a stack sits where its first card is.
    public func slots(of key: ShelfKey) -> [[ShelfMember]] {
        var order: [UInt32] = []
        var bySlot: [UInt32: [ShelfMember]] = [:]
        for member in members(of: key) {
            if bySlot[member.slotKey] == nil { order.append(member.slotKey) }
            bySlot[member.slotKey, default: []].append(member)
        }
        return order.map { bySlot[$0]! }
    }

    /// Stacks a window onto a shelved window: it joins that window's slot as its front card,
    /// leaving any shelf it was on. Returns the shelf, or nil when `target` isn't shelved or is
    /// the window itself.
    @discardableResult
    public mutating func stack(_ member: ShelfMember, onto target: UInt32) -> ShelfKey? {
        guard member.window != target, let key = shelf(of: target) else { return nil }
        var kept = member
        if let (_, previous) = take(member.window) { kept.size = previous.size }
        guard var members = shelves[key], let base = members.first(where: { $0.window == target })?.slotKey,
              let last = members.lastIndex(where: { $0.slotKey == base }) else { return nil }
        kept.group = base
        members.insert(kept, at: last + 1)
        // The first card of the slot carries the group too, so the slot stays one when it leaves.
        for index in members.indices where members[index].window == base { members[index].group = base }
        shelves[key] = members
        lastShelf[member.window] = key
        remember(member.window)
        return key
    }

    /// Takes a window off its shelf. Returns the shelf it was on.
    @discardableResult
    public mutating func release(_ window: UInt32) -> ShelfKey? {
        take(window)?.key
    }

    /// Where ⇧F3 sends a window on `display`: the shelf it was last on, if that side exists right
    /// now (`available`); otherwise the side with fewer members, on a tie `closerSide` (the side
    /// nearer the window), else the first available side.
    public func returnShelf(for window: UInt32, on display: String, available: [ShelfSide], closerSide: ShelfSide? = nil) -> ShelfKey? {
        if let key = lastShelf[window], key.display == display, available.contains(key.side) { return key }
        let counts = available.map { (side: $0, count: members(of: ShelfKey(display: display, side: $0)).count) }
        guard let fewest = counts.map(\.count).min() else { return nil }
        let emptiest = counts.filter { $0.count == fewest }.map(\.side)
        let side = closerSide.flatMap { emptiest.contains($0) ? $0 : nil } ?? emptiest[0]
        return ShelfKey(display: display, side: side)
    }

    /// Takes every window of a process off its shelf (the app quit). Returns the shelves touched.
    public mutating func release(pid: Int32) -> Set<ShelfKey> {
        var touched: Set<ShelfKey> = []
        for (key, members) in shelves where members.contains(where: { $0.pid == pid }) {
            let rest = Self.rekeyed(members.filter { $0.pid != pid })
            shelves[key] = rest.isEmpty ? nil : rest
            touched.insert(key)
        }
        return touched
    }

    /// Keeps only the members of `key` that `stays` approves of. Returns the windows dropped.
    @discardableResult
    public mutating func prune(_ key: ShelfKey, keeping stays: (ShelfMember) -> Bool) -> [UInt32] {
        guard let members = shelves[key] else { return [] }
        let rest = Self.rekeyed(members.filter(stays))
        shelves[key] = rest.isEmpty ? nil : rest
        return members.filter { !stays($0) }.map(\.window)
    }

    /// Forgets a whole shelf (its display or zone is gone).
    public mutating func drop(_ key: ShelfKey) {
        shelves[key] = nil
    }

    /// Keeps the stacks right after cards left: a stack is keyed by its first card's window
    /// number, so when that card is gone the rest are re-keyed to the first remaining card; a
    /// stack left with one card is a plain slot again. Without this a card parked again on the
    /// same shelf would fall back into its old stack (SPEC §6: dragging a card out unstacks it).
    static func rekeyed(_ members: [ShelfMember]) -> [ShelfMember] {
        var counts: [UInt32: Int] = [:]
        for member in members { if let group = member.group { counts[group, default: 0] += 1 } }
        var newKey: [UInt32: UInt32] = [:]
        for member in members {
            guard let group = member.group, newKey[group] == nil else { continue }
            let baseStays = members.contains { $0.window == group && $0.group == group }
            newKey[group] = baseStays ? group : member.window
        }
        return members.map { member in
            guard let group = member.group else { return member }
            var kept = member
            kept.group = counts[group, default: 0] > 1 ? newKey[group] : nil
            return kept
        }
    }

    private mutating func take(_ window: UInt32) -> (key: ShelfKey, member: ShelfMember)? {
        for (key, members) in shelves {
            if let index = members.firstIndex(where: { $0.window == window }) {
                var rest = members
                let member = rest.remove(at: index)
                lastIndexes[window] = index
                rest = Self.rekeyed(rest)
                shelves[key] = rest.isEmpty ? nil : rest
                return (key, member)
            }
        }
        return nil
    }
}
