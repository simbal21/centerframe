import Foundation
import Testing
@testable import CenterFrameCore

@Suite("Shelf record for a relaunch")
struct ShelfRecordTests {
    private let bigDisplay = ScreenRect(x: -633, y: -1692, width: 3008, height: 1692)
    private let builtIn = ScreenRect(x: 0, y: 0, width: 1728, height: 1117)
    private let leftStrip = ScreenRect(x: -617, y: -1646, width: 604, height: 1630)
    private var displays: [ScreenRect] { [bigDisplay, builtIn] }

    private let visible = ShelfRecord(window: 2447, pid: 512, bundleID: "com.apple.Safari",
                                      card: ScreenRect(x: -617, y: -1400, width: 604, height: 453),
                                      sizeBefore: ScreenSize(width: 1200, height: 800),
                                      display: "bigDisplay", side: .left, top: -1400, behindTab: false)
    private let tabbed = ShelfRecord(window: 2517, pid: 600, bundleID: "com.apple.iCal",
                                     card: ScreenRect(x: -569, y: -900, width: 916, height: 600),
                                     display: "bigDisplay", side: .right, top: -820.01, behindTab: true,
                                     tabSize: ScreenSize(width: 916, height: 600))

    @Test func everyShelvedWindowSurvivesARoundTrip() throws {
        let data = try ShelfRecordCodec.encode([visible, tabbed])
        #expect(ShelfRecordCodec.decode(data) == [visible, tabbed])
        let json = String(decoding: data, as: UTF8.self)
        #expect(json.contains("\"version\" : 2") && json.contains("\"windows\""))
    }

    @Test func aRecordWithoutATabSizeReadsAsTheStandardSize() throws {
        // Records of the version before the tab-window size have no `tabSize`.
        var older = tabbed
        older.tabSize = nil
        let data = try ShelfRecordCodec.encode([older])
        #expect(!String(decoding: data, as: UTF8.self).contains("tabSize"))
        #expect(ShelfRecordCodec.decode(data).first?.tabSize == nil)
        #expect(ShelfRecordCodec.decode(try ShelfRecordCodec.encode([tabbed])).first?.tabSize == ScreenSize(width: 916, height: 600))
    }

    @Test func aWindowDroppedInTheTabBandStaysATabThroughARelaunch() throws {
        var banded = tabbed
        banded.asTab = true
        let data = try ShelfRecordCodec.encode([banded])
        #expect(ShelfRecordCodec.decode(data).first?.asTab == true)
        // Older records have none: a missing field means false.
        let plain = try ShelfRecordCodec.encode([tabbed])
        #expect(!String(decoding: plain, as: UTF8.self).contains("asTab"))
        #expect(ShelfRecordCodec.decode(plain).first?.asTab != true)
    }

    @Test func aCarriedTabAndItsTabOrderSurviveARelaunch() throws {
        var carried = tabbed
        carried.display = "mac"
        carried.side = .left
        carried.tabTop = 412.02
        carried.carriedFrom = ShelfRecord.CarriedFrom(display: "bigDisplay", side: .right, columnTop: -820.01, tabTop: -700)
        let back = ShelfRecordCodec.decode(try ShelfRecordCodec.encode([carried]))
        #expect(back == [carried])
        #expect(back.first?.carriedFrom?.key == ShelfKey(display: "bigDisplay", side: .right))
        // Older records have neither.
        let plain = ShelfRecordCodec.decode(try ShelfRecordCodec.encode([tabbed]))
        #expect(plain.first?.tabTop == nil && plain.first?.carriedFrom == nil)
    }

    // A too-wide window (Spotify on a monitor shelf) stood in the column again after
    // a relaunch until its minimum was learned anew. The minimum is kept in the record.
    @Test func theLearnedMinimumSurvivesARelaunch() throws {
        var wide = tabbed
        wide.minimum = ScreenSize(width: 800, height: 600)
        let back = ShelfRecordCodec.decode(try ShelfRecordCodec.encode([wide]))
        #expect(back.first?.minimum == ScreenSize(width: 800, height: 600))
        // Older records have none.
        #expect(ShelfRecordCodec.decode(try ShelfRecordCodec.encode([tabbed])).first?.minimum == nil)
        // Rejoined with it, the layout puts it behind its tab at once.
        let placed = ShelfStrip.place(strip: leftStrip, side: .left, visible: bigDisplay, canHide: true,
                                      slots: [ShelfStrip.Slot(cards: [ShelfStrip.Card(minimum: back.first?.minimum)], top: -900)])
        #expect(placed[0][0].tab != nil)
    }

    // Quitting while the monitor was only briefly missing. Its tabs are carried to
    // the MacBook first and come back on screen there; the record keeps them as carried tabs
    // whose card is where they stand, so the relaunch finds them on the MacBook's left shelf.
    @Test func aTabCarriedOnQuitRejoinsItsHost() {
        let macStrip = ScreenRect(x: 0, y: 33, width: 72, height: 1084)
        var carried = tabbed
        carried.display = "mac"
        carried.side = .left
        carried.card = ScreenRect(x: 100, y: 200, width: 916, height: 600)
        carried.carriedFrom = ShelfRecord.CarriedFrom(display: "bigDisplay", side: .right)
        #expect(ShelfRelaunch.decide(carried, windowFrame: carried.card, appRunning: true, strip: macStrip, displays: displays) == .rejoin)
    }

    @Test func firstVersionFilesStillRead() {
        // Version 1 kept only hidden windows: card, display and zone (any old zone name). Goes
        // with the version 1 reading in `ShelfRecord` after the first install of the rebuild.
        let v1 = #"""
        {"version": 1, "hidden": [
          {"window": 7, "pid": 70, "card": {"origin": {"x": -617, "y": -1618}, "size": {"width": 604, "height": 779}}, "display": "d", "zone": "leftTop"},
          {"window": 8, "pid": 80, "card": {"origin": {"x": 1679, "y": -1646}, "size": {"width": 680, "height": 807}}, "display": "d", "zone": "right"}
        ]}
        """#
        let records = ShelfRecordCodec.decode(Data(v1.utf8))
        #expect(records.map(\.window) == [7, 8])
        #expect(records.map(\.side) == [.left, .right])
        #expect(records.allSatisfy { $0.behindTab })
        #expect(records[0].top == -1618 && records[0].bundleID == nil && records[0].sizeBefore == nil)
    }

    @Test func unreadableRecordsAndFilesGiveNothingButKeepTheRest() throws {
        #expect(ShelfRecordCodec.decode(Data()).isEmpty)
        #expect(ShelfRecordCodec.decode(Data("{".utf8)).isEmpty)
        #expect(ShelfRecordCodec.decode(Data(#"{"version": 2}"#.utf8)).isEmpty)
        #expect(ShelfRecordCodec.decode(try ShelfRecordCodec.encode([])).isEmpty)
        // One broken record (no card, unknown side) does not cost the others; unknown keys are fine.
        var json = try #require(JSONSerialization.jsonObject(with: ShelfRecordCodec.encode([visible])) as? [String: Any])
        var windows = try #require(json["windows"] as? [Any])
        windows.append(["window": 1, "pid": 2])
        windows.append(["window": 3, "pid": 4, "display": "d", "side": "up", "top": 0,
                        "card": ["origin": ["x": 0, "y": 0], "size": ["width": 1, "height": 1]]])
        json["windows"] = windows
        json["future"] = true
        #expect(ShelfRecordCodec.decode(try JSONSerialization.data(withJSONObject: json)) == [visible])
    }

    @Test func aWindowIsListedOnce() throws {
        var twice = tabbed
        twice.top = 0
        #expect(ShelfRecordCodec.decode(try ShelfRecordCodec.encode([tabbed, twice])) == [tabbed])
    }

    // MARK: Relaunch

    @Test func goneWindowsAndAppsAreForgotten() {
        #expect(ShelfRelaunch.decide(tabbed, windowFrame: nil, appRunning: true, strip: leftStrip, displays: displays) == .forget(.gone))
        #expect(ShelfRelaunch.decide(tabbed, windowFrame: HidingSpot.cornerFrame(display: bigDisplay, size: ScreenSize(width: 691, height: 518)), appRunning: false,
                                     strip: leftStrip, displays: displays) == .forget(.gone))
    }

    @Test func hiddenWindowsComeBackToTheirShelfOrOnScreen() {
        let parked = ScreenRect(x: bigDisplay.maxX - 1, y: bigDisplay.maxY - 107, width: 87, height: 33)
        #expect(ShelfRelaunch.decide(tabbed, windowFrame: parked, appRunning: true, strip: leftStrip, displays: displays) == .rejoin)
        // Its display is gone or not managed: back on screen.
        #expect(ShelfRelaunch.decide(tabbed, windowFrame: parked, appRunning: true, strip: nil, displays: displays) == .bringBack)
    }

    @Test func visibleWindowsRejoinOnlyWhileStillOnTheirShelf() {
        #expect(ShelfRelaunch.decide(visible, windowFrame: visible.card, appRunning: true, strip: leftStrip, displays: displays) == .rejoin)
        // Moved by the user while CenterFrame was not running: an ordinary window now.
        let moved = ScreenRect(x: 300, y: -1300, width: 604, height: 453)
        #expect(ShelfRelaunch.decide(visible, windowFrame: moved, appRunning: true, strip: leftStrip, displays: displays) == .forget(.leftShelf))
        // Its shelf is not there: nothing to rejoin, and it is on screen already.
        #expect(ShelfRelaunch.decide(visible, windowFrame: visible.card, appRunning: true, strip: nil, displays: displays) == .forget(.noShelf))
    }

    // MARK: Windows quitting brought back (device log 2026-11-05)

    /// Spotify on the MacBook alone, behind its tab: its card is where it comes out of the tab
    /// (691 × 518); quitting brought it back one title bar lower per lane and its app kept it at
    /// its minimum, 800 × 600.
    private let macBook = ScreenRect(x: 0, y: 0, width: 1728, height: 1117)
    private let macStrip = ScreenRect(x: 0, y: 33, width: 64, height: 1084)
    private var spotify: ShelfRecord {
        ShelfRecord(window: 61, pid: 700, card: ScreenRect(x: 64, y: 418, width: 691, height: 518),
                    display: "1552-12345-1234567890", side: .left, top: 418, behindTab: true,
                    returnedOnQuit: ScreenRect(x: 64, y: 511, width: 800, height: 600))
    }

    @Test func whereQuittingLeftAWindowSurvivesTheFile() throws {
        let back = ShelfRecordCodec.decode(try ShelfRecordCodec.encode([spotify]))
        #expect(back == [spotify])
        #expect(back.first?.returnedOnQuit == ScreenRect(x: 64, y: 511, width: 800, height: 600))
        // Older records have none.
        let older = ShelfRecordCodec.decode(try ShelfRecordCodec.encode([tabbed]))
        #expect(older.first?.returnedOnQuit == nil)
        #expect(!String(decoding: try ShelfRecordCodec.encode([tabbed]), as: UTF8.self).contains("returnedOnQuit"))
    }

    @Test func aWindowQuittingBroughtBackGoesBehindItsTabAgainWhereItLanded() {
        let landed = ScreenRect(x: 64, y: 511, width: 800, height: 600)
        #expect(ShelfRelaunch.decide(spotify, windowFrame: landed, appRunning: true, strip: macStrip,
                                     displays: [macBook]) == .rejoin)
        // A point or two of drift is no move.
        #expect(ShelfRelaunch.decide(spotify, windowFrame: ScreenRect(x: 66, y: 509, width: 802, height: 600),
                                     appRunning: true, strip: macStrip, displays: [macBook]) == .rejoin)
    }

    // Not where its card is (it came back staggered, larger than asked), and still rejoined: the
    // record knows where quitting put it. On a right-hand shelf the old rule (top corner inside
    // the strip) lost a window its app kept wider than its card.
    @Test func quittingsPlaceCountsNotTheCard() {
        var right = spotify
        right.side = .right
        right.card = ScreenRect(x: 1000, y: 418, width: 691, height: 518)
        right.returnedOnQuit = ScreenRect(x: 1000, y: 511, width: 800, height: 600)
        let rightStrip = ScreenRect(x: 1000, y: 33, width: 728, height: 1084)
        let landed = ScreenRect(x: 1000, y: 511, width: 800, height: 600)
        #expect(!ShelfStrip.stillOnShelf(landed, strip: rightStrip, side: .right, lastPlaced: right.card))
        #expect(ShelfRelaunch.decide(right, windowFrame: landed, appRunning: true, strip: rightStrip, displays: [macBook]) == .rejoin)
    }

    // Quitting brought it back, then something parked it again before the relaunch (an app that
    // restores its own frame, a crash mid-quit): out of sight it rejoins behind its tab, never
    // judged by where quitting left it (D7).
    @Test func aWindowQuittingBroughtBackButOutOfSightAgainRejoins() {
        let parked = ScreenRect(x: macBook.maxX - 1, y: macBook.maxY - 107, width: 87, height: 33)
        #expect(ShelfRelaunch.decide(spotify, windowFrame: parked, appRunning: true, strip: macStrip,
                                     displays: [macBook]) == .rejoin)
        #expect(ShelfRelaunch.decide(spotify, windowFrame: parked, appRunning: true, strip: macStrip,
                                     displays: [macBook], onActiveDesktop: false) == .rejoin)
        // Its shelf not there now: it comes back on screen.
        #expect(ShelfRelaunch.decide(spotify, windowFrame: parked, appRunning: true, strip: nil,
                                     displays: [macBook]) == .bringBack)
    }

    @Test func aWindowTheUserMovedOrResizedSinceQuittingIsLeftAlone() {
        let moved = ScreenRect(x: 300, y: 511, width: 800, height: 600)
        let resized = ScreenRect(x: 64, y: 511, width: 1000, height: 700)
        // Still with its top corner in the strip: the old rule would have taken it back.
        let nudged = ScreenRect(x: 64, y: 560, width: 800, height: 600)
        for frame in [moved, resized, nudged] {
            #expect(ShelfRelaunch.decide(spotify, windowFrame: frame, appRunning: true, strip: macStrip,
                                         displays: [macBook]) == .forget(.movedSinceQuit))
        }
    }

    // Device log 2026-11-05: the window server showed three windows still in their hiding spot
    // shrunk and shifted into sight (fact 166), so they looked moved and their tabs were forgotten.
    // A forget from the window server's view alone waits until Accessibility confirms it.
    @Test func aForgetSeenOnlyByTheWindowServerWaitsForConfirmation() {
        let transformed = ScreenRect(x: 1655, y: 853, width: 762, height: 572)
        let seen = ShelfRelaunch.decide(spotify, windowFrame: transformed, appRunning: true, strip: macStrip,
                                        displays: [macBook])
        #expect(seen == .forget(.movedSinceQuit))
        let waits = ShelfRelaunch.unconfirmed(seen)
        #expect(waits == .wait(.unconfirmed))
        #expect(waits.note.hasPrefix("waits: Accessibility does not reach it"))
        // Gone stays gone, and rejoin, bring back and wait are kept.
        #expect(ShelfRelaunch.unconfirmed(.forget(.gone)) == .forget(.gone))
        for kept: ShelfRelaunch.Decision in [.rejoin, .bringBack, .wait(.otherDesktop)] {
            #expect(ShelfRelaunch.unconfirmed(kept) == kept)
        }
    }

    // At launch the user was on another desktop: the window waits (nothing moves it there, and it
    // is never hidden without its tab), and rejoins once the user is on its desktop.
    @Test func aWindowOnAnotherDesktopWaitsUntilItCanBeSeen() {
        let landed = ScreenRect(x: 64, y: 511, width: 800, height: 600)
        let decision = ShelfRelaunch.decide(spotify, windowFrame: landed, appRunning: true, strip: macStrip,
                                            displays: [macBook], onActiveDesktop: false)
        #expect(decision == .wait(.otherDesktop))
        #expect(decision.note.hasPrefix("waits: on another desktop"))
        // Moved meanwhile: forgotten, wherever it is.
        #expect(ShelfRelaunch.decide(spotify, windowFrame: ScreenRect(x: 300, y: 511, width: 800, height: 600),
                                     appRunning: true, strip: macStrip, displays: [macBook],
                                     onActiveDesktop: false) == .forget(.movedSinceQuit))
        // A visible column window on another desktop waits too (an Accessibility move would carry
        // it to this desktop).
        #expect(ShelfRelaunch.decide(visible, windowFrame: visible.card, appRunning: true, strip: leftStrip,
                                     displays: displays, onActiveDesktop: false) == .wait(.otherDesktop))
        // A parked window's "not on screen" proves nothing (fact 131): it rejoins as before.
        let parked = ScreenRect(x: bigDisplay.maxX - 1, y: bigDisplay.maxY - 107, width: 87, height: 33)
        #expect(ShelfRelaunch.decide(tabbed, windowFrame: parked, appRunning: true, strip: leftStrip,
                                     displays: displays, onActiveDesktop: false) == .rejoin)
    }

    // D7: without its shelf (the MacBook can't hide windows now) nothing goes behind a tab; the
    // window is on screen already, so nothing is left to do.
    @Test func withoutItsShelfAWindowQuittingBroughtBackStaysAnOrdinaryWindow() {
        let landed = ScreenRect(x: 64, y: 511, width: 800, height: 600)
        #expect(ShelfRelaunch.decide(spotify, windowFrame: landed, appRunning: true, strip: nil,
                                     displays: [macBook]) == .forget(.noShelf))
        // "Bring All Windows Back" meanwhile: only ever on screen.
        var back = spotify
        back.bringBackOnly = true
        #expect(ShelfRelaunch.decide(back, windowFrame: landed, appRunning: true, strip: macStrip,
                                     displays: [macBook]) == .forget(.onScreenAgain))
    }

    @Test func aRestartIsANewSession() {
        #expect(BootSession.isNew(stored: nil, current: 1_793_180_945))
        #expect(BootSession.isNew(stored: 1_793_105_000, current: 1_793_180_945))
        #expect(!BootSession.isNew(stored: 1_793_180_945, current: 1_793_180_946))
    }
}
