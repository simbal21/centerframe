import Testing
@testable import CenterFrameCore

@Suite("Automatic groups by app")
struct TabAppGroupsTests {
    private func lane(height: Double) -> ScreenRect { ScreenRect(x: 0, y: 0, width: 48, height: height) }
    private func tall(_ count: Int) -> [Double] { Array(repeating: 600, count: count) }

    @Test func anOverfullLaneGroupsTabsOfOneAppFirst() {
        // Six tabs need 6 × 72 + 5 × 6 = 462 pt; the lane has 300. The three Safari tabs become one group.
        let apps: [String?] = ["Safari", "Safari", "Mail", "Safari", "Notes", "Pages"]
        let a = TabLane.arrange(lane: lane(height: 300), heights: tall(6), tops: [], avoiding: [], apps: apps)
        #expect(a.groups.count == 1 && a.groups[0].app == "Safari" && a.groups[0].members == [0, 1, 3])
        #expect(a.groups[0].source == nil)
        let marks = TabLane.marks(a, ids: [])
        #expect(marks[0]?.id == .app("Safari") && marks[3]?.id == .app("Safari") && marks[2] == nil)
        // Nothing overlaps or leaves the lane.
        let rects = a.rects.enumerated().filter { $0.offset != 1 && $0.offset != 3 }.map(\.element).sorted { $0.minY < $1.minY }
        #expect(zip(rects, rects.dropFirst()).allSatisfy { $0.0.maxY <= $0.1.minY })
        #expect(a.rects.allSatisfy { $0.minY >= -0.5 && $0.maxY <= 300.5 })
    }

    @Test func foreignTabsAreGroupedBeforeOwnOnes() {
        // Three own Safari tabs outnumber the two foreign Mail tabs, but the foreign ones go first.
        let apps: [String?] = ["Safari", "Safari", "Safari", "Mail", "Mail"]
        let first: [Bool] = [false, false, false, true, true]
        let a = TabLane.arrange(lane: lane(height: 330), heights: tall(5), tops: [], avoiding: [], apps: apps, groupFirst: first)
        #expect(a.groups.count == 1 && a.groups[0].app == "Mail" && a.groups[0].members == [3, 4])
    }

    @Test func aTabTakenOutOfAnAppGroupIsNotRegrouped() {
        // Its app is nil (`ownTab`): the other Safari tabs group without it.
        let apps: [String?] = ["Safari", nil, "Safari", "Safari", "Safari", "Safari"]
        let a = TabLane.arrange(lane: lane(height: 300), heights: tall(6), tops: [], avoiding: [], apps: apps)
        #expect(a.groups.first?.app == "Safari" && a.groups.first?.members.contains(1) == false)
        #expect(a.group(of: 1) == nil)
    }

    @Test func withoutAppsTheOldMoreRuleHolds() {
        let blocked = [(-1646.0)...(-1000.0), (-840.0)...(-16.0)]
        let big = ScreenRect(x: 0, y: -1646, width: 48, height: 1630)
        let plain = TabLane.arrange(lane: big, heights: tall(4), tops: [-4, -3, -2, -1], avoiding: blocked)
        let named = TabLane.arrange(lane: big, heights: tall(4), tops: [-4, -3, -2, -1], avoiding: blocked, apps: [nil, nil, nil, nil])
        #expect(plain == named)
        #expect(plain.groups.count == 1 && plain.groups[0].app == nil && plain.groups[0].source == nil)
        // A lane that is not crowded is not touched by app names either.
        let free = TabLane.arrange(lane: big, heights: tall(3), tops: [], avoiding: [])
        let freeNamed = TabLane.arrange(lane: big, heights: tall(3), tops: [], avoiding: [], apps: ["A", "A", "A"])
        #expect(free == freeNamed)
    }

    @Test func mirrorsAreGroupedByAppWhenTheLaneIsCrowded() {
        let f = TabLane.arrangeForeign(lane: lane(height: 300), heights: Array(repeating: 100, count: 6), tops: [], windows: [], nativeTabs: [],
                                       apps: ["Safari", "Safari", "Safari", "Mail", "Notes", "Pages"])
        #expect(f.groups.first?.app == "Safari")
    }
}
