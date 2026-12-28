import Testing
@testable import CenterFrameCore

/// The frame is as large on the desk as the MacBook's screen, at every scaling (maintainer, 2026-12-28).
@Suite("Physical frame size")
struct PhysicalSizeTests {
    private func macBook(width: Double = 1728, height: Double = 1117) -> DisplayInfo {
        DisplayInfo(identity: DisplayIdentity(vendor: 1, model: 1, serial: 1, uuid: nil, pixelSize: ScreenSize(width: 3456, height: 2234)),
                    isBuiltIn: true, frame: ScreenRect(x: 0, y: 0, width: width, height: height),
                    visibleFrame: ScreenRect(x: 0, y: 33, width: width, height: height - 33), physicalSize: ScreenSize(width: 344.24, height: 222.52))
    }

    private func monitor(_ width: Double, _ height: Double, mm: ScreenSize? = ScreenSize(width: 599.3, height: 340.24),
                         pixels: ScreenSize = ScreenSize(width: 5120, height: 2880)) -> DisplayInfo {
        DisplayInfo(identity: DisplayIdentity(vendor: 2, model: 2, serial: 2, uuid: nil, pixelSize: pixels), isBuiltIn: false,
                    frame: ScreenRect(x: 0, y: 1117, width: width, height: height),
                    visibleFrame: ScreenRect(x: 0, y: 1117, width: width, height: height), physicalSize: mm)
    }

    private func frame(_ display: DisplayInfo, _ mac: DisplayInfo) throws -> ScreenSize {
        try LayoutEngine.layout(profile: MonitorProfile(), display: display, builtIn: BuiltInReference(builtIn: mac)).get().frameSize
    }

    @Test(arguments: [(2048.0, 1152.0), (2560.0, 1440.0), (3008.0, 1692.0), (3840.0, 2160.0)])
    func sameMillimetresAtEveryMonitorScaling(width: Double, height: Double) throws {
        let size = try frame(monitor(width, height), macBook())
        #expect(abs(size.width / (width / 599.3) - 344.24) < 0.5)
    }

    @Test func theMacBooksOwnScalingChangesNothing() throws {
        let normal = try frame(monitor(2560, 1440), macBook()), more = try frame(monitor(2560, 1440), macBook(width: 2056, height: 1329))
        #expect(abs(normal.width - more.width) <= 1)
    }

    @Test func aTurnedMonitorMeasuresTheSame() {
        let turned = monitor(1440, 2560), reported = monitor(1440, 2560, mm: ScreenSize(width: 340.24, height: 599.3))
        #expect(turned.pointsPerMillimetre == monitor(2560, 1440).pointsPerMillimetre)
        #expect(reported.pointsPerMillimetre == turned.pointsPerMillimetre)
    }

    @Test(arguments: [nil, ScreenSize(width: 0, height: 0), ScreenSize(width: 160, height: 90), ScreenSize(width: 599, height: 599),
                      ScreenSize(width: 2560 / 72 * 25.4, height: 1440 / 72 * 25.4)] as [ScreenSize?])
    func anUnbelievableSizeKeepsTheMacBooksPoints(mm: ScreenSize?) throws {
        #expect(try frame(monitor(2560, 1440, mm: mm), macBook()) == ScreenSize(width: 1728, height: 1084))
    }

    @Test func anOlderFileIsMeasuredAgain() throws {
        let old = BuiltInReference(visibleSize: ScreenSize(width: 1728, height: 1084), displaySize: ScreenSize(width: 1728, height: 1117))
        #expect(old.needsUpdate(from: macBook()))
        #expect(!(try #require(BuiltInReference(builtIn: macBook()))).needsUpdate(from: macBook()))
        #expect(old.size(on: monitor(2560, 1440)) == old.visibleSize)
    }
}
