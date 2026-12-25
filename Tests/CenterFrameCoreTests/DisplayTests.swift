import Testing
@testable import CenterFrameCore

@Suite("Display identity and built-in reference")
struct DisplayTests {
    @Test func keyUsesSerialWhenPresent() {
        let id = DisplayIdentity(vendor: 1, model: 2, serial: 3, uuid: "U", pixelSize: ScreenSize(width: 10, height: 20))
        #expect(id.key == "1-2-3")
    }

    @Test func keyFallsBackToUUIDAndResolution() {
        let id = DisplayIdentity(vendor: 1, model: 2, serial: 0, uuid: "U", pixelSize: ScreenSize(width: 2560, height: 1440))
        #expect(id.key == "1-2-U-2560x1440")
    }

    @Test func keyWithoutSerialOrUUID() {
        let id = DisplayIdentity(vendor: 1, model: 2, serial: 0, uuid: nil, pixelSize: ScreenSize(width: 1920, height: 1080))
        #expect(id.key == "1-2-nouuid-1920x1080")
    }

    @Test func builtInReferenceIsTheScreenMinusTheMenuBar() {
        #expect(Fixtures.reference14.visibleSize == ScreenSize(width: 1512, height: 944))
    }

    @Test func builtInReferenceIgnoresDock() {
        var withDock = Fixtures.builtIn14
        withDock.visibleFrame = ScreenRect(x: 0, y: 38, width: 1512, height: 944 - 70)
        #expect(BuiltInReference(builtIn: withDock)?.visibleSize == ScreenSize(width: 1512, height: 944))
    }

    @Test func builtInReferenceStaleness() throws {
        let ref = Fixtures.reference14
        #expect(!ref.needsUpdate(from: Fixtures.builtIn14))
        var rescaled = Fixtures.builtIn14
        rescaled.frame = ScreenRect(x: 0, y: 0, width: 1800, height: 1169)
        #expect(ref.needsUpdate(from: rescaled))
        // Only the built-in display can make the reference stale.
        #expect(!ref.needsUpdate(from: Fixtures.monitor27()))
    }

    @Test func presetsMatchLiveMeasurementRoughly() {
        let preset = BuiltInPreset.macBookPro14.reference
        #expect(preset.displaySize == ScreenSize(width: 1512, height: 982))
        #expect(abs(preset.visibleSize.height - Fixtures.reference14.visibleSize.height) <= 2)
        #expect(BuiltInPreset.macBookPro16.reference.visibleSize.width == 1728)
    }

    @Test func displayAtPoint() {
        let displays = [Fixtures.builtIn14, Fixtures.monitor27()]
        #expect(Displays.display(at: ScreenPoint(x: 100, y: 100), in: displays)?.isBuiltIn == true)
        #expect(Displays.display(at: ScreenPoint(x: 1512, y: 100), in: displays)?.isBuiltIn == false)
        #expect(Displays.display(at: ScreenPoint(x: 100, y: 1200), in: displays) == nil)
    }

    @Test func displayForWindowUsesLargestOverlap() {
        let left = Fixtures.monitor27(x: -2560, y: 0)
        let displays = [Fixtures.builtIn14, left]
        // Mostly on the left monitor, partly on the MacBook.
        let window = ScreenRect(x: -700, y: 100, width: 1000, height: 500)
        #expect(Displays.display(for: window, in: displays)?.isBuiltIn == false)
        // Entirely off-screen above the MacBook: nearest display (450 pt away vs ~515 pt).
        let lost = ScreenRect(x: 200, y: -500, width: 100, height: 100)
        #expect(Displays.display(for: lost, in: displays)?.isBuiltIn == true)
        #expect(Displays.display(for: window, in: []) == nil)
    }

    @Test func builtInReferenceOnlyFromBuiltIn() {
        #expect(BuiltInReference(builtIn: Fixtures.monitor27()) == nil)
    }

    @Test func identicalMonitorsGetKeysOfTheirOwn() {
        // Same vendor, model and (bogus) serial: one key for both.
        let id = DisplayIdentity(vendor: 7, model: 8, serial: 16_843_009, uuid: "U-RIGHT", pixelSize: ScreenSize(width: 2560, height: 1440))
        var left = Fixtures.monitor27(x: 0); left.identity = id; left.identity.uuid = "U-LEFT"
        var right = Fixtures.monitor27(x: 2560); right.identity = id
        #expect(left.identity.key == right.identity.key)
        let distinct = DisplayKeys.disambiguate([right, left])
        #expect(distinct[0].identity.key != distinct[1].identity.key)
        #expect(distinct[1].identity.key.contains("U-LEFT") && distinct[0].identity.key.contains("U-RIGHT"))
        // Without UUIDs the position decides, left to right.
        var l2 = left; l2.identity.uuid = nil
        var r2 = right; r2.identity.uuid = nil
        let byPosition = DisplayKeys.disambiguate([r2, l2])
        #expect(byPosition[1].identity.key.contains("position0") && byPosition[0].identity.key.contains("position1"))
        // A unique display is left alone.
        #expect(DisplayKeys.disambiguate([Fixtures.monitor27()]) == [Fixtures.monitor27()])
    }
}

@Suite("Display position for the menu headings")
struct DisplayPositionTests {
    private func display(_ x: Double, _ y: Double, _ w: Double, _ h: Double, serial: UInt32, builtIn: Bool = false) -> DisplayInfo {
        DisplayInfo(identity: DisplayIdentity(vendor: 1, model: 2, serial: serial, uuid: "U\(serial)", pixelSize: ScreenSize(width: w * 2, height: h * 2)),
                    isBuiltIn: builtIn, frame: ScreenRect(x: x, y: y, width: w, height: h),
                    visibleFrame: ScreenRect(x: x, y: y, width: w, height: h))
    }

    @Test func referenceSetupBigDisplayAboveTheMacBook() {
        let macBook = display(0, 0, 1728, 1117, serial: 1, builtIn: true)
        let bigDisplay = display(-633, -1692, 3008, 1692, serial: 2)
        let all = [macBook, bigDisplay]
        #expect(Displays.position(of: bigDisplay, among: all) == .above)
        #expect(Displays.position(of: macBook, among: all) == .below)
        #expect(Displays.isMain(macBook))
        #expect(!Displays.isMain(bigDisplay))
    }

    @Test func sideBySide() {
        let macBook = display(0, 0, 1512, 982, serial: 1, builtIn: true)
        let monitor = display(1512, 0, 2560, 1440, serial: 2)
        #expect(Displays.position(of: monitor, among: [macBook, monitor]) == .right)
        #expect(Displays.position(of: macBook, among: [macBook, monitor]) == .left)
    }

    @Test func aloneHasNoPosition() {
        let monitor = display(0, 0, 2560, 1440, serial: 2)
        #expect(Displays.position(of: monitor, among: [monitor]) == nil)
    }

    @Test func threeInARowMiddleIsMiddle() {
        let a = display(-2560, 0, 2560, 1440, serial: 1)
        let b = display(0, 0, 2560, 1440, serial: 2)
        let c = display(2560, 0, 2560, 1440, serial: 3)
        #expect(Displays.position(of: a, among: [a, b, c]) == .left)
        #expect(Displays.position(of: b, among: [a, b, c]) == .middle)
        #expect(Displays.position(of: c, among: [a, b, c]) == .right)
    }

    @Test func identicalMonitorsAreToldApartByPosition() {
        let left = display(0, 0, 2560, 1440, serial: 7)
        let right = display(2560, 0, 2560, 1440, serial: 8)
        #expect(Displays.position(of: left, among: [left, right]) == .left)
        #expect(Displays.position(of: right, among: [left, right]) == .right)
    }
}

// Every screen-parameter notice makes things "under way" for 3 s; the log says why
// each one came, so the device shows whether the Dock or the menu bar post them in normal use.
@Suite("What a display change changed, for the log")
struct DisplayDiffTests {
    private func display(_ serial: UInt32, frame: ScreenRect, visible: ScreenRect? = nil) -> DisplayInfo {
        DisplayInfo(identity: DisplayIdentity(vendor: 1, model: 2, serial: serial, uuid: nil, pixelSize: ScreenSize(width: 100, height: 100)),
                    isBuiltIn: serial == 1, frame: frame, visibleFrame: visible ?? frame)
    }

    @Test func namesEachKindOfChange() {
        let mac = display(1, frame: ScreenRect(x: 0, y: 0, width: 1512, height: 982))
        let monitor = display(2, frame: ScreenRect(x: 1512, y: 0, width: 2560, height: 1440))
        #expect(DisplayDiff.describe(before: [mac], after: [mac]) == "nothing CenterFrame reads changed")
        #expect(DisplayDiff.describe(before: [mac], after: [mac, monitor]) == "added 1-2-2")
        #expect(DisplayDiff.describe(before: [mac, monitor], after: [mac]) == "removed 1-2-2")
        let docked = display(1, frame: mac.frame, visible: ScreenRect(x: 0, y: 33, width: 1512, height: 880))
        #expect(DisplayDiff.describe(before: [mac], after: [docked]) == "usable area (Dock / menu bar) of 1-2-1")
        let scaled = display(1, frame: ScreenRect(x: 0, y: 0, width: 1728, height: 1117))
        #expect(DisplayDiff.describe(before: [mac, monitor], after: [scaled]) == "removed 1-2-2; frame of 1-2-1")
    }
}
