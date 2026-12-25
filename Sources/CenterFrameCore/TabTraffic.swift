/// Windows going into and out of tabs on one display never pour at the same time (SPEC §7
/// "Hover"): a window called out of its tab while another one on the same display is still
/// going back into its tab waits until that one is fully in (picture poured, real window
/// parked). The two never move at the same time.
/// Pure bookkeeping; the app tells it when a window starts and finishes going back, and asks
/// before a window comes out.
public struct TabTraffic: Equatable, Sendable {
    /// The longest a window coming out waits for others going in (a going-back that never
    /// reports its end, e.g. its layout gave up, never blocks the next reveal for long).
    public static let maxWait: Double = 1.5

    /// How long a window's picture pours into or out of its tab (the Genie funnel).
    public static let genieDuration: Double = 0.25
    /// Going back because another tab was pointed at: quicker, so a switch from tab to tab
    /// (back, then out) takes under half a second of motion and still never overlaps.
    public static let hurriedGenieDuration: Double = 0.2

    private struct Closing: Equatable, Sendable {
        var display: String
        var since: Double
        var hurried: Bool
    }
    private var closing: [UInt32: Closing] = [:]

    public init() {}

    /// `window` starts going back into its tab on `display` (the display it was out on) at `now`.
    /// `hurried`: another window waits to come out there (a switch from tab to tab). Entries past
    /// `maxWait` (a going-back that never reported its end) go here, so none lingers.
    public mutating func startsClosing(_ window: UInt32, on display: String, now: Double, hurried: Bool = false) {
        closing = closing.filter { now - $0.value.since < Self.maxWait }
        closing[window] = Closing(display: display, since: now, hurried: hurried)
    }

    /// `window` is fully back in its tab, or will not go back after all (it left its shelf, came
    /// out again).
    public mutating func finished(_ window: UInt32) {
        closing[window] = nil
    }

    /// Whether `window`, about to come out on `display` at `now`, must still wait: another window
    /// on that display is going back, for less than `maxWait`.
    public func mustWait(_ window: UInt32, on display: String, now: Double) -> Bool {
        closing.contains { id, entry in id != window && entry.display == display && now - entry.since < Self.maxWait }
    }

    /// How long `window`'s picture takes into its tab at `now`: quicker when another window
    /// waits (a hurried going-back older than `maxWait` no longer counts).
    public func genieDuration(into window: UInt32, now: Double) -> Double {
        guard let entry = closing[window], entry.hurried, now - entry.since < Self.maxWait else { return Self.genieDuration }
        return Self.hurriedGenieDuration
    }
}
