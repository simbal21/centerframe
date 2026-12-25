import Foundation
import Testing
@testable import CenterFrameCore

@Suite("Geometry")
struct GeometryTests {
    @Test func edgesAndCenter() {
        let r = ScreenRect(x: 10, y: 20, width: 100, height: 50)
        #expect(r.minX == 10)
        #expect(r.maxX == 110)
        #expect(r.minY == 20)
        #expect(r.maxY == 70)
        #expect(r.center == ScreenPoint(x: 60, y: 45))
    }

    @Test func negativeSizeIsClampedOnInit() {
        let r = ScreenRect(x: 0, y: 0, width: -5, height: 10)
        #expect(r.width == 0)
        #expect(r.isEmpty)
    }

    @Test func negativeSizeIsClampedOnMutation() {
        var r = ScreenRect(x: 0, y: 0, width: 10, height: 10)
        r.size.width = -5
        r.size = ScreenSize(width: 3, height: -1)
        #expect(r.size == ScreenSize(width: 3, height: 0))
    }

    @Test func negativeSizeIsClampedOnDecode() throws {
        let json = Data(#"{"origin":{"x":1,"y":2},"size":{"width":-4,"height":8}}"#.utf8)
        let r = try JSONDecoder().decode(ScreenRect.self, from: json)
        #expect(r == ScreenRect(x: 1, y: 2, width: 0, height: 8))
    }

    @Test func codableRoundTrip() throws {
        let r = ScreenRect(x: -1512, y: 37.5, width: 1512, height: 945)
        let decoded = try JSONDecoder().decode(ScreenRect.self, from: JSONEncoder().encode(r))
        #expect(decoded == r)
    }

    @Test func containsIsHalfOpen() {
        let left = ScreenRect(x: 0, y: 0, width: 100, height: 100)
        let right = ScreenRect(x: 100, y: 0, width: 100, height: 100)
        let edge = ScreenPoint(x: 100, y: 50)
        #expect(!left.contains(edge))
        #expect(right.contains(edge))
    }

    @Test func inset() {
        let r = ScreenRect(x: 0, y: 0, width: 100, height: 60).insetBy(dx: 10, dy: 5)
        #expect(r == ScreenRect(x: 10, y: 5, width: 80, height: 50))
    }

    @Test func oversizedInsetCollapsesAroundCenter() {
        let r = ScreenRect(x: 0, y: 0, width: 100, height: 60).insetBy(dx: 80, dy: 5)
        #expect(r == ScreenRect(x: 50, y: 5, width: 0, height: 50))
    }

    @Test func nonFiniteSizesBecomeZero() {
        var s = ScreenSize(width: .nan, height: .infinity)
        #expect(s == ScreenSize(width: 0, height: 0))
        s.width = .nan
        #expect(s.width == 0)
    }

    @Test func intersection() {
        let a = ScreenRect(x: 0, y: 0, width: 100, height: 100)
        #expect(a.intersection(ScreenRect(x: 50, y: -10, width: 100, height: 30)) == ScreenRect(x: 50, y: 0, width: 50, height: 20))
        #expect(a.intersection(ScreenRect(x: 100, y: 0, width: 10, height: 10)) == nil)
    }

    @Test func alignedToPoints() {
        let r = ScreenRect(x: -10.5, y: 260.5, width: 100.25, height: 50).alignedToPoints()
        #expect(r == ScreenRect(x: -11, y: 260, width: 100, height: 50))
    }

    @Test func movedInside() {
        let bounds = ScreenRect(x: 0, y: 0, width: 1000, height: 800)
        #expect(ScreenRect(x: -50, y: 790, width: 100, height: 100).movedInside(bounds) == ScreenRect(x: 0, y: 700, width: 100, height: 100))
        // Larger than bounds: aligned to the top-left corner.
        #expect(ScreenRect(x: 500, y: 500, width: 2000, height: 900).movedInside(bounds).origin == ScreenPoint(x: 0, y: 0))
    }
}
