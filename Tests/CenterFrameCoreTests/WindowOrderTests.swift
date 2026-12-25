import Testing
@testable import CenterFrameCore

@Suite("Window order")
struct WindowOrderTests {
    private let own: Int32 = 10
    private func check(_ list: [(id: Int, pid: Int32)]) -> Bool {
        WindowOrder.isJustAbove(1, 2, in: list, ownPID: own)
    }

    @Test func directlyAbove() {
        #expect(check([(5, 99), (1, own), (2, 50)]))
    }

    @Test func ownWindowsBetween() {
        #expect(check([(1, own), (7, own), (8, own), (2, 50)]))
    }

    @Test func foreignWindowBetween() {
        #expect(!check([(1, own), (7, 60), (2, 50)]))
    }

    @Test func upperBehindLower() {
        #expect(!check([(2, 50), (1, own)]))
    }

    @Test func missing() {
        #expect(!check([(1, own)]))
        #expect(!check([(2, 50)]))
        #expect(!check([]))
    }
}
