import Testing
@testable import CenterFrameCore

@Suite("Layout")
struct LayoutTests {
    private func layout(_ profile: MonitorProfile = MonitorProfile(), display: DisplayInfo = Fixtures.monitor27(), builtIn: BuiltInReference? = Fixtures.reference14) throws -> LayoutResult {
        try LayoutEngine.layout(profile: profile, display: display, builtIn: builtIn).get()
    }

    @Test func referenceSetupCenterFrame() throws {
        // 27" (2560 x 1415 usable) right of a 14" MacBook (1512 x 944 usable), gap 8.
        let r = try layout()
        let center = try #require(r.zone(.center)).rect
        // Free vertical space 455 pt, half of it is 227.5: the frame lands on whole points (260, not 260.5).
        #expect(center == ScreenRect(x: 2036, y: 260, width: 1512, height: 944))
        #expect(try #require(r.zone(.left)).rect == ScreenRect(x: 1520, y: 33, width: 508, height: 1399))
        #expect(try #require(r.zone(.right)).rect == ScreenRect(x: 3556, y: 33, width: 508, height: 1399))
        #expect(r.zones.map(\.id) == [.center, .left, .right])
    }

    @Test func frameIsHorizontallyCentered() throws {
        let r = try layout()
        let display = Fixtures.monitor27()
        #expect(try #require(r.zone(.center)).rect.midX == display.visibleFrame.midX)
    }

    // Free vertical space: 1399 - 944 = 455 pt, starting at y = 33.
    @Test(arguments: [(0.0, 33.0), (1.0, 488.0), (0.25, 146.0)])
    func verticalPosition(position: Double, expectedY: Double) throws {
        var p = MonitorProfile()
        p.verticalPosition = position
        #expect(try #require(try layout(p).zone(.center)).rect.minY == expectedY)
    }

    @Test func heightOverride() throws {
        var p = MonitorProfile()
        p.heightOverride = 1200
        let center = try #require(try layout(p).zone(.center)).rect
        #expect(center.height == 1200)
        #expect(center.width == 1512)
    }

    @Test func frameIsClampedToSmallMonitor() throws {
        // 16" MacBook usable area on a 1080p-"looks like" monitor: too tall.
        let builtIn16 = BuiltInReference(visibleSize: ScreenSize(width: 1728, height: 1085), displaySize: ScreenSize(width: 1728, height: 1117))
        let small = Fixtures.monitor27(width: 1920, height: 1080)
        let r = try layout(display: small, builtIn: builtIn16)
        #expect(r.frameSize == ScreenSize(width: 1728, height: 1080 - 25 - 16))
        // Side zones would be (1904 - 1728) / 2 - 8 = 80 pt wide: too narrow, left out.
        #expect(r.zones.map(\.id) == [.center])
    }

    @Test func dockOnLeftShrinksLeftZone() throws {
        let withDock = Fixtures.monitor27(visibleInsets: (left: 80, top: 25, right: 0, bottom: 0))
        let r = try layout(display: withDock)
        let left = try #require(r.zone(.left)).rect
        let right = try #require(r.zone(.right)).rect
        #expect(left.minX == 1512 + 80 + 8)
        // Frame stays centered in the usable area, so both side zones shrink equally.
        #expect(left.width == right.width)
        #expect(left.width == 468)
    }

    @Test func noBuiltInReference() {
        let result = LayoutEngine.layout(profile: MonitorProfile(), display: Fixtures.monitor27(), builtIn: nil)
        #expect(result == .failure(.noBuiltInReference))
    }

    @Test func zonesNeverOverlap() throws {
        for position in [0.0, 0.5, 1.0] {
            var p = MonitorProfile()
            p.verticalPosition = position
            let zones = try layout(p).zones
            for (i, a) in zones.enumerated() {
                for b in zones[(i + 1)...] {
                    let overlapX = min(a.rect.maxX, b.rect.maxX) - max(a.rect.minX, b.rect.minX)
                    let overlapY = min(a.rect.maxY, b.rect.maxY) - max(a.rect.minY, b.rect.minY)
                    #expect(overlapX <= 0 || overlapY <= 0, "\(a.id) overlaps \(b.id)")
                }
            }
        }
    }

    @Test func externalAboveMacBook() throws {
        // Same monitor arranged above the MacBook: negative y in top-left space.
        let above = Fixtures.monitor27(x: -524, y: -1440)
        let center = try #require(try layout(display: above).zone(.center)).rect
        #expect(center.minY == -1180) // -1440 + 260.5, rounded down
        #expect(center.midX == above.visibleFrame.midX)
    }

    @Test func allZoneEdgesAreWholePoints() throws {
        var profiles: [MonitorProfile] = []
        for position in [0.0, 0.33, 0.5, 0.77] {
            for height in [nil, 901.5] as [Double?] {
                var p = MonitorProfile()
                p.verticalPosition = position
                p.heightOverride = height
                profiles.append(p)
            }
        }
        // An odd-height monitor left of the primary display (negative x).
        let odd = Fixtures.monitor27(x: -2560, y: -229, width: 2560, height: 1439)
        for p in profiles {
            for z in try layout(p, display: odd).zones {
                for edge in [z.rect.minX, z.rect.minY, z.rect.maxX, z.rect.maxY] {
                    #expect(edge == edge.rounded(), "\(z.id) edge \(edge) with \(p)")
                }
            }
        }
    }

    @Test func monitorLeftOfPrimary() throws {
        let left = Fixtures.monitor27(x: -2560, y: 0)
        let r = try layout(display: left)
        #expect(try #require(r.zone(.left)).rect.minX == -2552)
        #expect(try #require(r.zone(.center)).rect.midX == left.visibleFrame.midX)
    }

    @Test func tallOverrideWithOffsetStaysOnMonitor() throws {
        var p = MonitorProfile()
        p.heightOverride = 3000
        p.verticalPosition = 0.8
        let center = try #require(try layout(p).zone(.center)).rect
        #expect(center.minY == 33)
        #expect(center.maxY == 1432)
    }

    @Test func frameAsLargeAsMonitorOnlyLosesTheGaps() throws {
        // Enabling the layout on a display the same size as the reference only loses the gaps.
        let sameSize = Fixtures.monitor27(width: 1512, height: 982, visibleInsets: (0, 38, 0, 0))
        #expect(try layout(display: sameSize).frameSize == ScreenSize(width: 1512 - 16, height: 982 - 38 - 16))
    }

    @Test func frameIsTheCenterZone() throws {
        let r = try layout()
        #expect(r.frame == r.zone(.center))
        #expect(TabsOnly.layout(display: Fixtures.builtIn14).frame == nil)
    }

    @Test func emptyDisplayIsTooSmall() {
        let tiny = Fixtures.monitor27(width: 10, height: 30)
        let result = LayoutEngine.layout(profile: MonitorProfile(), display: tiny, builtIn: Fixtures.reference14)
        #expect(result == .failure(.displayTooSmall))
    }
}
