import Testing
@testable import CenterFrameCore

@Suite("Lost windows after a restart")
struct StrayWindowsTests {
    // The maintainer's setup: the MacBook at the origin, the monitor above it (top-left coordinates).
    let macBook = ScreenRect(x: 0, y: 0, width: 1728, height: 1117)
    let monitor = ScreenRect(x: -633, y: -1692, width: 3008, height: 1692)
    var displays: [ScreenRect] { [macBook, monitor] }

    @Test func mailInTheMacBooksCornerIsFound() {
        // Mail reopened at 1727,987 (the corner, lifted by macOS).
        #expect(StrayWindows.isLeftInHiding(ScreenRect(x: 1727, y: 987, width: 942, height: 518), displays: displays))
        #expect(StrayWindows.isLeftInHiding(HidingSpot.cornerFrame(display: macBook, size: ScreenSize(width: 942, height: 518)), displays: displays))
    }

    @Test func onlyTheCornerIsAHidingSpot() {
        // The monitor's corner too.
        #expect(StrayWindows.isLeftInHiding(HidingSpot.cornerFrame(display: monitor, size: ScreenSize(width: 942, height: 518)), displays: displays))
        // Just past an edge (where no current version parks windows) is an app's own business.
        let pastLeft = ScreenRect(x: -633 - 556, y: -1646, width: 556, height: 417)
        #expect(!StrayWindows.isLeftInHiding(pastLeft, displays: [monitor]))
    }

    @Test func visibleAndForeignOffscreenWindowsAreLeftAlone() {
        // On screen, even partly.
        #expect(!StrayWindows.isLeftInHiding(ScreenRect(x: 393, y: 250, width: 942, height: 518), displays: displays))
        #expect(!StrayWindows.isLeftInHiding(ScreenRect(x: 1600, y: 900, width: 942, height: 518), displays: displays))
        // Apps' own parking spots far away are not CenterFrame's.
        #expect(!StrayWindows.isLeftInHiding(ScreenRect(x: -32000, y: -32000, width: 400, height: 300), displays: displays))
        #expect(!StrayWindows.isLeftInHiding(ScreenRect(x: 5000, y: 200, width: 400, height: 300), displays: displays))
        #expect(!StrayWindows.isLeftInHiding(ScreenRect(x: 1727, y: 987, width: 942, height: 518), displays: []))
    }

    @Test func comesBackCentredAndInside() {
        let visible = ScreenRect(x: 0, y: 33, width: 1728, height: 1009)
        let back = StrayWindows.rescueFrame(size: ScreenSize(width: 942, height: 518), visible: visible)
        #expect(back.width == 942 && back.height == 518)
        #expect(abs(back.midX - visible.midX) <= 1 && abs(back.midY - visible.midY) <= 1)
        let huge = StrayWindows.rescueFrame(size: ScreenSize(width: 4000, height: 3000), visible: visible)
        #expect(huge.width == visible.width && huge.height == visible.height && huge.minX == visible.minX)
    }

    // Measured on this Mac (2026-10-28): macOS keeps a 1 pt column of a corner-parked window on
    // screen, lifted by 107 pt (a plain titled window) to 127 pt (Finder). Builds before
    // 2026-11-06 shrank parked windows to their app's minimum (87 x 33, a bare title bar).
    @Test func aShrunkCornerWindowIsStillFound() {
        let parked = HidingSpot.cornerFrame(display: macBook, size: ScreenSize(width: 1700, height: 1100))
        #expect(StrayWindows.isLeftInHiding(parked, displays: displays))
        // As macOS leaves them: lifted, at the app's minimum or at the old full size.
        for lifted in [ScreenRect(x: 1727, y: 1010, width: 87, height: 33), ScreenRect(x: 1727, y: 1010, width: 400, height: 332),
                       ScreenRect(x: 1727, y: 990, width: 691, height: 518)] {
            #expect(HidingSpot.isInCorner(lifted, display: macBook))
            #expect(ScreenGuard.isOutOfSight(lifted, displays: displays))
            #expect(StrayWindows.isLeftInHiding(lifted, displays: displays))
        }
    }

    @Test func aWindowOnScreenIsNotInTheCorner() {
        #expect(!HidingSpot.isInCorner(ScreenRect(x: 1000, y: 990, width: 691, height: 518), display: macBook))
        #expect(!HidingSpot.isInCorner(ScreenRect(x: 1727, y: 300, width: 691, height: 518), display: macBook))
    }

    @Test func aShrunkWindowComesBackWithAComfortableSize() {
        let visible = ScreenRect(x: 0, y: 33, width: 1728, height: 1050)
        // Its card size was not recorded: not 87 x 33.
        let small = StrayWindows.rescueFrame(size: ScreenSize(width: 87, height: 33), visible: visible)
        #expect(small.width == 720 && small.height == 520)
        #expect(small.midX == visible.midX && abs(small.midY - visible.midY) <= 1)
        // An app minimum above the comfortable size is kept.
        let wide = StrayWindows.rescueFrame(size: ScreenSize(width: 900, height: 200), visible: visible)
        #expect(wide.width == 900 && wide.height == 520)
        // A normal size is kept as it was.
        #expect(StrayWindows.rescueFrame(size: ScreenSize(width: 942, height: 518), visible: visible).size == ScreenSize(width: 942, height: 518))
        // Never larger than the usable area.
        #expect(StrayWindows.rescueFrame(size: ScreenSize(width: 87, height: 33), visible: ScreenRect(x: 0, y: 0, width: 500, height: 400)).size == ScreenSize(width: 500, height: 400))
    }

    // The window list used to drop every window of 50 pt or less either
    // way, so a parked window at its app's minimum (87 x 33) never reached the rescue.
    @Test func theRescueListsAParkedWindowAtItsAppsMinimum() {
        let parked = ScreenRect(x: 1727, y: 1084, width: 87, height: 33)
        #expect(WindowListing.includes(parked, for: .strayRescue))
        #expect(!WindowListing.includes(parked, for: .work))
        #expect(StrayWindows.isLeftInHiding(parked, displays: displays))
        let back = StrayWindows.rescueFrame(size: parked.size, visible: ScreenRect(x: 0, y: 33, width: 1728, height: 1050))
        #expect(back.size == ScreenSize(width: 720, height: 520))
        // Nothing of no size at all.
        #expect(!WindowListing.includes(ScreenRect(x: 1727, y: 1084, width: 0, height: 33), for: .strayRescue))
        // Ordinary windows count for both.
        #expect(WindowListing.includes(ScreenRect(x: 0, y: 0, width: 51, height: 51), for: .work))
    }
}
