import Testing
@testable import CenterFrameCore

@Suite("Windows still owed a way back")
struct PendingRecordsTests {
    private func record(_ id: UInt32, top: Double = 100, bringBackOnly: Bool = false) -> ShelfRecord {
        ShelfRecord(window: id, pid: 7, bundleID: "a.b", card: ScreenRect(x: 10, y: top, width: 400, height: 300),
                    sizeBefore: ScreenSize(width: 800, height: 600), display: "d", side: .left, top: top,
                    behindTab: true, bringBackOnly: bringBackOnly)
    }

    // A resume pass waits on Accessibility; a window whose return failed meanwhile
    // was appended, and the pass used to overwrite the list with what it had left.
    @Test func aRecordAddedDuringAPassSurvivesIt() {
        var pending = PendingRecords()
        pending.add(record(1))
        pending.add(record(2))
        let taken = pending.entries
        // While the pass waits: window 3 could not be brought back, window 2 went out of sight again.
        pending.add(record(3))
        pending.add(record(2, top: 500))
        // The pass resolved both entries it had taken.
        pending.finish(resolved: Set(taken.map(\.serial)))
        #expect(pending.records.map(\.window).sorted() == [2, 3])
        #expect(pending.records.first { $0.window == 2 }?.top == 500)
    }

    @Test func anEntryTakenOffDuringAPassStaysOff() {
        var pending = PendingRecords()
        pending.add(record(1))
        _ = pending.entries
        // It joined a shelf again meanwhile (⇧F3).
        pending.remove(window: 1)
        // The pass could not resolve it, so it resolves nothing.
        pending.finish(resolved: [])
        #expect(pending.isEmpty)
    }

    @Test func oneEntryPerWindowTheNewestWins() {
        var pending = PendingRecords()
        pending.add(record(1, top: 100))
        pending.add(record(1, top: 200))
        #expect(pending.records == [record(1, top: 200)])
    }

    // A hung app is asked again after 5, 10, 20 s, then every 30 s, not at every check.
    @Test func failedReturnsBackOff() {
        #expect(PendingRecords.retryDelay(afterFailures: 0) == 0)
        #expect((1...6).map(PendingRecords.retryDelay(afterFailures:)) == [5, 10, 20, 30, 30, 30])
        var pending = PendingRecords()
        pending.add(record(1))
        pending.add(record(2))
        let first = pending.entries[0].serial
        pending.returnFailed(serial: first, now: 100)
        #expect(pending.due(now: 104, force: false).map(\.record.window) == [2])
        #expect(pending.due(now: 105, force: false).map(\.record.window) == [1, 2])
        pending.returnFailed(serial: first, now: 105)
        #expect(pending.due(now: 114, force: false).map(\.record.window) == [2])
        // The user asked, or CenterFrame quits: every one, now.
        #expect(pending.due(now: 106, force: true).count == 2)
        // A replaced entry starts over.
        pending.add(record(1))
        #expect(pending.due(now: 106, force: false).count == 2)
    }

    // A window that left its shelf while out of sight is only ever brought back.
    @Test func aBringBackOnlyRecordIsNeverRejoined() {
        let displays = [ScreenRect(x: 0, y: 0, width: 1728, height: 1117)]
        let strip = ScreenRect(x: 0, y: 40, width: 300, height: 1000)
        let corner = ScreenRect(x: 1727, y: 1084, width: 87, height: 33)
        let onScreen = ScreenRect(x: 400, y: 300, width: 400, height: 300)
        #expect(ShelfRelaunch.decide(record(1), windowFrame: corner, appRunning: true, strip: strip, displays: displays) == .rejoin)
        let back = record(1, bringBackOnly: true)
        #expect(ShelfRelaunch.decide(back, windowFrame: corner, appRunning: true, strip: strip, displays: displays) == .bringBack)
        #expect(ShelfRelaunch.decide(back, windowFrame: corner, appRunning: true, strip: nil, displays: displays) == .bringBack)
        #expect(ShelfRelaunch.decide(back, windowFrame: onScreen, appRunning: true, strip: strip, displays: displays) == .forget(.onScreenAgain))
        #expect(ShelfRelaunch.decide(back, windowFrame: corner, appRunning: false, strip: strip, displays: displays) == .forget(.gone))
        var pending = PendingRecords()
        pending.add(record(1))
        pending.makeBringBackOnly()
        #expect(pending.records.allSatisfy { $0.bringBackOnly })
    }

    @Test func theFlagSurvivesTheFile() throws {
        let data = try ShelfRecordCodec.encode([record(1, bringBackOnly: true), record(2)])
        let read = ShelfRecordCodec.decode(data)
        #expect(read.map(\.bringBackOnly) == [true, false])
    }

    // Windows of one lane come back one title bar apart, the cards untouched.
    @Test func returnsAreStaggered() {
        let card = ScreenRect(x: 70, y: 200, width: 600, height: 450)
        let out = HidingSpot.staggered([card, card, card], step: ShelfStrip.stackOffset)
        #expect(out.map(\.minY) == [200, 244, 288])
        #expect(out.allSatisfy { $0.minX == 70 && $0.size == card.size })
        #expect(HidingSpot.staggered([], step: 44).isEmpty)
    }
}
