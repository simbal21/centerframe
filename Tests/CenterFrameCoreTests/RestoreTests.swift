import Testing
@testable import CenterFrameCore

@Suite("Restore on drag-out")
struct RestoreTests {
    private let original = ScreenRect(x: 100, y: 100, width: 800, height: 600)
    private let card = ScreenRect(x: 0, y: 0, width: 600, height: 1000)

    @Test func resizedWindowGetsItsSizeBack() {
        var m = Restore.Memory()
        m.record(1, before: original, after: card)
        #expect(m.take(1, current: card) == original.size)
        #expect(m.take(1, current: card) == nil)   // used up
    }

    @Test func successivePlacementsKeepTheFirstSize() {
        var m = Restore.Memory()
        m.record(1, before: original, after: card)
        let frame = ScreenRect(x: 700, y: 100, width: 1500, height: 900)
        m.record(1, before: card, after: frame)
        #expect(m.take(1, current: frame) == original.size)
    }

    @Test func userChangesInBetweenWin() {
        var m = Restore.Memory()
        m.record(1, before: original, after: card)
        // The user resized the card; nothing to restore.
        #expect(m.take(1, current: ScreenRect(x: 0, y: 0, width: 600, height: 700)) == nil)
        // A move without resize after the user's own change drops the memory.
        m.record(2, before: original, after: card)
        m.record(2, before: ScreenRect(x: 50, y: 50, width: 600, height: 1000), after: ScreenRect(x: 0, y: 0, width: 600, height: 1000))
        #expect(m.entries[2] == nil)
    }

    @Test func backAtTheOriginalSizeRestoresNothing() {
        var m = Restore.Memory()
        m.record(1, before: original, after: card)
        m.record(1, before: card, after: original)   // F3 back
        #expect(m.take(1, current: original) == nil)
    }

    @Test func capacityIsBounded() {
        var m = Restore.Memory()
        for id in 0..<100 { m.record(UInt32(id), before: original, after: card) }
        #expect(m.entries.count == Restore.Memory.capacity)
        #expect(m.entries[0] == nil && m.entries[99] != nil)
    }

    @Test func cursorKeepsItsPlaceAlongTheTitleBar() {
        let r = Restore.dragOutRect(current: card, previous: ScreenSize(width: 1200, height: 800), cursor: ScreenPoint(x: 300, y: 10))
        #expect(r == ScreenRect(x: -300, y: 0, width: 1200, height: 800))
    }
}

@Suite("Size before a chain of placements")
struct RestorePeekTests {
    // F3, then ⇧F3: the shelf must keep the size from before F3, not the frame's.
    @Test func peekKeepsTheChainsFirstSizeWithoutUsingItUp() {
        var memory = Restore.Memory()
        let original = ScreenRect(x: 100, y: 100, width: 800, height: 600)
        let framed = ScreenRect(x: 500, y: 40, width: 1512, height: 944)
        let half = ScreenRect(x: 500, y: 40, width: 752, height: 944)
        memory.record(9, before: original, after: framed)
        memory.record(9, before: framed, after: half)
        #expect(memory.peek(9, current: half) == original.size)
        #expect(memory.peek(9, current: half) == original.size)   // not used up
        // Moved or resized by the user since: nothing.
        #expect(memory.peek(9, current: ScreenRect(x: 520, y: 40, width: 752, height: 944)) == nil)
        #expect(memory.peek(1, current: half) == nil)
        #expect(memory.take(9, current: half) == original.size)
        #expect(memory.peek(9, current: half) == nil)
    }
}
