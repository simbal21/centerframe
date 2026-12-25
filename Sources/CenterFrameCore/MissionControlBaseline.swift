/// The baseline for telling Mission Control apart (MACOS.md fact 23): the fewest screen-sized Dock
/// windows ever counted on this Space. More than that is Mission Control. Pure; the app counts the
/// windows and asks this.
///
/// While the system sleeps or locks, the count reads 0. Learning from that would make every normal
/// desktop look like Mission Control afterwards, so the baseline is held during that time and
/// starts over once things are calm again.
public struct MissionControlBaseline: Sendable, Equatable {
    /// The fewest count seen since the baseline started over; nil until the first count.
    public private(set) var baseline: Int?
    /// While held, counts are not learned from and never mean Mission Control.
    public private(set) var held = false

    public init() {}

    /// Whether `count` is more than the baseline. The first count (and any lower one) becomes the
    /// baseline, unless the baseline is held: then the count teaches nothing and says no.
    public mutating func isShowing(count: Int) -> Bool {
        guard !held else { return false }
        let fewest = min(baseline ?? count, count)
        baseline = fewest
        return count > fewest
    }

    /// The system is asleep, locked or otherwise unsettled: counts are not trusted until `startOver()`.
    public mutating func hold() {
        held = true
        baseline = nil
    }

    /// Things are calm again (or the Space changed): the next count is the new baseline.
    public mutating func startOver() {
        held = false
        baseline = nil
    }
}
