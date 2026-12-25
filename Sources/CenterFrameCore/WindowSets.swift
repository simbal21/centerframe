import Foundation

/// Window sets (SPEC §12): a named snapshot of where the windows of regular apps were,
/// to put them back with one click. Only app identity, window title, frame and shelf place are
/// kept, never window contents. Pure model; the app reads, opens and moves windows.

/// One window of a set.
public struct WindowSetEntry: Codable, Equatable, Sendable {
    /// The app, by bundle identifier (an app that is not running is opened on restore).
    public var bundleID: String
    /// The window title when Accessibility could read it; used to find the same window again.
    public var title: String?
    /// The frame in top-left screen coordinates. For a shelved window, its own size there (for
    /// one behind a tab: the size it comes out at, from CenterFrame's record, not the hiding spot).
    public var frame: ScreenRect
    /// The side it was shelved on (`nil` when it was a free window).
    public var shelf: ShelfSide?
    /// The display it was shelved on (identity key); only with `shelf`.
    public var displayKey: String?
    /// Its top on the shelf (a tab's top for a window behind a tab); only with `shelf`. Whether it
    /// waited behind a tab is not kept: the shelf decides that again on restore.
    public var shelfTop: Double?

    public init(bundleID: String, title: String? = nil, frame: ScreenRect, shelf: ShelfSide? = nil, displayKey: String? = nil,
                shelfTop: Double? = nil) {
        self.bundleID = bundleID
        self.title = title
        self.frame = frame
        self.shelf = shelf
        self.displayKey = shelf == nil ? nil : displayKey
        self.shelfTop = shelf == nil ? nil : shelfTop
    }

    /// Files from earlier builds may also carry `behindTab`; it is ignored.
    private enum CodingKeys: String, CodingKey { case bundleID, title, frame, shelf, displayKey, shelfTop }

    /// Entries saved before shelf tops existed read without one (they join the shelf at its end).
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(bundleID: try c.decode(String.self, forKey: .bundleID),
                  title: try c.decodeIfPresent(String.self, forKey: .title),
                  frame: try c.decode(ScreenRect.self, forKey: .frame),
                  shelf: try c.decodeIfPresent(ShelfSide.self, forKey: .shelf),
                  displayKey: try c.decodeIfPresent(String.self, forKey: .displayKey),
                  shelfTop: try c.decodeIfPresent(Double.self, forKey: .shelfTop))
    }
}

/// A named arrangement.
public struct WindowSet: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var name: String
    public var entries: [WindowSetEntry]
    public var savedAt: Date

    public init(id: UUID = UUID(), name: String, entries: [WindowSetEntry], savedAt: Date = Date()) {
        self.id = id
        self.name = name
        self.entries = entries
        self.savedAt = savedAt
    }
}

/// All saved sets and which one was restored last (its menu item has the checkmark).
public struct WindowSetLibrary: Equatable, Sendable {
    /// More sets than this are refused (the menu stays short).
    public static let maxSets = 12
    /// Longest name kept.
    static let maxNameLength = 40

    public private(set) var sets: [WindowSet]
    public var lastRestoredID: UUID?

    public init(sets: [WindowSet] = [], lastRestoredID: UUID? = nil) {
        self.sets = Array(sets.prefix(Self.maxSets))
        self.lastRestoredID = lastRestoredID
    }

    public var isFull: Bool { sets.count >= Self.maxSets }

    public static func cleanName(_ raw: String) -> String {
        String(raw.trimmingCharacters(in: .whitespacesAndNewlines).prefix(maxNameLength))
    }

    /// Saves a set. A set with the same name (ignoring case) is replaced and keeps its place.
    /// Returns false when the name is empty or the library is full.
    @discardableResult
    public mutating func save(_ set: WindowSet) -> Bool {
        var set = set
        set.name = Self.cleanName(set.name)
        guard !set.name.isEmpty else { return false }
        if let index = sets.firstIndex(where: { $0.name.caseInsensitiveCompare(set.name) == .orderedSame }) {
            if lastRestoredID == sets[index].id { lastRestoredID = set.id }
            sets[index] = set
            return true
        }
        guard !isFull else { return false }
        sets.append(set)
        return true
    }

    public mutating func delete(_ id: UUID) {
        sets.removeAll { $0.id == id }
        if lastRestoredID == id { lastRestoredID = nil }
    }

    public func set(withID id: UUID) -> WindowSet? { sets.first { $0.id == id } }

    var lastRestored: WindowSet? { lastRestoredID.flatMap(set(withID:)) }
}
