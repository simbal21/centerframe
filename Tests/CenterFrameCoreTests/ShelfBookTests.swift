import Testing
@testable import CenterFrameCore

@Suite("Shelf bookkeeping")
struct ShelfBookTests {
    private let left = ShelfKey(display: "d", side: .left)
    private let right = ShelfKey(display: "d", side: .right)
    private func member(_ id: UInt32, pid: Int32 = 1, height: Double = 500) -> ShelfMember {
        ShelfMember(window: id, pid: pid, size: ScreenSize(width: 800, height: height))
    }

    @Test func parksInOrderNewestLast() {
        var book = ShelfBook()
        book.park(member(1), on: left)
        book.park(member(2), on: left)
        book.park(member(3), on: left)
        #expect(book.members(of: left).map(\.window) == [1, 2, 3])
        #expect(book.shelf(of: 2) == left)
    }

    @Test func reparkingMovesToTheEndAndKeepsTheOriginalSize() {
        var book = ShelfBook()
        book.park(member(1, height: 900), on: left)
        book.park(member(2), on: left)
        let leftShelf = book.park(member(1, height: 300), on: left)
        #expect(leftShelf == nil)
        #expect(book.members(of: left).map(\.window) == [2, 1])
        #expect(book.members(of: left).last?.size.height == 900)
    }

    @Test func movingBetweenShelvesReportsTheOldOne() {
        var book = ShelfBook()
        book.park(member(1), on: left)
        #expect(book.park(member(1), on: right) == left)
        #expect(book.members(of: left).isEmpty)
        #expect(book.shelves[left] == nil)
        #expect(book.members(of: right).map(\.window) == [1])
    }

    @Test func releaseAndQuit() {
        var book = ShelfBook()
        book.park(member(1, pid: 10), on: left)
        book.park(member(2, pid: 20), on: left)
        book.park(member(3, pid: 10), on: right)
        #expect(book.release(2) == left)
        #expect(book.release(99) == nil)
        #expect(book.release(pid: 10) == [left, right])
        #expect(book.shelves.isEmpty)
    }

    @Test func prune() {
        var book = ShelfBook()
        book.park(member(1), on: left)
        book.park(member(2), on: left)
        #expect(book.prune(left) { $0.window != 1 } == [1])
        #expect(book.members(of: left).map(\.window) == [2])
        #expect(book.prune(left) { _ in false } == [2])
        #expect(book.shelves.isEmpty)
    }

    @Test func allMembersListsEveryShelf() {
        var book = ShelfBook()
        book.park(member(1), on: left)
        book.park(member(2), on: right)
        #expect(Set(book.allMembers.map(\.window)) == [1, 2])
    }

    @Test func aWindowReleasedDuringALayoutIsNoLongerOnThatShelf() {
        // The layout walks a snapshot of the members; before moving each it asks the book.
        var book = ShelfBook()
        book.park(member(1), on: left)
        book.park(member(2), on: left)
        book.park(member(3), on: left)
        let snapshot = book.members(of: left)
        book.release(2)                                   // F3 while the layout runs
        let stillHere = snapshot.filter { book.shelf(of: $0.window) == left }.map(\.window)
        #expect(stillHere == [1, 3])
        // Moved to the other shelf meanwhile: not this shelf's to place either.
        book.park(member(3), on: right)
        #expect(book.shelf(of: 3) == right)
    }

    @Test func backToTheShelfComesBackToItsOwnSideAndIndex() {
        var book = ShelfBook()
        let l = ShelfKey(display: "d", side: .left), r = ShelfKey(display: "d", side: .right)
        book.park(member(1), on: l)
        book.park(member(2), on: l)
        book.park(member(3), on: l)
        book.park(member(9), on: r)
        book.release(2)                                   // F3 took it out of the middle
        #expect(book.lastIndex(of: 2) == 1)
        #expect(book.returnShelf(for: 2, on: "d", available: [.left, .right]) == l)
        book.park(member(2), on: l, at: book.lastIndex(of: 2))
        #expect(book.members(of: l).map(\.window) == [1, 2, 3])
        // An index past the end is clamped.
        book.release(3)
        book.park(member(3), on: l, at: 40)
        #expect(book.members(of: l).map(\.window) == [1, 2, 3])
        #expect(book.lastIndex(of: 77) == nil)
    }

    @Test func aNeverParkedWindowGoesToTheEmptierSide() {
        var book = ShelfBook()
        book.park(member(1), on: ShelfKey(display: "d", side: .left))
        book.park(member(2), on: ShelfKey(display: "d", side: .left))
        book.park(member(3), on: ShelfKey(display: "d", side: .right))
        #expect(book.returnShelf(for: 9, on: "d", available: [.left, .right]) == ShelfKey(display: "d", side: .right))
        // Other displays' shelves don't count.
        #expect(book.returnShelf(for: 9, on: "other", available: [.left, .right]) == ShelfKey(display: "other", side: .left))
    }

    @Test func aTieGoesToTheCloserSide() {
        var book = ShelfBook()
        book.park(member(1), on: ShelfKey(display: "d", side: .left))
        book.park(member(2), on: ShelfKey(display: "d", side: .right))
        #expect(book.returnShelf(for: 9, on: "d", available: [.left, .right], closerSide: .right) == ShelfKey(display: "d", side: .right))
        #expect(book.returnShelf(for: 9, on: "d", available: [.left, .right], closerSide: .left) == ShelfKey(display: "d", side: .left))
        // The closer side only breaks ties; it never beats a clearly emptier side.
        book.park(member(3), on: ShelfKey(display: "d", side: .right))
        #expect(book.returnShelf(for: 9, on: "d", available: [.left, .right], closerSide: .right) == ShelfKey(display: "d", side: .left))
        #expect(book.returnShelf(for: 9, on: "d", available: [], closerSide: .left) == nil)
    }

    @Test func anUnavailableOwnSideFallsBackToBalancing() {
        var book = ShelfBook()
        book.park(member(1), on: ShelfKey(display: "other", side: .right))
        book.release(1)
        // Remembered shelf is on another display.
        #expect(book.returnShelf(for: 1, on: "d", available: [.left, .right]) == ShelfKey(display: "d", side: .left))
        var b2 = ShelfBook()
        b2.park(member(1), on: ShelfKey(display: "d", side: .left))
        b2.release(1)
        b2.park(member(2), on: ShelfKey(display: "d", side: .right))
        // The left strip is gone (too narrow): the only one left wins.
        #expect(b2.returnShelf(for: 1, on: "d", available: [.right]) == ShelfKey(display: "d", side: .right))
    }

    // MARK: Stacks and shuffle

    private func stack(_ windows: [UInt32], on key: ShelfKey) -> ShelfBook {
        var book = ShelfBook()
        book.park(ShelfMember(window: windows[0], pid: 1, size: ScreenSize(width: 500, height: 500)), on: key)
        for w in windows.dropFirst() { book.stack(ShelfMember(window: w, pid: 1, size: ScreenSize(width: 500, height: 500)), onto: windows[0]) }
        return book
    }

    @Test func backCardComesToTheFrontOfItsStack() {
        let key = ShelfKey(display: "d", side: .left)
        var book = stack([1, 2, 3], on: key)
        #expect(book.slots(of: key).map { $0.map(\.window) } == [[1, 2, 3]])
        #expect(book.bringToFront(1) == key)
        #expect(book.slots(of: key).map { $0.map(\.window) } == [[2, 3, 1]])
        #expect(book.bringToFront(3) == key)
        #expect(book.slots(of: key).map { $0.map(\.window) } == [[2, 1, 3]])
    }

    @Test func frontCardLoneWindowOrUnknownChangesNothing() {
        let key = ShelfKey(display: "d", side: .right)
        var book = stack([1, 2], on: key)
        book.park(ShelfMember(window: 9, pid: 1, size: ScreenSize(width: 300, height: 300)), on: key)
        let before = book
        #expect(book.bringToFront(2) == nil)   // already in front
        #expect(book.bringToFront(9) == nil)   // alone in its slot
        #expect(book.bringToFront(99) == nil)
        #expect(book == before)
    }

    @Test func stacksAreSlotsInColumnOrder() {
        let key = ShelfKey(display: "d", side: .left)
        var book = ShelfBook()
        for w: UInt32 in [1, 2, 3] { book.park(ShelfMember(window: w, pid: 1, size: ScreenSize(width: 400, height: 300)), on: key) }
        book.stack(ShelfMember(window: 4, pid: 1, size: ScreenSize(width: 400, height: 300)), onto: 2)
        #expect(book.slots(of: key).map { $0.map(\.window) } == [[1], [2, 4], [3]])
        // Moving a window from one slot onto another.
        book.stack(ShelfMember(window: 1, pid: 1, size: ScreenSize(width: 400, height: 300)), onto: 3)
        #expect(book.slots(of: key).map { $0.map(\.window) } == [[2, 4], [3, 1]])
        // Parking it again on its own takes it out of the stack.
        book.park(ShelfMember(window: 4, pid: 1, size: ScreenSize(width: 400, height: 300)), on: key)
        #expect(book.slots(of: key).map { $0.map(\.window) } == [[2], [3, 1], [4]])
        #expect(book.stack(ShelfMember(window: 5, pid: 1, size: ScreenSize(width: 1, height: 1)), onto: 99) == nil)
        #expect(book.stack(ShelfMember(window: 3, pid: 1, size: ScreenSize(width: 1, height: 1)), onto: 3) == nil)
    }

    @Test func aStackSurvivesItsFirstCardLeaving() {
        let key = ShelfKey(display: "d", side: .left)
        var book = stack([1, 2, 3], on: key)
        book.release(1)
        #expect(book.slots(of: key).map { $0.map(\.window) } == [[2, 3]])
    }

    // The stack was keyed by card 1; parked again on the same shelf, 1 fell back into [2, 3].
    @Test func aFirstCardParkedAgainIsOnItsOwn() {
        let key = ShelfKey(display: "d", side: .left)
        var book = stack([1, 2, 3], on: key)
        book.release(1)
        book.park(ShelfMember(window: 1, pid: 1, size: ScreenSize(width: 500, height: 500)), on: key)
        #expect(book.slots(of: key).map { $0.map(\.window) } == [[2, 3], [1]])
        // Moving the first card within the strip (parked again while on it) does the same.
        var moved = stack([1, 2, 3], on: key)
        moved.park(ShelfMember(window: 1, pid: 1, size: ScreenSize(width: 500, height: 500)), on: key)
        #expect(moved.slots(of: key).map { $0.map(\.window) } == [[2, 3], [1]])
        #expect(moved.members(of: key).first { $0.window == 2 }?.group == 2)
    }

    @Test func aStackOfOneIsAPlainSlotAgain() {
        let key = ShelfKey(display: "d", side: .left)
        var book = stack([1, 2], on: key)
        book.release(1)
        #expect(book.members(of: key).map(\.group) == [nil])
        var byApp = stack([1, 2, 3], on: key)
        byApp.park(ShelfMember(window: 9, pid: 7, size: ScreenSize(width: 500, height: 500)), on: key)
        byApp.stack(ShelfMember(window: 10, pid: 7, size: ScreenSize(width: 500, height: 500)), onto: 1)
        _ = byApp.release(pid: 1)
        #expect(byApp.slots(of: key).map { $0.map(\.window) } == [[10], [9]])
        var pruned = stack([1, 2, 3], on: key)
        pruned.prune(key) { $0.window != 1 }
        #expect(pruned.slots(of: key).map { $0.map(\.window) } == [[2, 3]])
        #expect(pruned.park(ShelfMember(window: 1, pid: 1, size: ScreenSize(width: 500, height: 500)), on: key) == nil)
        #expect(pruned.slots(of: key).map { $0.map(\.window) } == [[2, 3], [1]])
    }

    @Test func droppingAShelfForgetsItsMembersButNotTheMemory() {
        let key = ShelfKey(display: "d", side: .left)
        var book = stack([1, 2], on: key)
        book.park(ShelfMember(window: 5, pid: 1, size: ScreenSize(width: 500, height: 500)), on: ShelfKey(display: "d", side: .right))
        book.drop(key)
        #expect(book.members(of: key).isEmpty)
        #expect(book.shelf(of: 1) == nil)
        #expect(book.shelf(of: 5) == ShelfKey(display: "d", side: .right))
        #expect(book.returnShelf(for: 1, on: "d", available: [.left, .right]) == key)
    }
}

@Suite("Geometry: union")
struct UnionTests {
    @Test func unionCoversBoth() {
        let a = ScreenRect(x: -617, y: -1646, width: 604, height: 807)
        let sliver = ScreenRect(x: -633, y: -1618, width: 2, height: 779)
        #expect(a.union(sliver) == ScreenRect(x: -633, y: -1646, width: 620, height: 807))
    }
}

@Suite("Shelf bookkeeping: ⇧F3 memory limit")
struct ShelfBookMemoryTests {
    private let left = ShelfKey(display: "d", side: .left)
    private let right = ShelfKey(display: "d", side: .right)
    private func member(_ id: UInt32) -> ShelfMember { ShelfMember(window: id, pid: 1, size: ScreenSize(width: 800, height: 500)) }

    // Past 64 windows the book forgot every window that had left, at once.
    @Test func onlyTheOldestAreForgotten() {
        var book = ShelfBook()
        for id in UInt32(1)...70 {
            book.park(member(id), on: id == 1 ? right : left)
            book.noteTop(Double(id) * 10, of: id)
            book.release(id)
        }
        // The 6 used longest ago are gone, the newest 64 are kept with their side, index and top.
        #expect(book.returnShelf(for: 70, on: "d", available: [.left, .right]) == left)
        #expect(book.lastTop(of: 70) == 700)
        #expect(book.lastTop(of: 7) == 70)
        #expect(book.lastTop(of: 6) == nil)
        #expect(book.lastIndex(of: 6) == nil)
        #expect(book.lastShelf.count == 64)
        // Window 1 was last on the right; it is forgotten, so ⇧F3 picks the emptier side again.
        #expect(book.lastShelf[1] == nil)
    }

    @Test func windowsOnAShelfNowAreNeverForgotten() {
        var book = ShelfBook()
        book.park(member(1), on: right)
        for id in UInt32(2)...80 {
            book.park(member(id), on: left)
            book.release(id)
        }
        #expect(book.lastShelf[1] == right)
        #expect(book.shelf(of: 1) == right)
        #expect(book.lastShelf.count == 64)
    }
}
