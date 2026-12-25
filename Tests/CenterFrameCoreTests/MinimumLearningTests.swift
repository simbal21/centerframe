import Testing
@testable import CenterFrameCore

@Suite("Minimum learning")
struct MinimumLearningTests {
    let target = ScreenSize(width: 300, height: 400)
    func size(_ w: Double, _ h: Double) -> ScreenSize { ScreenSize(width: w, height: h) }

    @Test func aWindowThatFitsTeachesNothing() {
        #expect(MinimumLearning.decide(target: target, first: size(300, 400), second: nil, known: nil) == .keep)
    }

    @Test func aWindowStillShrinkingIsNotAMinimum() {
        // Safari: bigger on the first read, at the target after the re-request.
        #expect(MinimumLearning.decide(target: target, first: size(520, 400), second: size(300, 400), known: nil) == .keep)
        // Still moving between the two reads.
        #expect(MinimumLearning.decide(target: target, first: size(520, 400), second: size(430, 400), known: nil) == .keep)
    }

    @Test func aFirstReadAloneNeverLearns() {
        #expect(MinimumLearning.decide(target: target, first: size(680, 400), second: nil, known: nil) == .keep)
    }

    @Test func twoAgreeingLargeReadsLearn() {
        #expect(MinimumLearning.decide(target: target, first: size(680, 400), second: size(681, 400), known: nil) == .learn(size(681, 0 + 0 == 0 ? 0 : 0)))
    }

    @Test func eachAxisIsDecidedOnItsOwn() {
        #expect(MinimumLearning.decide(target: target, first: size(680, 450), second: size(680, 450), known: nil) == .learn(size(680, 450)))
        #expect(MinimumLearning.decide(target: target, first: size(680, 400), second: size(680, 400), known: nil) == .learn(size(680, 0)))
    }

    @Test func agreeingWithinTwoPointsOnly() {
        #expect(MinimumLearning.decide(target: target, first: size(680, 400), second: size(683, 400), known: nil) == .keep)
        #expect(MinimumLearning.decide(target: target, first: size(680, 400), second: size(682, 400), known: nil) == .learn(size(682, 0)))
    }

    @Test func aSmallerReadForgets() {
        let known = size(680, 0)
        #expect(MinimumLearning.decide(target: target, first: size(300, 400), second: nil, known: known) == .forget)
        #expect(MinimumLearning.decide(target: target, first: size(680, 400), second: size(500, 400), known: known) == .forget)
    }

    // Device 2026-11-04: a window still changing between the two reads after the re-ask was
    // left undecided, sticking out of its strip.
    @Test func aWindowStillChangingButTooLargeIsReadOnceMore() {
        #expect(MinimumLearning.needsAnotherRead(target: target, first: size(520, 400), second: size(700, 400)))
        #expect(MinimumLearning.needsAnotherRead(target: target, first: size(300, 400), second: size(300, 600)))
        // Settled (agreeing), at the target, or no second read: no third.
        #expect(!MinimumLearning.needsAnotherRead(target: target, first: size(700, 400), second: size(701, 400)))
        #expect(!MinimumLearning.needsAnotherRead(target: target, first: size(520, 400), second: size(300, 400)))
        #expect(!MinimumLearning.needsAnotherRead(target: target, first: size(520, 400), second: nil))
        // The last two reads then decide.
        #expect(MinimumLearning.decide(target: target, first: size(700, 400), second: size(700, 400), known: nil) == .learn(size(700, 0)))
    }

    @Test func aKnownMinimumConfirmedChangesNothing() {
        let known = size(680, 0)
        #expect(MinimumLearning.decide(target: target, first: size(680, 400), second: size(680, 400), known: known) == .keep)
    }
}

@Suite("Learned minimums")
struct LearnedMinimumsTests {
    let monitor = ShelfKey(display: "ext", side: .left)
    let macBook = ShelfKey(display: "mac", side: .left)

    @Test func aMinimumBelongsToItsShelf() {
        var book = LearnedMinimums()
        let r11321 = book.apply(.learn(ScreenSize(width: 680, height: 0)), window: 1, on: macBook)
        #expect(r11321)
        #expect(book.size(of: 1, on: macBook) != nil)
        // Leaving a MacBook tab for a monitor shelf (or a stack there): nothing carried along.
        #expect(book.size(of: 1, on: monitor) == nil)
    }

    @Test func forgetAndRepeat() {
        var book = LearnedMinimums()
        let m = ScreenSize(width: 680, height: 0)
        let r39932 = book.apply(.learn(m), window: 1, on: monitor)
        #expect(r39932)
        let r80496 = book.apply(.learn(m), window: 1, on: monitor)
        #expect(!r80496)
        let r13277 = book.apply(.forget, window: 1, on: monitor)
        #expect(r13277)
        #expect(book.size(of: 1, on: monitor) == nil)
        let r75895 = book.apply(.forget, window: 1, on: monitor)
        #expect(!r75895)
        let r4260 = book.apply(.keep, window: 1, on: monitor)
        #expect(!r4260)
    }

    @Test func leavingTheShelfForgets() {
        var book = LearnedMinimums()
        book.apply(.learn(ScreenSize(width: 680, height: 0)), window: 1, on: monitor)
        book.forget(1)
        #expect(book.size(of: 1, on: monitor) == nil)
    }
}
