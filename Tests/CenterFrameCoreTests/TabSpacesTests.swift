import Testing
@testable import CenterFrameCore

@Suite("Tab desktop choice and the watchdog")
struct TabDesktopChoiceTests {
    @Test func defaultShowsEverywhere() {
        let choice = TabDesktopChoice()
        #expect(choice.mode == .all)
        #expect(choice.isShown(on: 1) && choice.isShown(on: nil))
        #expect(choice.isShownSomewhere(among: []))
    }

    @Test func onlyHereShowsOnItsDesktopOnly() {
        let choice = TabDesktopChoice(onlySpace: 2)
        #expect(choice.mode == .onlyHere)
        #expect(choice.isShown(on: 2) && !choice.isShown(on: 1) && !choice.isShown(on: nil))
        #expect(choice.isShownSomewhere(among: [1, 2]))
        #expect(!choice.isShownSomewhere(among: [1]))
    }

    @Test func hiddenHereNeedsAnotherDesktop() {
        #expect(!TabDesktopChoice().canHide(on: 1, among: [1]))
        #expect(TabDesktopChoice().canHide(on: 1, among: [1, 2]))
        // Already hidden on 1: hiding on 2 as well would hide it everywhere.
        #expect(!TabDesktopChoice(hiddenSpaces: [1]).canHide(on: 2, among: [1, 2]))
        #expect(TabDesktopChoice(hiddenSpaces: [1]).canHide(on: 2, among: [1, 2, 3]))
    }

    @Test func hidingReplacesOnlyHere() {
        // Choosing "not here" on the only desktop of an "only here" tab shows it nowhere else.
        #expect(TabDesktopChoice(onlySpace: 1).canHide(on: 1, among: [1, 2]))
    }

    @Test func mergedDesktopsKeepTheRule() {
        let merged = TabDesktopChoice(hiddenSpaces: [1, 2]).merging(2, into: 1)
        #expect(merged.hiddenSpaces == [1])
        #expect(TabDesktopChoice(onlySpace: 3).merging(3, into: 1).onlySpace == 1)
    }

    @Test func aChoiceThatShowsNowhereIsDropped() {
        #expect(TabDesktopChoice(hiddenSpaces: [1]).sanitized(among: [1]) == TabDesktopChoice())
        #expect(TabDesktopChoice(onlySpace: 5).sanitized(among: [1, 2]) == TabDesktopChoice())
        #expect(TabDesktopChoice(hiddenSpaces: [1]).sanitized(among: [1, 2]).hiddenSpaces == [1])
    }

    @Test func watchdogCountsAUserHiddenTabOnlyWhileShownElsewhere() {
        let hiddenHere = TabDesktopChoice(hiddenSpaces: [1])
        // Hidden on this desktop by choice, shown on 2: not a lost window.
        #expect(TabSpaces.countsAsVisible(hiddenHere, current: 1, known: [1, 2], tabOnScreenHere: false))
        // Hidden everywhere: lost.
        #expect(!TabSpaces.countsAsVisible(hiddenHere, current: 1, known: [1], tabOnScreenHere: false))
    }

    @Test func watchdogStillNeedsARealTabWhereTheChoiceShowsIt() {
        let all = TabDesktopChoice()
        #expect(TabSpaces.countsAsVisible(all, current: 1, known: [1, 2], tabOnScreenHere: true))
        #expect(!TabSpaces.countsAsVisible(all, current: 1, known: [1, 2], tabOnScreenHere: false))
        // Only here, standing on another desktop: fine, its tab is on its own desktop.
        let only = TabDesktopChoice(onlySpace: 2)
        #expect(TabSpaces.countsAsVisible(only, current: 1, known: [1, 2], tabOnScreenHere: false))
        #expect(!TabSpaces.countsAsVisible(only, current: 2, known: [1, 2], tabOnScreenHere: false))
    }
}
