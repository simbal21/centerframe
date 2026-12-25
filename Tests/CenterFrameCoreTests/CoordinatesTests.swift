import Testing
@testable import CenterFrameCore

@Suite("Coordinates")
struct CoordinatesTests {
    let primaryHeight = 982.0

    @Test func primaryDisplayFlipsWithinItself() {
        // A window 100 pt below the top of the primary display.
        let appKit = ScreenRect(x: 10, y: 982 - 100 - 300, width: 400, height: 300)
        let ax = Coordinates.flipped(appKit, primaryHeight: primaryHeight)
        #expect(ax == ScreenRect(x: 10, y: 100, width: 400, height: 300))
    }

    @Test func externalAbovePrimaryGetsNegativeY() {
        // AppKit: external 1440 pt tall sits directly above the 982 pt primary.
        let appKit = ScreenRect(x: 0, y: 982, width: 2560, height: 1440)
        let ax = Coordinates.flipped(appKit, primaryHeight: primaryHeight)
        #expect(ax == ScreenRect(x: 0, y: -1440, width: 2560, height: 1440))
    }

    @Test func externalLeftOfPrimaryKeepsNegativeX() {
        // Bottom-aligned external to the left: bottoms match at AppKit y = 0.
        let appKit = ScreenRect(x: -2560, y: 0, width: 2560, height: 1440)
        let ax = Coordinates.flipped(appKit, primaryHeight: primaryHeight)
        #expect(ax == ScreenRect(x: -2560, y: 982 - 1440, width: 2560, height: 1440))
    }

    @Test func roundTrip() {
        let r = ScreenRect(x: 1600, y: -300.5, width: 777, height: 555)
        let back = Coordinates.flipped(Coordinates.flipped(r, primaryHeight: 1440),
            primaryHeight: 1440
        )
        #expect(back == r)
    }

    @Test func clamshellWithExternalAsPrimary() {
        // Lid closed: the external is the only and primary display, so the flip uses its height.
        let appKit = ScreenRect(x: 0, y: 0, width: 2560, height: 1415)
        let ax = Coordinates.flipped(appKit, primaryHeight: 1440)
        #expect(ax == ScreenRect(x: 0, y: 25, width: 2560, height: 1415))
    }

    @Test func point() {
        let p = Coordinates.flipped(ScreenPoint(x: 5, y: 900), primaryHeight: primaryHeight)
        #expect(p == ScreenPoint(x: 5, y: 82))
    }

    @Test func localToItsDisplay() {
        // The external above the primary; a slice in its bottom-right corner.
        let display = ScreenRect(x: 0, y: -1440, width: 2560, height: 1440)
        let slice = ScreenRect(x: 2559, y: -130, width: 1, height: 120)
        #expect(Coordinates.local(slice, in: display) == ScreenRect(x: 2559, y: 1310, width: 1, height: 120))
    }
}
