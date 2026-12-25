import Testing
@testable import CenterFrameCore

@Suite("Tabs on a full-screen Space: which display is full screen")
struct TabFullScreenTests {
    private let macBook = ScreenRect(x: 0, y: 0, width: 1512, height: 982)
    private let monitor = ScreenRect(x: 1512, y: -300, width: 2560, height: 1440)

    private func window(_ id: UInt32, _ frame: ScreenRect) -> TabFullScreen.Window {
        TabFullScreen.Window(id: id, frame: frame)
    }

    @Test func aWindowAsLargeAsTheDisplayIsAnExactCandidate() {
        let found = TabFullScreen.candidates(windows: [window(7, monitor)], displays: [macBook, monitor])
        #expect(found[monitor] == TabFullScreen.Candidate(id: 7, exact: true))
        #expect(found[macBook] == nil)
    }

    @Test func belowTheNotchStripCountsButNotExactly() {
        // A notched MacBook: the full-screen window starts below the camera housing.
        let belowNotch = ScreenRect(x: 0, y: 38, width: 1512, height: 944)
        let found = TabFullScreen.candidates(windows: [window(3, belowNotch)], displays: [macBook])
        #expect(found[macBook] == TabFullScreen.Candidate(id: 3, exact: false))
    }

    @Test func ordinaryWindowsAreNoCandidates() {
        let windows = [
            window(1, ScreenRect(x: 0, y: 25, width: 1200, height: 900)),     // not full width
            window(2, ScreenRect(x: 0, y: 80, width: 1512, height: 902)),     // starts too low
            window(4, ScreenRect(x: 0, y: 0, width: 1512, height: 900)),      // stops above the bottom
        ]
        #expect(TabFullScreen.candidates(windows: windows, displays: [macBook]).isEmpty)
    }

    @Test func perDisplayTheFrontMostFillingWindowCounts() {
        let windows = [window(9, ScreenRect(x: 100, y: 100, width: 400, height: 300)), window(5, macBook), window(6, macBook)]
        let found = TabFullScreen.candidates(windows: windows, displays: [macBook, monitor])
        #expect(found[macBook]?.id == 5)
        #expect(found[monitor] == nil)
    }

    @Test func aWindowOutOfItsTabThatFillsADisplayMayBeFullScreen() {
        #expect(TabFullScreen.mayBeFullScreen(monitor, displays: [macBook, monitor])?.exact == true)
        #expect(TabFullScreen.mayBeFullScreen(ScreenRect(x: 1600, y: 0, width: 900, height: 700), displays: [macBook, monitor]) == nil)
    }

    @Test func theAppsAnswerDecides() {
        let exact = TabFullScreen.Candidate(id: 1, exact: true)
        let notch = TabFullScreen.Candidate(id: 2, exact: false)
        // A zoomed or borderless window on a desktop says no: tabs stay usable there.
        #expect(!TabFullScreen.isFullScreen(exact, answer: false))
        #expect(TabFullScreen.isFullScreen(notch, answer: true))
        // No answer: by size alone, only exactly the display's size (fact 26).
        #expect(TabFullScreen.isFullScreen(exact, answer: nil))
        #expect(!TabFullScreen.isFullScreen(notch, answer: nil))
    }
}
