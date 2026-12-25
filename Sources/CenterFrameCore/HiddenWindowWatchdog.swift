/// The hard rule (SPEC §9): a window may be out of sight only while a tab for it is reachable. This
/// watches the two sets and names the windows that broke the rule for longer than a short
/// grace (a tab being created must not trip it). Pure; the app supplies the sets and the clock.
public struct HiddenWindowWatchdog: Sendable {
    /// How long a window may be hidden without a visible tab.
    public static let grace: Double = 1.5

    /// Per window: when it was first seen hidden without a visible tab, on the watchdog's own
    /// clock (which stands still while paused).
    private var since: [UInt32: Double] = [:]
    /// Paused since then (`pause`); nil: running.
    private var pausedAt: Double?
    /// Time spent paused so far: the watchdog's clock is `now - pausedTotal`.
    private var pausedTotal: Double = 0

    public init() {}

    /// Only displays are changing (`SystemCalm.isDisplayOnlyUnrest`): nothing is released, but
    /// the clocks keep what they have counted and go on from there at the next check. Sleep,
    /// lock and the other away states start them over instead (a new watchdog).
    public mutating func pause(now: Double) {
        if pausedAt == nil { pausedAt = now }
    }

    /// The windows hidden without a visible tab for longer than the grace. A window that is
    /// no longer hidden, or has a visible tab again, is forgotten (its clock starts over).
    /// Orphans stay tracked until they are gone from `hidden`, so a failed return is reported again.
    public mutating func orphans(hidden: Set<UInt32>, withVisibleTab: Set<UInt32>, now: Double) -> [UInt32] {
        if let pausedAt {
            pausedTotal += max(now - pausedAt, 0)
            self.pausedAt = nil
        }
        let clock = now - pausedTotal
        let exposed = hidden.subtracting(withVisibleTab)
        since = since.filter { exposed.contains($0.key) }
        var result: [UInt32] = []
        for id in exposed.sorted() {
            let first = since[id] ?? clock
            since[id] = first
            if clock - first > Self.grace { result.append(id) }
        }
        return result
    }

    /// Whether the check is skipped because this is a full-screen Space (panels are ordered in but
    /// none is on this Space). Never with only the MacBook (`ownDesktopMode`): panels stay on their
    /// own desktop there, so a desktop without panels is an ordinary one. Never while a hidden
    /// window is on this Space (`hiddenWindowOnThisSpace`): it needs a tab here.
    public static func skipsCheck(ownDesktopMode: Bool, panelOrderedIn: Bool, panelOnActiveSpace: Bool,
                                  hiddenWindowOnThisSpace: Bool) -> Bool {
        !ownDesktopMode && panelOrderedIn && !panelOnActiveSpace && !hiddenWindowOnThisSpace
    }

    /// Whether a tab's panel counts as reachable for the rule. State, not geometry: it is ordered
    /// in on the active Space and either overlaps a display, or is tucked by auto-hide (an
    /// intentional Dock-like state: entirely past the edge or faded out in place, and the mouse at
    /// the edge calls it back).
    public static func tabIsReachable(orderedIn: Bool, onActiveSpace: Bool, overlapsDisplay: Bool, tucked: Bool) -> Bool {
        orderedIn && onActiveSpace && (overlapsDisplay || tucked)
    }
}
