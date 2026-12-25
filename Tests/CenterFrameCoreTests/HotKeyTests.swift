import Testing
@testable import CenterFrameCore

@Suite("Hotkeys")
struct HotKeyTests {
    private func sc(_ code: Int, _ mods: ShortcutModifiers = []) -> Shortcut { Shortcut(keyCode: code, modifiers: mods) }

    @Test func exactlyTheSpecKeys() {
        let expected: [HotKeyAction: String] = [
            .frameToggle: "F3", .toShelf: "⇧F3", .focusMode: "⌃⇧F3",
            .leftHalf: "⌃⌥←", .rightHalf: "⌃⌥→", .topHalf: "⌃⌥↑", .bottomHalf: "⌃⌥↓", .almostMaximize: "⌃⌥⌫", .bringAllBack: "⌃⌥⌘0",
        ]
        #expect(Set(expected.keys) == Set(HotKeyAction.allCases))
        for (action, label) in expected {
            #expect(action.shortcut.label == label, "\(action)")
        }
        #expect(Set(HotKeyAction.allCases.map(\.shortcut)).count == HotKeyAction.allCases.count)
        #expect(Set(HotKeyAction.allCases.map(\.title)).count == HotKeyAction.allCases.count)
    }

    @Test func keyCodesAreTheCarbonOnes() {
        #expect(HotKeyAction.frameToggle.shortcut == sc(0x63))
        #expect(HotKeyAction.leftHalf.shortcut == sc(0x7B, [.control, .option]))
        #expect(HotKeyAction.rightHalf.shortcut == sc(0x7C, [.control, .option]))
        #expect(HotKeyAction.bringAllBack.shortcut == sc(0x1D, [.control, .option, .command]))
        // ⌃⌥⌫ (maintainer, 2026-11-05: back, "almost maximized like F3 back on the MacBook").
        #expect(HotKeyAction.almostMaximize.shortcut == sc(0x33, [.control, .option]))
    }

    @Test func f3CombinationsGoThroughTheKeyTap() {
        #expect(HotKeyAction.allCases.filter(\.usesKeyTap) == [.frameToggle, .toShelf, .focusMode])
    }

    @Test func pressedKeysFindTheirAction() {
        #expect(HotKeyAction.action(for: sc(99)) == .frameToggle)
        // The Mission Control key code is F3.
        #expect(HotKeyAction.action(for: sc(160, .shift)) == .toShelf)
        #expect(HotKeyAction.action(for: sc(160, [.control, .shift])) == .focusMode)
        #expect(HotKeyAction.action(for: sc(124, [.control, .option])) == .rightHalf)
        #expect(HotKeyAction.action(for: sc(51, [.control, .option])) == .almostMaximize)
        #expect(HotKeyAction.action(for: sc(51, .control)) == nil)
        #expect(HotKeyAction.action(for: sc(126, [.control, .option])) == .topHalf)
        #expect(HotKeyAction.action(for: sc(125, [.control, .option])) == .bottomHalf)
        // Removed shortcuts do nothing: ⌃F3, ⌥F3.
        #expect(HotKeyAction.action(for: sc(99, .control)) == nil)
        #expect(HotKeyAction.action(for: sc(99, .option)) == nil)
    }

    @Test func labelsUseMacOSModifierOrder() {
        #expect(sc(123, [.command, .shift, .option, .control]).label == "⌃⌥⇧⌘←")
        #expect(sc(0x3B).label == "Key 59")
    }

    @Test func theMissionControlKeyReadsAsF3() {
        #expect(sc(Shortcut.missionControlKeyCode, .control) == sc(Shortcut.f3KeyCode, .control))
        #expect(sc(160).label == "F3")
    }
}

@Suite("Shortcuts without the key tap")
struct HotKeyFallbackTests {
    // A Carbon F3 swallowed the key everywhere, so the bare desktop beeped instead of
    // opening Mission Control.
    @Test func plainF3AndShiftF3NeedTheTap() {
        #expect(!HotKeyAction.frameToggle.worksWithoutKeyTap)
        #expect(!HotKeyAction.toShelf.worksWithoutKeyTap)
        // ⌃⇧F3 too: a Carbon hotkey would swallow it while there is no shelf.
        #expect(!HotKeyAction.focusMode.worksWithoutKeyTap)
        #expect(HotKeyAction.leftHalf.worksWithoutKeyTap && HotKeyAction.bringAllBack.worksWithoutKeyTap)
        #expect(HotKeyAction.almostMaximize.worksWithoutKeyTap && !HotKeyAction.almostMaximize.usesKeyTap)
    }

    // With the tap down every refused shortcut was hidden, ⌃⌥⌘0 too.
    @Test func theMenuNamesEveryRefusalTheTapLineDoesNotCover() {
        let failed: [HotKeyAction] = [.frameToggle, .toShelf, .bringAllBack, .focusMode]
        #expect(HotKeyAction.warnings(failed: failed, tapRunning: false) == [.bringAllBack])
        #expect(HotKeyAction.warnings(failed: failed, tapRunning: true) == failed)
        #expect(HotKeyAction.warnings(failed: [], tapRunning: false).isEmpty)
    }
}

@Suite("Which window F3 acts on")
struct KeyTargetTests {
    private let screens = [ScreenRect(x: 0, y: 0, width: 1512, height: 982), ScreenRect(x: -633, y: -1692, width: 3008, height: 1692)]

    // F3 on a full-screen window was taken, found no movable window and beeped.
    @Test func aFullScreenWindowLeavesF3ToMissionControl() {
        let fullScreen = ScreenRect(x: -633, y: -1692, width: 3008, height: 1692)
        #expect(!KeyTarget.frontAppOwnsMovableTop(frontPID: 5, ownPID: 1, top: (5, fullScreen), screens: screens))
        let window = ScreenRect(x: 200, y: 100, width: 900, height: 600)
        #expect(KeyTarget.frontAppOwnsMovableTop(frontPID: 5, ownPID: 1, top: (5, window), screens: screens))
        // Zoomed below the menu bar is not full screen.
        #expect(KeyTarget.frontAppOwnsMovableTop(frontPID: 5, ownPID: 1, top: (5, ScreenRect(x: 0, y: 33, width: 1512, height: 949)), screens: screens))
    }

    @Test func theTopWindowMustBeTheFrontAppsAndNotOurs() {
        let window = ScreenRect(x: 200, y: 100, width: 900, height: 600)
        #expect(!KeyTarget.frontAppOwnsMovableTop(frontPID: 5, ownPID: 1, top: (6, window), screens: screens))   // bare desktop: Finder in front
        #expect(!KeyTarget.frontAppOwnsMovableTop(frontPID: 1, ownPID: 1, top: (1, window), screens: screens))
        #expect(!KeyTarget.frontAppOwnsMovableTop(frontPID: nil, ownPID: 1, top: (5, window), screens: screens))
        #expect(!KeyTarget.frontAppOwnsMovableTop(frontPID: 5, ownPID: 1, top: nil, screens: screens))
    }
}
