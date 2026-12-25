import Testing
@testable import CenterFrameCore

@Suite("How often the safety timers look")
struct TrustWatchTests {
    @Test func closeWhereThePermissionIsTakenAway() {
        #expect(TrustWatch.interval(settingsOpen: true, trusted: true, idle: 0) == 1)
        #expect(TrustWatch.interval(settingsOpen: true, trusted: true, idle: 600) <= 5)
    }

    @Test func closeWhileThePermissionIsMissing() {
        #expect(TrustWatch.interval(settingsOpen: false, trusted: false, idle: 0) == 1)
    }

    @Test func rareOtherwise() {
        #expect(TrustWatch.interval(settingsOpen: false, trusted: true, idle: 0) == 5)
        #expect(TrustWatch.interval(settingsOpen: false, trusted: true, idle: 61) == TrustWatch.longest)
    }

    @Test func theCoverCheckRestsWithTheUserButNotDuringAMove() {
        #expect(SafetyPace.coverCheck(idle: 1, windowMoving: false) == 2)
        #expect(SafetyPace.coverCheck(idle: 59, windowMoving: false) == 2)
        #expect(SafetyPace.coverCheck(idle: 60, windowMoving: false) == 8)
        #expect(SafetyPace.coverCheck(idle: 300, windowMoving: false) == 30)
        #expect(SafetyPace.coverCheck(idle: 300, windowMoving: true) == 2)
    }

    @Test func aWindowOwedItsWayBackIsNeverSlowedDown() {
        #expect(SafetyPace.hiddenCheck(idle: 3600, urgent: true) == 5)
        #expect(SafetyPace.hiddenCheck(idle: 3600, urgent: false) == 30)
        #expect(SafetyPace.hiddenCheck(idle: 0, urgent: false) == 5)
    }
}
