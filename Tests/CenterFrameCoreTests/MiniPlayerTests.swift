import Testing
@testable import CenterFrameCore

@Suite("Mini player recipes")
struct MiniPlayerTests {
    @Test func appleMusicEnglishAndGerman() {
        let en = ["Minimize", "Zoom", "Switch to MiniPlayer", "Keep MiniPlayer on Top", "MiniPlayer"]
        #expect(MiniPlayer.pick(.open, in: en) == 2)
        #expect(MiniPlayer.pick(.close, in: en) == nil)
        let de = ["Minimieren", "Zum MiniPlayer wechseln", "MiniPlayer immer im Vordergrund halten"]
        #expect(MiniPlayer.pick(.open, in: de) == 1)
        #expect(MiniPlayer.pick(.close, in: ["Vom MiniPlayer wechseln"]) == 0)
        #expect(MiniPlayer.pick(.close, in: ["Aus MiniPlayer wechseln"]) == 0)
        #expect(MiniPlayer.pick(.close, in: ["Switch from MiniPlayer"]) == 0)
        #expect(MiniPlayer.pick(.open, in: ["Switch from MiniPlayer", "MiniPlayer"]) == nil)
    }

    @Test func spotify() {
        #expect(MiniPlayer.pick(.open, in: ["Miniplayer öffnen", "Miniplayer schließen"]) == 0)
        #expect(MiniPlayer.pick(.close, in: ["Miniplayer öffnen", "Miniplayer schließen"]) == 1)
        #expect(MiniPlayer.pick(.open, in: ["Open Miniplayer…"]) == 0)
        #expect(MiniPlayer.pick(.close, in: ["Close Miniplayer"]) == 0)
        // Decomposed umlaut, as some menus deliver it.
        #expect(MiniPlayer.pick(.open, in: ["Miniplayer o\u{0308}ffnen"]) == 0)
    }

    @Test func onlyKnownTitlesCount() {
        #expect(MiniPlayer.pick(.open, in: ["Show MiniPlayer Visualizer"]) == nil)
        #expect(MiniPlayer.pick(.open, in: ["Show Miniplayer when minimized"]) == nil)
        #expect(MiniPlayer.pick(.open, in: ["Minimize", "Bring All to Front"]) == nil)
    }

    @Test func bareItemIsAToggleOnlyWithoutExplicitOnes() {
        #expect(MiniPlayer.pick(.open, in: ["Window", "Mini Player"]) == 1)
        #expect(MiniPlayer.pick(.close, in: ["Window", "MiniPlayer"]) == 1)
        #expect(MiniPlayer.pick(.close, in: ["Switch to MiniPlayer", "MiniPlayer"]) == nil)
    }
}

@Suite("Mini player window")
struct MiniPlayerWindowTests {
    @Test func onlyASmallOtherWindowCanBeTheMiniPlayer() {
        #expect(MiniPlayer.canBeMiniPlayer(ScreenSize(width: 340, height: 120), isBigWindow: false))
        #expect(MiniPlayer.canBeMiniPlayer(ScreenSize(width: 700, height: 700), isBigWindow: false))
        #expect(!MiniPlayer.canBeMiniPlayer(ScreenSize(width: 701, height: 300), isBigWindow: false))
        #expect(!MiniPlayer.canBeMiniPlayer(ScreenSize(width: 300, height: 701), isBigWindow: false))
        // The big window itself, even small, is not.
        #expect(!MiniPlayer.canBeMiniPlayer(ScreenSize(width: 600, height: 400), isBigWindow: true))
    }
}
