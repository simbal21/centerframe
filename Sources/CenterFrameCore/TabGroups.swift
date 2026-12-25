import Foundation

/// Which group a tab stands in (SPEC §7 "Groups"): one the user made, an automatic group of one
/// app's tabs (named after the app), or the automatic "More" group of a lane without free height
/// for all its tabs.
public enum TabGroupID: Hashable, Sendable {
    case user(Int)
    case app(String)
    case more
}

/// A group the user made: its members in order (the fan shows them top-down, the gradient runs
/// through their colours in this order) and the name the user gave it, if any.
public struct TabGroup: Codable, Equatable, Sendable {
    public var id: Int
    /// nil: named from its members (`TabGroupName.suggest`), so the name follows them.
    public var customName: String?
    public var members: [UInt32]

    public init(id: Int, customName: String? = nil, members: [UInt32]) {
        self.id = id
        self.customName = customName
        self.members = members
    }
}

/// The groups the user made, and every edit of them (SPEC §7 "Groups"). A window is in one group
/// at most; a group needs two members (a group of one dissolves). Pure.
public struct TabGroupBook: Equatable, Sendable {
    public private(set) var groups: [TabGroup] = []
    /// A name is cut to this many characters.
    public static let maxNameLength = 40

    public init(groups: [TabGroup] = []) {
        var seen: Set<UInt32> = []
        var ids: Set<Int> = []
        for var group in groups where ids.insert(group.id).inserted {
            group.members = group.members.filter { seen.insert($0).inserted }
            group.customName = group.customName.flatMap(Self.cleanName)
            if group.members.count >= 2 { self.groups.append(group) }
        }
    }

    public func group(of window: UInt32) -> TabGroup? { groups.first { $0.members.contains(window) } }

    public func group(withID id: Int) -> TabGroup? { groups.first { $0.id == id } }

    /// The group a window is in and its place there.
    public func ref(of window: UInt32) -> (id: Int, position: Int)? {
        for group in groups {
            if let position = group.members.firstIndex(of: window) { return (group.id, position) }
        }
        return nil
    }

    /// Drag-and-hold onto a tab, or "New Group with": `window` leaves its group and joins
    /// `target`'s group (at its end), or the two make a new group, the target first. Returns
    /// the group's ID; nil when the two are the same window.
    @discardableResult
    public mutating func join(_ window: UInt32, onto target: UInt32) -> Int? {
        guard window != target else { return nil }
        if group(of: target)?.members.contains(window) == true { return group(of: target)?.id }
        remove(window)
        if let index = groups.firstIndex(where: { $0.members.contains(target) }) {
            groups[index].members.append(window)
            return groups[index].id
        }
        let id = (groups.map(\.id).max() ?? 0) + 1
        groups.append(TabGroup(id: id, members: [target, window]))
        return id
    }

    /// "Add to Group ▸": `window` leaves its group and joins group `id` at its end.
    @discardableResult
    public mutating func add(_ window: UInt32, toGroup id: Int) -> Bool {
        guard let existing = group(withID: id), !existing.members.contains(window) else { return false }
        remove(window)
        guard let index = groups.firstIndex(where: { $0.id == id }) else { return false }
        groups[index].members.append(window)
        return true
    }

    /// The window leaves its group (dragged out of the fan, gone, carried away); a group left
    /// with one member dissolves.
    public mutating func remove(_ window: UInt32) {
        for index in groups.indices { groups[index].members.removeAll { $0 == window } }
        groups.removeAll { $0.members.count < 2 }
    }

    /// "Ungroup": the group goes; returns its members.
    @discardableResult
    public mutating func ungroup(_ id: Int) -> [UInt32] {
        guard let index = groups.firstIndex(where: { $0.id == id }) else { return [] }
        return groups.remove(at: index).members
    }

    /// "Rename Group…": trimmed and cut to `maxNameLength`; an empty name goes back to the
    /// suggested one.
    public mutating func rename(_ id: Int, to name: String) {
        guard let index = groups.firstIndex(where: { $0.id == id }) else { return }
        groups[index].customName = Self.cleanName(name)
    }

    static func cleanName(_ name: String) -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ")
        guard !trimmed.isEmpty else { return nil }
        return String(trimmed.prefix(maxNameLength))
    }

    /// Members on another shelf than the group's first member that is on one leave (a group stands
    /// in one lane). A member on no shelf leaves only when nothing waits for it any more
    /// (`waiting`: a record still owed a way back, or its window still there, e.g. on another
    /// desktop or while Accessibility does not answer yet). Groups left with one member dissolve.
    public mutating func prune(shelf: (UInt32) -> ShelfKey?, waiting: (UInt32) -> Bool) {
        for index in groups.indices {
            let home = groups[index].members.lazy.compactMap(shelf).first
            groups[index].members.removeAll { member in
                guard let key = shelf(member) else { return !waiting(member) }
                return key != home
            }
        }
        groups.removeAll { $0.members.count < 2 }
    }

    /// Keeps only windows that `exists` knows (a file read after a relaunch).
    public mutating func keepOnly(_ exists: (UInt32) -> Bool) {
        for index in groups.indices { groups[index].members.removeAll { !exists($0) } }
        groups.removeAll { $0.members.count < 2 }
    }
}

/// The file `tab-groups.json` (SPEC §7 "Groups"): the boot it was written in and the groups.
/// Groups survive a relaunch of CenterFrame in the same boot, never a restart of the Mac (window
/// numbers start over then, MACOS.md fact 30).
public enum TabGroupFile {
    public static let fileName = "tab-groups.json"
    static let currentVersion = 1

    private struct Payload: Codable {
        var version: Int
        var bootTime: Double
        var groups: [TabGroup]
    }

    public static func encode(_ book: TabGroupBook, bootTime: Double) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(Payload(version: currentVersion, bootTime: bootTime, groups: book.groups))
    }

    /// The groups of a file written in this boot, with windows `exists` does not know dropped;
    /// empty for another boot, a newer version, or a file that cannot be read.
    public static func decode(_ data: Data, bootTime: Double, exists: (UInt32) -> Bool) -> TabGroupBook {
        guard let payload = try? JSONDecoder().decode(Payload.self, from: data), payload.version <= currentVersion,
              !BootSession.isNew(stored: payload.bootTime, current: bootTime) else { return TabGroupBook() }
        var book = TabGroupBook(groups: payload.groups)
        book.keepOnly(exists)
        return book
    }
}

/// A tab in a tab group, as the layout places it: which group, its place there, and its own tab
/// in the group's open fan (its window comes out beside that one).
public struct TabGroupMark: Equatable, Sendable {
    public var id: TabGroupID
    public var position: Int
    public var member: ScreenRect
    /// Whether the fan opens upward (else downward).
    public var upward: Bool

    public init(id: TabGroupID, position: Int, member: ScreenRect, upward: Bool) {
        self.id = id
        self.position = position
        self.member = member
        self.upward = upward
    }
}

extension TabGroupID {
    /// Whether a member can be dragged out of its open fan into the lane as a tab of its own:
    /// a user group's, or an automatic app group's; not "More", the lane's own overflow.
    public var canBeLeft: Bool {
        if case .more = self { return false }
        return true
    }
}
