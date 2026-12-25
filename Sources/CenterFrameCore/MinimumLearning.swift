/// Learning an app's minimum window size (SPEC §6 "Always inside the strip", MACOS.md fact 102). A window that stays
/// larger than the slot it was given may have a real minimum (Calendar), or may just be slow to
/// shrink (Safari animates its resizing). Only a window that, after being asked again and given time, is *consistently*
/// larger than the target counts as having a minimum. Pure; the app reads the frames.
public enum MinimumLearning {
    public enum Decision: Equatable, Sendable {
        /// Nothing to change.
        case keep
        /// The window was seen smaller than the minimum on record: it was wrong.
        case forget
        /// The window really keeps at least this size.
        case learn(ScreenSize)
    }

    /// Reads closer than this agree with each other (the app has settled).
    static let agreement: Double = 2
    /// Slack when comparing a read with a target (rounding by the app).
    static let slack: Double = 1

    /// - target: the size the window was asked to take.
    /// - first: the size read after the move; nil when the read failed.
    /// - second: the size read after asking again and waiting; nil when no second read was needed
    ///   (the first fit) or it failed.
    /// - known: the minimum on record for this window on this shelf.
    /// Only a plain placement in the column is asked about (the app decides that: a reveal out of
    /// a tab or a grown window is not a slot and teaches nothing).
    public static func decide(target: ScreenSize, first: ScreenSize?, second: ScreenSize?,
                              known: ScreenSize?) -> Decision {
        // The last read is the one that counts (the app has had time); a read smaller than what
        // was learned on either axis proves the record wrong.
        let reads = [first, second].compactMap { $0 }
        if let known {
            for read in reads where read.width + slack < known.width || read.height + slack < known.height {
                return .forget
            }
        }
        guard let first, let second else { return .keep }
        // Per axis: both reads exceed the target and agree with each other.
        func axis(_ f: Double, _ s: Double, _ t: Double) -> Double? {
            guard f > t + slack, s > t + slack, abs(f - s) <= agreement else { return nil }
            return max(f, s)
        }
        let w = axis(first.width, second.width, target.width)
        let h = axis(first.height, second.height, target.height)
        guard w != nil || h != nil else { return .keep }
        let minimum = ScreenSize(width: w ?? known?.width ?? 0, height: h ?? known?.height ?? 0)
        return minimum == known ? .keep : .learn(minimum)
    }
}

extension MinimumLearning {
    /// Whether a third read is needed (SPEC §6 "Always inside the strip"): after the re-ask the
    /// window is still larger than the target, but it was still changing between the two reads
    /// (an app animating its resize). The app reads once more after the settle wait and decides
    /// on the last two reads, so a window that really keeps a larger size is never left
    /// sticking out undecided.
    public static func needsAnotherRead(target: ScreenSize, first: ScreenSize?, second: ScreenSize?) -> Bool {
        guard let first, let second else { return false }
        func open(_ f: Double, _ s: Double, _ t: Double) -> Bool { s > t + slack && abs(f - s) > agreement }
        return open(first.width, second.width, target.width) || open(first.height, second.height, target.height)
    }
}

/// The minimums on record, each tied to the shelf it was learned on. A window that moves to
/// another shelf (or leaves its tab for a monitor shelf or a stack) never carries one along: the
/// lookup finds nothing for a shelf other than the one it was learned on.
public struct LearnedMinimums: Equatable, Sendable {
    private struct Entry: Equatable, Sendable {
        var size: ScreenSize
        var shelf: ShelfKey
    }
    private var entries: [UInt32: Entry] = [:]

    public init() {}

    /// The minimum learned for `window` on `shelf`, if any.
    public func size(of window: UInt32, on shelf: ShelfKey) -> ScreenSize? {
        guard let entry = entries[window], entry.shelf == shelf else { return nil }
        return entry.size
    }

    /// Applies a decision made for `window` on `shelf`. Returns whether the record changed (the
    /// column must be packed again).
    @discardableResult
    public mutating func apply(_ decision: MinimumLearning.Decision, window: UInt32, on shelf: ShelfKey) -> Bool {
        switch decision {
        case .keep: return false
        case .forget: return entries.removeValue(forKey: window) != nil
        case .learn(let size):
            let entry = Entry(size: size, shelf: shelf)
            guard entries[window] != entry else { return false }
            entries[window] = entry
            return true
        }
    }

    /// The window left its shelf or tab, or is gone.
    public mutating func forget(_ window: UInt32) {
        entries[window] = nil
    }
}
