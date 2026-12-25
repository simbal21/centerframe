/// A window that exists now.
public struct WindowCandidate: Equatable, Sendable {
    public var id: UInt32
    public var bundleID: String
    public var title: String?

    public init(id: UInt32, bundleID: String, title: String? = nil) {
        self.id = id
        self.bundleID = bundleID
        self.title = title
    }
}

/// Which current window stands for which saved entry, and which apps must be opened first
/// (SPEC §12 "Restore").
public enum WindowSetMatching {
    /// How long a restore waits for the windows of the apps it opened.
    public static let launchWait: Double = 10

    /// Result: entry index → window ID. Per app: entries with a title first take the window with
    /// the same title; the rest take that app's remaining windows in order (the n-th saved window
    /// of the app gets the n-th unused one). A window serves one entry; entries without a window
    /// are absent from the result. `windows` in front-to-back order.
    ///
    /// For windows that appear after an app was opened, ask again with `among` (the entries still
    /// waiting) and `taken` (windows already given to an entry): only those entries are matched,
    /// only to the other windows.
    public static func assign(_ entries: [WindowSetEntry], to windows: [WindowCandidate],
                              among: Set<Int>? = nil, taken: Set<UInt32> = []) -> [Int: UInt32] {
        var result: [Int: UInt32] = [:]
        var used = taken
        let wanted = entries.indices.filter { among?.contains($0) ?? true }
        for bundle in Set(wanted.map { entries[$0].bundleID }) {
            let mine = wanted.filter { entries[$0].bundleID == bundle }
            let candidates = windows.filter { $0.bundleID == bundle && !taken.contains($0.id) }
            guard !candidates.isEmpty else { continue }
            for index in mine {
                guard let title = entries[index].title, !title.isEmpty,
                      let match = candidates.first(where: { $0.title == title && !used.contains($0.id) }) else { continue }
                result[index] = match.id
                used.insert(match.id)
            }
            var free = candidates.filter { !used.contains($0.id) }.makeIterator()
            for index in mine where result[index] == nil {
                guard let next = free.next() else { break }
                result[index] = next.id
                used.insert(next.id)
            }
        }
        return result
    }

    /// The apps a restore must open (without activating them): every app of the set that is not
    /// running, once each, in the set's order.
    public static func appsToLaunch(_ entries: [WindowSetEntry], running: Set<String>) -> [String] {
        var seen = Set<String>()
        return entries.map(\.bundleID).filter { !running.contains($0) && seen.insert($0).inserted }
    }
}
