import Testing
@testable import CenterFrameCore

struct RevealHoldTests {
    let tab = ScreenRect(x: 0, y: 100, width: 40, height: 34)
    let window = ScreenRect(x: 60, y: 80, width: 400, height: 300)

    private func keep(_ x: Double, _ y: Double, button: Bool = false, same: Bool = false, menu: Bool = false) -> Bool {
        RevealHold.keepRevealed(mouse: ScreenPoint(x: x, y: y), tab: tab, window: window,
                                buttonDown: button, overSameAppWindow: same, menuOpen: menu)
    }

    @Test func insideWindowKeeps() { #expect(keep(200, 200)) }
    @Test func marginKeeps() {
        #expect(keep(460 + 31, 200))
        #expect(keep(200, 380 + 31))
    }
    @Test func beyondMarginReleases() {
        #expect(!keep(460 + 33, 200))
        #expect(!keep(200, 380 + 33))
    }
    @Test func buttonDownAlwaysKeeps() { #expect(keep(2000, 2000, button: true)) }
    @Test func sameAppWindowKeeps() { #expect(keep(2000, 2000, same: true)) }
    @Test func openMenuKeeps() { #expect(keep(2000, 2000, menu: true)) }

    private func holds(layer: Int, frame: ScreenRect, mouse: ScreenPoint = ScreenPoint(x: 500, y: 200)) -> Bool {
        RevealHold.sameAppWindowHolds(layer: layer, frame: frame, revealed: window, mouse: mouse)
    }
    @Test func popoversAndMenusOfTheAppHold() {
        #expect(holds(layer: 101, frame: ScreenRect(x: 480, y: 150, width: 100, height: 100)))
    }
    @Test func aSheetOverlappingTheRevealedWindowHolds() {
        #expect(holds(layer: 0, frame: ScreenRect(x: 300, y: 150, width: 400, height: 100)))
    }
    @Test func anUnrelatedWindowOfTheSameAppDoesNotHold() {
        #expect(!holds(layer: 0, frame: ScreenRect(x: 900, y: 150, width: 300, height: 300), mouse: ScreenPoint(x: 1000, y: 200)))
    }
    @Test func aWindowNotUnderTheMouseDoesNotHold() {
        #expect(!holds(layer: 101, frame: ScreenRect(x: 900, y: 150, width: 100, height: 100)))
    }
}

