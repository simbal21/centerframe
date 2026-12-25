/// The windows CenterFrame still owes a way back (SPEC §9, DECISIONS D7): records from the last
/// run not resolved yet, and windows that left their shelf while out of sight and are not back
/// on screen yet. They stay here, and in the record file, until each one is back or gone.
///
/// Passes over the list wait on Accessibility, so the list can change while one runs: every
/// entry has a serial number, and a pass removes exactly the entries it resolved. An entry
/// added (or replaced) meanwhile survives the pass; one taken off meanwhile stays off. Pure.
public struct PendingRecords: Equatable, Sendable {
    public struct Entry: Equatable, Sendable {
        public let serial: Int
        public var record: ShelfRecord
        /// Failed returns in a row (a hung app), and when the next try is due.
        public var failures = 0
        public var nextTry: Double = 0
    }

    public private(set) var entries: [Entry] = []
    private var nextSerial = 0

    public init() {}

    public var records: [ShelfRecord] { entries.map(\.record) }
    public var isEmpty: Bool { entries.isEmpty }

    public func contains(window: UInt32) -> Bool { entries.contains { $0.record.window == window } }

    /// Adds a record. One for the same window is replaced: the newest knows best.
    public mutating func add(_ record: ShelfRecord) {
        entries.removeAll { $0.record.window == record.window }
        entries.append(Entry(serial: nextSerial, record: record))
        nextSerial += 1
    }

    /// The window is handled elsewhere now (it joined a shelf again, or is known to be back).
    @discardableResult
    public mutating func remove(window: UInt32) -> Bool {
        let before = entries.count
        entries.removeAll { $0.record.window == window }
        return entries.count != before
    }

    /// A pass is done: the entries it resolved (by serial) go. Entries added or replaced while
    /// it ran have new serials and stay.
    public mutating func finish(resolved serials: Set<Int>) {
        entries.removeAll { serials.contains($0.serial) }
    }

    // MARK: Retrying returns

    /// After this many failed returns in a row the next try waits this long: 5 s, 10 s, 20 s,
    /// then every 30 s. An app that hangs is not asked again at every check.
    public static func retryDelay(afterFailures failures: Int) -> Double {
        guard failures > 0 else { return 0 }
        var delay = 5.0
        for _ in 1..<failures { delay *= 2 }
        return min(delay, 30)
    }

    /// The return of this entry failed at `now`. Ignored when the entry was replaced meanwhile.
    public mutating func returnFailed(serial: Int, now: Double) {
        guard let index = entries.firstIndex(where: { $0.serial == serial }) else { return }
        entries[index].failures += 1
        entries[index].nextTry = now + Self.retryDelay(afterFailures: entries[index].failures)
    }

    /// The entries a pass should try at `now`; `force` (the user asked, quitting) tries every one.
    public func due(now: Double, force: Bool) -> [Entry] {
        force ? entries : entries.filter { $0.nextTry <= now }
    }

    /// "Bring All Windows Back": every entry is only brought back on screen from now on, never
    /// put behind a tab again.
    public mutating func makeBringBackOnly() {
        for index in entries.indices { entries[index].record.bringBackOnly = true }
    }
}
