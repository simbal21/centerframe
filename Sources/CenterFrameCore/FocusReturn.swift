/// Who gets the keyboard back when a revealed window goes back behind its tab (SPEC §7): the app
/// that was in front when it came out, unless the user clicked into it (in it, or on its tab).
/// One claim per window out (`Key`: the app uses the window number), so windows out on
/// different lanes or displays never steer each other. `App` is the app's handle (the app uses
/// `NSRunningApplication`). Pure.
///
/// A claim is a list: when the app in front was itself the app of another window out of its tab
/// (`after`), that window's claim follows (B pinned while A is out: Y, then what A would give).
/// The keyboard goes to the first app of the list that still has a window in sight (`inSight`),
/// never to one whose only window went back behind its tab.
public struct FocusReturn<Key: Hashable, App> {
    private var previous: [Key: [App]] = [:]
    private var clicked: Set<Key> = []

    public init() {}

    public mutating func noteClick(on key: Key) { clicked.insert(key) }

    /// Keeps the first app noted per reveal. `after`: the window out of its tab that `front` is
    /// the app of; its claim comes next.
    public mutating func remember(_ front: App, for key: Key, after earlier: Key? = nil) {
        guard previous[key] == nil else { return }
        previous[key] = [front] + (earlier.flatMap { $0 == key ? nil : previous[$0] } ?? [])
    }

    /// The claim of `from` passes on to `to` (a hover switched from tab to tab): unless `from`
    /// was clicked, `to` gives the keyboard back to whom `from` would have.
    public mutating func handOver(from: Key, to: Key) {
        let claim = takeClaim(for: from)
        if !claim.isEmpty, previous[to] == nil { previous[to] = claim }
    }

    /// The reveal of `key` ended without going back the usual way (torn out, its display gone,
    /// focus mode off, its window left the shelf, its app hidden): nothing of it may steer a
    /// later reveal.
    public mutating func forget(_ key: Key) {
        previous[key] = nil
        clicked.remove(key)
    }

    /// The window of `key` goes back: the app to hand the keyboard to, if any. Clears the reveal.
    /// `putAway`: the user put it away on purpose (a click on its pinned tab, SPEC §7 "Pinned"):
    /// the app in front before gets the keyboard back even though the window was clicked, as
    /// after ⌘H. `inSight`: whether an app still has a window in sight; the first of the claim
    /// that has one gets it.
    public mutating func takeReturn(for key: Key, putAway: Bool = false, inSight: (App) -> Bool = { _ in true }) -> App? {
        takeClaim(for: key, putAway: putAway).first(where: inSight)
    }

    private mutating func takeClaim(for key: Key, putAway: Bool = false) -> [App] {
        let wasClicked = clicked.remove(key) != nil
        guard let claim = previous.removeValue(forKey: key), !wasClicked || putAway else { return [] }
        return claim
    }
}
