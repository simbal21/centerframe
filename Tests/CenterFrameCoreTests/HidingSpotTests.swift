import Testing
@testable import CenterFrameCore

@Suite("Hiding spot")
struct HidingSpotTests {
    // A big monitor (top-left coordinates) and the built-in display below it.
    private let bigDisplay = ScreenRect(x: -633, y: -1692, width: 3008, height: 1692)
    private let builtIn = ScreenRect(x: 0, y: 0, width: 1728, height: 1117)
    private let leftStrip = ScreenRect(x: -617, y: -1646, width: 604, height: 1630)

    @Test func cornerHidingLeavesNothingOnScreen() {
        let size = ScreenSize(width: 691, height: 518)
        let corner = HidingSpot.cornerFrame(display: bigDisplay, size: size)
        #expect(corner == ScreenRect(x: bigDisplay.maxX - 1, y: bigDisplay.maxY - 1, width: 691, height: 518))
        #expect(ScreenGuard.isOutOfSight(corner, displays: [bigDisplay]))
        #expect(HidingSpot.isInCorner(corner, display: bigDisplay))
    }

    // Parked at its real size (2026-11-06): even a large window, lifted by macOS, leaves only the
    // 1 pt column on its display and touches no other display (the maintainer's MacBook below the big display).
    @Test func aLargeParkedWindowStaysOutOfSight() {
        let size = HidingSpot.parkingSize(ScreenSize(width: 1700, height: 1100), display: builtIn)
        #expect(size == ScreenSize(width: 1700, height: 1100))
        let lifted = ScreenRect(x: builtIn.maxX - 1, y: builtIn.maxY - 127, width: size.width, height: size.height)
        #expect(ScreenGuard.isOutOfSight(lifted, displays: [builtIn, bigDisplay]))
        #expect(!lifted.overlaps(bigDisplay))
        #expect(HidingSpot.isInCorner(lifted, display: builtIn))
        // On the big display too: nothing of it on the MacBook below.
        let big = HidingSpot.parkingSize(ScreenSize(width: 2900, height: 1600), display: bigDisplay)
        let onBigDisplay = ScreenRect(x: bigDisplay.maxX - 1, y: bigDisplay.maxY - 127, width: big.width, height: big.height)
        #expect(ScreenGuard.isOutOfSight(onBigDisplay, displays: [builtIn, bigDisplay]))
        #expect(!onBigDisplay.overlaps(builtIn))
    }

    @Test func noWindowWaitsLargerThanItsDisplay() {
        #expect(HidingSpot.parkingSize(ScreenSize(width: 4000, height: 3000), display: builtIn) == builtIn.size)
        #expect(HidingSpot.parkingSize(ScreenSize(width: 0, height: 0), display: builtIn) == ScreenSize(width: 1, height: 1))
    }

    @Test func aWindowAtItsSizeInTheCornerIsParked() {
        let asked = HidingSpot.cornerFrame(display: builtIn, size: ScreenSize(width: 691, height: 518))
        // Lifted by macOS, at the asked size or larger (its app's minimum): parked, not asked again.
        #expect(HidingSpot.isParked(ScreenRect(x: 1727, y: 1010, width: 691, height: 518), asked: asked, display: builtIn))
        #expect(HidingSpot.isParked(ScreenRect(x: 1727, y: 990, width: 900, height: 518), asked: asked, display: builtIn))
        // Shrunk by an older build (Ghostty at 105 × 33): it takes its size once.
        #expect(!HidingSpot.isParked(ScreenRect(x: 1727, y: 1010, width: 105, height: 33), asked: asked, display: builtIn))
        // Not in the corner.
        #expect(!HidingSpot.isParked(ScreenRect(x: 900, y: 400, width: 691, height: 518), asked: asked, display: builtIn))
        // Larger than its display: never left like that (the corner is kept free only that far).
        #expect(!HidingSpot.isParked(ScreenRect(x: 1727, y: 1010, width: 1800, height: 518), asked: asked, display: builtIn))
    }

    @Test func onlyTheExactSpotIsAParkingTarget() {
        let spot = HidingSpot.cornerFrame(display: builtIn, size: ScreenSize(width: 691, height: 518))
        #expect(HidingSpot.isCornerSpot(spot, display: builtIn))
        // A visible window on a monitor right of the MacBook, its left edge at the MacBook's edge.
        #expect(!HidingSpot.isCornerSpot(ScreenRect(x: builtIn.maxX, y: 800, width: 691, height: 518), display: builtIn))
        #expect(!HidingSpot.isCornerSpot(ScreenRect(x: builtIn.maxX - 1, y: 800, width: 691, height: 518), display: builtIn))
    }

    // Measured 2026-10-28: macOS lifts a corner-parked window by 107 pt (Finder 127 pt); windows an
    // older build shrank to their app's minimum (87 x 33) are still recognised.
    @Test func liftedAndShrunkCornerWindowsAreRecognised() {
        for lifted in [ScreenRect(x: bigDisplay.maxX - 1, y: bigDisplay.maxY - 127, width: 400, height: 332),
                       ScreenRect(x: bigDisplay.maxX - 1, y: bigDisplay.maxY - 107, width: 87, height: 33)] {
            #expect(HidingSpot.isInCorner(lifted, display: bigDisplay))
        }
        #expect(!HidingSpot.isInCorner(ScreenRect(x: 300, y: bigDisplay.maxY - 127, width: 400, height: 332), display: bigDisplay))
        #expect(!HidingSpot.isInCorner(ScreenRect(x: bigDisplay.maxX - 1, y: bigDisplay.maxY - 401, width: 400, height: 332), display: bigDisplay))
    }

    @Test func noCornerHidingWhenAnotherDisplayIsThere() {
        let right = ScreenRect(x: bigDisplay.maxX, y: bigDisplay.minY, width: 1920, height: bigDisplay.height + 300)
        let above = ScreenRect(x: bigDisplay.minX, y: bigDisplay.minY - 1080, width: 1920, height: 1080)
        #expect(!HidingSpot.cornerIsFree(display: bigDisplay, otherDisplays: [right]))
        #expect(HidingSpot.cornerIsFree(display: bigDisplay, otherDisplays: [above]))
        #expect(HidingSpot.cornerIsFree(display: bigDisplay, otherDisplays: []))
        // A window as large as its display, far below-right: a display there would show it.
        let farBelowRight = ScreenRect(x: bigDisplay.maxX + 2800, y: bigDisplay.maxY + 200, width: 1920, height: 1080)
        #expect(!HidingSpot.cornerIsFree(display: bigDisplay, otherDisplays: [farBelowRight]))
        #expect(HidingSpot.cornerIsFree(display: builtIn, otherDisplays: [ScreenRect(x: builtIn.maxX + 3100, y: 0, width: 1920, height: 1080)]))
        #expect(!HidingSpot.cornerIsFree(display: builtIn, otherDisplays: [ScreenRect(x: builtIn.maxX + 3100, y: 0, width: 1920, height: 1080)],
                                         size: ScreenSize(width: 3200, height: 900)))
    }

    @Test func noTabsWhereAnotherDisplayBordersTheOuterEdge() {
        // The MacBook is below, not beside.
        #expect(HidingSpot.canHide(strip: leftStrip, side: .left, display: bigDisplay, otherDisplays: [builtIn]))
        let besideLeft = ScreenRect(x: -2553, y: -1692, width: 1920, height: 1080)
        #expect(!HidingSpot.canHide(strip: leftStrip, side: .left, display: bigDisplay, otherDisplays: [builtIn, besideLeft]))
        // A display that only touches the edge, or lies beyond the strip's height, does not count.
        let touching = ScreenRect(x: -2553, y: -2772, width: 1920, height: 1080)
        #expect(HidingSpot.canHide(strip: leftStrip, side: .left, display: bigDisplay, otherDisplays: [touching]))
        let aboveLeft = ScreenRect(x: -2000, y: -2772, width: 1920, height: 1200)   // reaches down beside the strip
        #expect(!HidingSpot.canHide(strip: leftStrip, side: .left, display: bigDisplay, otherDisplays: [aboveLeft]))
    }

    @Test func theMacBookWithAMonitorBesideItCannotHide() {
        // Monitor right of the MacBook: its corner is not free, so no tabs on the MacBook.
        let monitor = ScreenRect(x: 1728, y: -200, width: 2560, height: 1440)
        let strip = ScreenRect(x: 0, y: 33, width: TabsOnly.stripWidth, height: 1084)
        #expect(!HidingSpot.canHide(strip: strip, side: .left, display: builtIn, otherDisplays: [monitor]))
        // Monitor left of it: the outer (left) edge is not free.
        let leftMonitor = ScreenRect(x: -2560, y: -200, width: 2560, height: 1440)
        #expect(!HidingSpot.canHide(strip: strip, side: .left, display: builtIn, otherDisplays: [leftMonitor]))
        // Monitor above it (the maintainer's setup): fine.
        #expect(HidingSpot.canHide(strip: strip, side: .left, display: builtIn, otherDisplays: [bigDisplay]))
    }
}
