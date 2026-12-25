import CoreGraphics
import CenterFrameCore

/// Every window out of sight, in its two lifetimes (SPEC §9, DECISIONS D7):
/// - **hidden**: on a shelf and out of sight right now (behind a tab, or not yet confirmed back
///   on screen), with the shelf it went out of sight on;
/// - **owed**: off its shelf (or from the last run's record) but not back on screen yet. It stays
///   here, and in the record file, until it is back or gone: this outlives membership on purpose.
/// A hidden window that leaves its shelf moves from the first list to the second.
struct HiddenLedger {
    private(set) var hidden: [CGWindowID: ShelfKey] = [:]
    private(set) var owed = PendingRecords()
    /// The elements of owed windows, when known (memory only; the file has window numbers).
    private var refs: [CGWindowID: WindowRef] = [:]

    var hiddenIDs: Set<CGWindowID> { Set(hidden.keys) }
    func isHidden(_ id: CGWindowID) -> Bool { hidden[id] != nil }
    func isOwed(_ id: CGWindowID) -> Bool { owed.contains(window: id) }
    var isEmpty: Bool { hidden.isEmpty && owed.isEmpty }
    /// Windows out of sight, each counted once.
    var outOfSightCount: Int { hiddenIDs.union(owed.records.map { CGWindowID($0.window) }).count }

    /// Which of the two lists hold anything (the backstop and the corner cover follow changes).
    struct Presence: Equatable {
        let hidden: Bool
        let owed: Bool
    }
    var presence: Presence { Presence(hidden: !hidden.isEmpty, owed: !owed.isEmpty) }

    // MARK: Hidden

    mutating func hide(_ id: CGWindowID, on key: ShelfKey) { hidden[id] = key }

    /// Back on screen (or off its shelf: then owed, if it isn't back).
    mutating func cameBack(_ id: CGWindowID) { hidden[id] = nil }

    // MARK: Owed

    /// A window out of sight must come back; never behind a tab again. `ref`: its element, when
    /// known (a rebuilt element is looked up again by window number).
    mutating func owe(_ record: ShelfRecord, ref: WindowRef?) {
        var record = record
        record.bringBackOnly = true
        owed.add(record)
        refs[CGWindowID(record.window)] = ref
    }

    /// A record from the last run (it may rejoin its shelf).
    mutating func load(_ record: ShelfRecord) {
        guard !owed.contains(window: record.window) else { return }
        owed.add(record)
    }

    /// Parked again: the shelf holds it now, no return may move it.
    mutating func settle(_ id: CGWindowID) {
        owed.remove(window: id)
        refs[id] = nil
    }

    func ref(of id: CGWindowID) -> WindowRef? { refs[id] }

    mutating func returnFailed(serial: Int, now: Double) { owed.returnFailed(serial: serial, now: now) }

    /// A pass is done: the entries it resolved go (`PendingRecords.finish`), and their elements.
    mutating func finish(resolved serials: Set<Int>) {
        owed.finish(resolved: serials)
        refs = refs.filter { owed.contains(window: $0.key) }
    }

    /// Back on screen in the last pass while quitting.
    mutating func cameBackOnQuit(_ id: CGWindowID) {
        hidden[id] = nil
        owed.remove(window: id)
    }

    /// "Bring All Windows Back": every owed window only comes back on screen from now on.
    mutating func makeBringBackOnly() { owed.makeBringBackOnly() }

    /// A new boot: the record is dropped, nothing is owed.
    mutating func forgetOwed() {
        owed = PendingRecords()
        refs = [:]
    }
}
