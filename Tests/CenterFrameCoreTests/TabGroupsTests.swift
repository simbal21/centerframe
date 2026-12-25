import Foundation
import Testing
@testable import CenterFrameCore

@Suite("Tab groups: membership")
struct TabGroupBookTests {
    private let left = ShelfKey(display: "d", side: .left)
    private let right = ShelfKey(display: "d", side: .right)

    @Test func droppingOnATabMakesAGroupTargetFirst() {
        var book = TabGroupBook()
        let id = book.join(2, onto: 1)
        #expect(id != nil && book.group(of: 1)?.members == [1, 2] && book.ref(of: 2)?.position == 1)
        // Dropping on a member joins that group at its end.
        let joined = book.join(3, onto: 2)
        #expect(joined == id)
        #expect(book.group(of: 1)?.members == [1, 2, 3])
        // A window never joins itself, and joining twice changes nothing.
        let itself = book.join(1, onto: 1)
        #expect(itself == nil)
        let again = book.join(3, onto: 1)
        #expect(again == id && book.group(of: 1)?.members == [1, 2, 3])
    }

    @Test func aWindowIsInOneGroupAtMostAndAGroupOfOneDissolves() {
        var book = TabGroupBook()
        let a = book.join(2, onto: 1)!
        let b = book.join(4, onto: 3)!
        // 2 moves to the other group: the first is left with one member and dissolves.
        let added = book.add(2, toGroup: b)
        #expect(added)
        #expect(book.group(withID: a) == nil && book.group(of: 1) == nil)
        #expect(book.group(withID: b)?.members == [3, 4, 2])
        book.remove(4)
        book.remove(3)
        #expect(book.groups.isEmpty)
    }

    @Test func ungroupGivesBackEveryMember() {
        var book = TabGroupBook()
        let id = book.join(2, onto: 1)!
        book.join(3, onto: 1)
        let members = book.ungroup(id)
        #expect(members == [1, 2, 3])
        let none = book.ungroup(id)
        #expect(book.groups.isEmpty && none.isEmpty)
    }

    @Test func renamingTrimsCutsAndAnEmptyNameGoesBackToTheSuggestion() {
        var book = TabGroupBook()
        let id = book.join(2, onto: 1)!
        book.rename(id, to: "  Music  ")
        #expect(book.group(withID: id)?.customName == "Music")
        book.rename(id, to: String(repeating: "x", count: 100))
        #expect(book.group(withID: id)?.customName?.count == TabGroupBook.maxNameLength)
        book.rename(id, to: "   ")
        #expect(book.group(withID: id)?.customName == nil)
    }

    @Test func aGroupStandsInOneLane() {
        var book = TabGroupBook()
        book.join(2, onto: 1)
        book.join(3, onto: 1)
        // 3 is on another shelf, 2 on none and gone: only 1 is left, so the group goes.
        let shelves: [UInt32: ShelfKey] = [1: left, 3: right]
        book.prune(shelf: { shelves[$0] }, waiting: { _ in false })
        #expect(book.groups.isEmpty)
        var kept = TabGroupBook()
        kept.join(2, onto: 1)
        kept.join(3, onto: 1)
        let together: [UInt32: ShelfKey] = [1: left, 2: left, 3: right]
        kept.prune(shelf: { together[$0] }, waiting: { _ in false })
        #expect(kept.group(of: 1)?.members == [1, 2])
    }

    @Test func aMemberStillWaitingForItsShelfStaysInItsGroup() {
        var book = TabGroupBook()
        book.join(2, onto: 1)
        book.join(3, onto: 1)
        // After a relaunch: 2 waits on another desktop (its record is still owed), 3 is gone.
        let shelves: [UInt32: ShelfKey] = [1: left]
        book.prune(shelf: { shelves[$0] }, waiting: { $0 == 2 })
        #expect(book.group(of: 1)?.members == [1, 2])
        // Nothing on a shelf yet (Accessibility not answering): every waiting member stays.
        var early = TabGroupBook()
        early.join(2, onto: 1)
        early.prune(shelf: { _ in nil }, waiting: { _ in true })
        #expect(early.group(of: 1)?.members == [1, 2])
        // Once nothing waits for them any more, they leave.
        early.prune(shelf: { _ in nil }, waiting: { _ in false })
        #expect(early.groups.isEmpty)
    }

    @Test func aBookFromAFileDropsDuplicatesAndGroupsOfOne() {
        let book = TabGroupBook(groups: [TabGroup(id: 1, members: [1, 2, 1]), TabGroup(id: 2, members: [2, 3]),
                                         TabGroup(id: 3, customName: " ", members: [4, 5])])
        #expect(book.groups.map(\.id) == [1, 3] && book.group(withID: 1)?.members == [1, 2])
        #expect(book.group(withID: 3)?.customName == nil)
    }
}

@Suite("Tab groups: the file")
struct TabGroupFileTests {
    @Test func groupsComeBackInTheSameBootOnly() throws {
        var book = TabGroupBook()
        let id = book.join(2, onto: 1)!
        book.join(3, onto: 1)
        book.rename(id, to: "Work")
        let data = try TabGroupFile.encode(book, bootTime: 1000)
        let same = TabGroupFile.decode(data, bootTime: 1001, exists: { _ in true })
        #expect(same == book)
        // A restart: window numbers start over, nothing comes back.
        #expect(TabGroupFile.decode(data, bootTime: 5000, exists: { _ in true }).groups.isEmpty)
    }

    @Test func unknownWindowsAreDroppedOnLoad() throws {
        var book = TabGroupBook()
        book.join(2, onto: 1)
        book.join(3, onto: 1)
        let data = try TabGroupFile.encode(book, bootTime: 1000)
        #expect(TabGroupFile.decode(data, bootTime: 1000, exists: { $0 != 2 }).group(of: 1)?.members == [1, 3])
        #expect(TabGroupFile.decode(data, bootTime: 1000, exists: { $0 == 1 }).groups.isEmpty)
    }

    @Test func aDamagedOrNewerFileGivesNoGroups() {
        #expect(TabGroupFile.decode(Data("nope".utf8), bootTime: 1, exists: { _ in true }).groups.isEmpty)
        let newer = Data(#"{"version": 9, "bootTime": 1, "groups": [{"id": 1, "members": [1, 2]}]}"#.utf8)
        #expect(TabGroupFile.decode(newer, bootTime: 1, exists: { _ in true }).groups.isEmpty)
    }
}

@Suite("Tab groups: the fan")
struct TabGroupFanTests {
    private let group = ScreenRect(x: 6, y: 800, width: 48, height: 100)

    @Test func membersSlideOutUpwardInMemberOrder() {
        let fan = TabGroupFan.layout(group: group, heights: [100, 80], area: 0...1000)
        #expect(fan.upward)
        #expect(fan.rects[1].maxY == group.minY - TabGroupFan.gap)
        #expect(fan.rects[0].maxY == fan.rects[1].minY - TabGroupFan.gap)
        #expect(fan.rects.map(\.height) == [100, 80] && fan.rects.allSatisfy { $0.minX == group.minX && $0.width == group.width })
    }

    @Test func downwardWhenThereIsNoRoomAbove() {
        let high = ScreenRect(x: 6, y: 50, width: 48, height: 100)
        let fan = TabGroupFan.layout(group: high, heights: [100, 100], area: 0...1000)
        #expect(!fan.upward)
        #expect(fan.rects[0].minY == high.maxY + TabGroupFan.gap && fan.rects[1].minY == fan.rects[0].maxY + TabGroupFan.gap)
    }

    @Test func aFanThatFitsNowhereShrinksOnTheRoomierSideAndStaysInside() {
        let middle = ScreenRect(x: 6, y: 300, width: 48, height: 100)
        let fan = TabGroupFan.layout(group: middle, heights: Array(repeating: 140, count: 4), area: 0...600)
        #expect(fan.upward)
        #expect(fan.rects.allSatisfy { $0.height >= TabGroupFan.minMember - 1 && $0.height < 140 })
        #expect(fan.rects.allSatisfy { $0.minY >= 0 && $0.maxY <= middle.minY })
    }

    @Test func theFanStaysOpenWhileTheMouseIsOnItOrTheGroupTab() {
        let fan = TabGroupFan.layout(group: group, heights: [100, 100], area: 0...1000)
        #expect(TabGroupFan.staysOpen(mouse: ScreenPoint(x: 30, y: 850), group: group, fan: fan.rects))
        #expect(TabGroupFan.staysOpen(mouse: ScreenPoint(x: 30, y: fan.rects[0].minY + 5), group: group, fan: fan.rects))
        // Within the margin still; well away it closes.
        #expect(TabGroupFan.staysOpen(mouse: ScreenPoint(x: group.maxX + 6, y: 850), group: group, fan: fan.rects))
        #expect(!TabGroupFan.staysOpen(mouse: ScreenPoint(x: 400, y: 850), group: group, fan: fan.rects))
    }

    @Test func theMemberNearestTheGroupTabStartsFirst() {
        #expect(TabGroupFan.delay(of: 2, count: 3, upward: true) == 0)
        #expect(TabGroupFan.delay(of: 0, count: 3, upward: true) == 2 * TabGroupFan.stagger)
        #expect(TabGroupFan.delay(of: 0, count: 3, upward: false) == 0)
    }

    private func tab(_ top: Double, _ height: Double = 80) -> ScreenRect { ScreenRect(x: 6, y: top, width: 48, height: height) }

    @Test func theTabsTheFanWouldCoverMakeRoomWithTheTabGap() {
        // Fan upward from the group tab at 800: members at 594…694 and 700…794 (with the gaps).
        let fan = TabGroupFan.layout(group: group, heights: [100, 94], area: 0...1000)
        let near = tab(714), next = tab(628), far = tab(100), below = tab(906)
        let room = TabGroupFan.makeRoom(fan: fan.rects, group: group, others: [near, next, far, below], area: 0...1000)
        let fanTop = fan.rects[0].minY
        // The nearest is pushed above the fan with the tab gap, the next one above it in turn.
        #expect(room[0]?.maxY == fanTop - TabGroupFan.gap)
        #expect(room[1]?.maxY == room[0]!.minY - TabGroupFan.gap)
        // Not in the way: where they are; the side below an upward fan is left alone.
        #expect(room[2] == far)
        #expect(room[3] == below)
    }

    @Test func aTabWithNoRoomLeftStepsAside() {
        let fan = TabGroupFan.layout(group: group, heights: [100, 94], area: 0...1000)
        // Two tabs above, pushed up: the second (tall) one would go past the top of the usable area.
        let room = TabGroupFan.makeRoom(fan: fan.rects, group: group, others: [tab(700), tab(10, 560)], area: 0...1000)
        #expect(room[0]?.maxY == fan.rects[0].minY - TabGroupFan.gap)
        #expect(room[1] == nil)
    }

    // Review 2026-11-05: a pinned window's tab moved off its window when the fan had room.
    @Test func aPinnedWindowsTabStaysAndTheOthersMakeRoomAroundIt() {
        let fan = TabGroupFan.layout(group: group, heights: [100, 94], area: 0...1000)
        let pinned = tab(714), next = tab(628)
        let room = TabGroupFan.makeRoom(fan: fan.rects, group: group, others: [pinned, next], anchored: [true, false], area: 0...1000)
        #expect(room[0] == pinned)
        // The next one, in the fan's way, goes above the pinned tab, never over it.
        #expect(room[1]!.maxY <= pinned.minY - TabGroupFan.gap)
        #expect(room[1]!.maxY <= fan.rects[0].minY - TabGroupFan.gap)
    }

    @Test func aDownwardFanPushesTheTabsBelow() {
        let high = ScreenRect(x: 6, y: 50, width: 48, height: 100)
        let fan = TabGroupFan.layout(group: high, heights: [100, 100], area: 0...1000)
        let room = TabGroupFan.makeRoom(fan: fan.rects, group: high, others: [tab(160), tab(0, 40)], area: 0...1000)
        #expect(room[0]?.minY == fan.rects[1].maxY + TabGroupFan.gap)
        #expect(room[1] == tab(0, 40))
    }
}

@Suite("Tab groups: dragging a tab onto another")
struct TabGroupDropTests {
    private let shown = [ScreenRect(x: 6, y: 0, width: 48, height: 100), ScreenRect(x: 6, y: 106, width: 48, height: 100),
                         ScreenRect(x: 6, y: 212, width: 48, height: 100)]

    @Test func onlyTheMiddleOfAnotherTabArmsIt() {
        #expect(TabGroupDrop.target(shown: shown, dragged: 0, centerY: 156) == 1)
        // Near its edges the drag reorders instead.
        #expect(TabGroupDrop.target(shown: shown, dragged: 0, centerY: 110) == nil)
        #expect(TabGroupDrop.target(shown: shown, dragged: 0, centerY: 200) == nil)
        // Never itself, never a refused one.
        #expect(TabGroupDrop.target(shown: shown, dragged: 1, centerY: 156) == nil)
        #expect(TabGroupDrop.target(shown: shown, dragged: 0, centerY: 262, allowed: { $0 != 2 }) == nil)
    }

    @Test func holdingStillAllowsSixPoints() {
        let anchor = ScreenPoint(x: 10, y: 10)
        #expect(TabGroupDrop.isHeldStill(ScreenPoint(x: 14, y: 14), since: anchor))
        #expect(!TabGroupDrop.isHeldStill(ScreenPoint(x: 17, y: 10), since: anchor))
    }
}

@Suite("Tab groups: name and colours")
struct TabGroupLookTests {
    @Test func categoriesHavePlainNames() {
        #expect(TabGroupName.categoryName("public.app-category.music") == "Music")
        #expect(TabGroupName.categoryName("public.app-category.social-networking") == "Social Networking")
        #expect(TabGroupName.categoryName("public.app-category.racing-games") == "Games")
        #expect(TabGroupName.categoryName("public.app-category.unknown") == nil && TabGroupName.categoryName(nil) == nil)
    }

    @Test func theSuggestedNameFollowsTheMembers() {
        typealias App = TabGroupName.App
        let music = "public.app-category.music"
        #expect(TabGroupName.suggest([App(name: "Music", category: music), App(name: "Spotify", category: music)]) == "Music")
        #expect(TabGroupName.suggest([App(name: "Mail", category: "public.app-category.productivity"),
                                      App(name: "Calendar", category: nil)]) == "Mail & Calendar")
        #expect(TabGroupName.suggest([App(name: "Mail", category: nil), App(name: "Calendar", category: nil),
                                      App(name: "Notes", category: nil)]) == "Mail, Calendar & 1 More")
        // Windows of one app: the app's name.
        #expect(TabGroupName.suggest([App(name: "Safari", category: "public.app-category.productivity"),
                                      App(name: "Safari", category: "public.app-category.productivity")]) == "Safari")
    }

    @Test func gradientStopsAreEvenlySpacedInMemberOrder() {
        let red = RGB(red: 1, green: 0, blue: 0), blue = RGB(red: 0, green: 0, blue: 1), green = RGB(red: 0, green: 1, blue: 0)
        #expect(TabGroupGradient.stops([red, blue]).map(\.location) == [0, 1])
        #expect(TabGroupGradient.stops([red, blue, green]).map(\.color) == [red, blue, green])
        #expect(TabGroupGradient.stops([red, blue, green, red, blue]).map(\.location) == [0, 0.25, 0.5, 0.75, 1])
        #expect(TabGroupGradient.stops([red]).map(\.location) == [0, 1])
        #expect(TabGroupGradient.stops([]).isEmpty)
    }

    private func pixels(_ list: [(UInt8, UInt8, UInt8, UInt8, Int)]) -> [UInt8] {
        list.flatMap { r, g, b, a, count in Array(repeating: [r, g, b, a], count: count).flatMap { $0 } }
    }

    @Test func anIconsColourIsItsFrequentVividHue() {
        // Mostly white with a big blue area and a small red one; transparent corners.
        let icon = pixels([(255, 255, 255, 255, 500), (20, 90, 230, 255, 300), (230, 30, 30, 255, 40), (0, 0, 0, 0, 200)])
        let colour = IconColor.dominant(rgba: icon, premultiplied: false)!
        #expect(colour.blue > 0.8 && colour.red < 0.2)
    }

    @Test func greyAndBlackIconsHaveNoColour() {
        let icon = pixels([(128, 128, 128, 255, 500), (10, 10, 10, 255, 300), (250, 250, 250, 255, 100)])
        #expect(IconColor.dominant(rgba: icon, premultiplied: false) == nil)
        #expect(IconColor.dominant(rgba: []) == nil)
    }

    @Test func premultipliedPixelsAreReadAsTheirRealColour() {
        // 60 % opaque orange, premultiplied.
        let icon = pixels([(150, 60, 0, 153, 100)])
        let colour = IconColor.dominant(rgba: icon)!
        #expect(colour.red > 0.95 && colour.green > 0.35 && colour.green < 0.45)
    }
}
