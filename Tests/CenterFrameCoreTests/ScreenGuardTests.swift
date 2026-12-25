import Testing
@testable import CenterFrameCore

@Suite("Screen guard")
struct ScreenGuardTests {
    let macBook = ScreenRect(x: 0, y: 33, width: 1728, height: 1050)

    @Test func aPlaceOnScreenIsKept() {
        let rect = ScreenRect(x: 185, y: 83, width: 656, height: 422)
        #expect(ScreenGuard.visiblePlace(for: rect, screens: [macBook]) == rect)
        // Partly on screen, enough to be seen: kept too.
        let partly = ScreenRect(x: 1600, y: 500, width: 600, height: 400)
        #expect(ScreenGuard.visiblePlace(for: partly, screens: [macBook]) == partly)
    }

    @Test func aPlaceOnAMonitorThatIsGoneComesToTheMacBook() {
        // Today: a shelf card of the unplugged monitor above the MacBook.
        let card = ScreenRect(x: -569, y: -1217, width: 556, height: 417)
        let placed = ScreenGuard.visiblePlace(for: card, screens: [macBook])
        #expect(placed.width == 556 && placed.height == 417)
        #expect(macBook.contains(ScreenPoint(x: placed.midX, y: placed.midY)))
        #expect(placed.minX >= macBook.minX && placed.minY >= macBook.minY)
    }

    @Test func theNearestScreenWins() {
        let right = ScreenRect(x: 1728, y: 0, width: 1920, height: 1080)
        let farRight = ScreenRect(x: 4000, y: 200, width: 400, height: 300)
        let placed = ScreenGuard.visiblePlace(for: farRight, screens: [macBook, right])
        #expect(right.contains(ScreenPoint(x: placed.midX, y: placed.midY)))
        #expect(ScreenGuard.visiblePlace(for: farRight, screens: []) == farRight)
    }

    @Test func outOfSightNeedsFiftyByFiftyNowhere() {
        // A 49 pt sliver on screen is still out of sight (macOS keeps up to ~40 pt of a window pushed sideways).
        let sliver = ScreenRect(x: macBook.maxX - 49, y: 100, width: 600, height: 400)
        #expect(ScreenGuard.isOutOfSight(sliver, displays: [macBook]))
        let seen = ScreenRect(x: macBook.maxX - 50, y: 100, width: 600, height: 400)
        #expect(ScreenGuard.isSeen(seen, screens: [macBook]) && !ScreenGuard.isOutOfSight(seen, displays: [macBook]))
        #expect(ScreenGuard.isOutOfSight(seen, displays: []))
    }
}
