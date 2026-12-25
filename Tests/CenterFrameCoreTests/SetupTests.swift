import Foundation
import Testing
@testable import CenterFrameCore

@Suite("Setup assistant")
struct SetupTests {
    @Test func accessStateFromTrustAndProbe() {
        #expect(AccessState.from(trusted: false, probe: .readable) == .notTrusted)
        #expect(AccessState.from(trusted: true, probe: .readable) == .working)
        // An outdated grant: trusted, but AXWindows answers -25204 or empty windows.
        #expect(AccessState.from(trusted: true, probe: .unreadable) == .trustedButBroken)
        #expect(AccessState.from(trusted: true, probe: .nothingToRead) == .trustedUntested)
        #expect(AccessState.working.isUsable && AccessState.trustedUntested.isUsable)
        #expect(!AccessState.notTrusted.isUsable && !AccessState.trustedButBroken.isUsable)
    }

    // After setup was done, a missing grant right after login is checked five times before the
    // assistant opens, like a broken one.
    @Test func atLaunchFirstRunOpensSetupWasDoneChecksFirst() {
        #expect(SetupFlow.atLaunch(forced: false, completed: false) == .open(nil))
        #expect(SetupFlow.atLaunch(forced: false, completed: true) == .confirmAccessFirst)
        #expect(SetupFlow.atLaunch(forced: true, completed: true) == .open(.welcome))
        #expect(SetupFlow.atLaunch(forced: true, completed: false) == .open(.welcome))
        #expect(SetupFlow.launchChecks == 5 && SetupFlow.launchCheckInterval == 1)
        #expect(SetupFlow.firstStep(completed: true, access: .trustedButBroken) == .access)
        #expect(SetupFlow.firstStep(completed: false, access: .notTrusted) == .welcome)
    }

    @Test func permissionStepWaitsForWorkingAccess() {
        var flow = SetupFlow(step: .access)
        let movedWithoutGrant = flow.next(access: .notTrusted)
        let movedWhileBroken = flow.next(access: .trustedButBroken)
        #expect(!movedWithoutGrant && !movedWhileBroken && flow.step == .access)
        let updatedWhileBroken = flow.update(access: .trustedButBroken)
        #expect(!updatedWhileBroken)
        let updatedWhenWorking = flow.update(access: .working)
        #expect(updatedWhenWorking && flow.step == .displays)   // moves on by itself, to the displays
    }

    @Test func untestedAccessNeedsAClickButIsAllowed() {
        var flow = SetupFlow(step: .access)
        let updated = flow.update(access: .trustedUntested)
        #expect(!updated && flow.step == .access)
        let clicked = flow.next(access: .trustedUntested)
        #expect(clicked && flow.step == .displays)
    }

    @Test func walkingThroughAndBack() {
        var flow = SetupFlow()
        #expect(flow.isFirst && flow.progress == 0)
        flow.back()
        #expect(flow.step == .welcome)
        let pastWelcome = flow.next(access: .notTrusted)
        #expect(pastWelcome && flow.step == .access)   // welcome never blocks
        let pastAccess = flow.next(access: .working)
        #expect(pastAccess && flow.step == .displays)
        let pastDisplays = flow.next(access: .working)
        let pastBasics = flow.next(access: .working)
        #expect(pastDisplays && pastBasics && flow.step == .tabs)
        let pastTabs = flow.next(access: .working)
        #expect(pastTabs && flow.step == .animations)   // the optional step after the basics
        let pastAnimations = flow.next(access: .working)
        #expect(pastAnimations && flow.isLast && flow.progress == 1)   // never blocks
        let pastDone = flow.next(access: .working)
        #expect(!pastDone)   // nothing after done
        flow.back()
        #expect(flow.step == .animations)
    }

    @Test func losingAccessLaterGoesBackToThePermissionStep() {
        for step in [SetupStep.displays, .basics, .tabs] {
            var later = SetupFlow(step: step)
            let back = later.update(access: .notTrusted)
            #expect(back && later.step == .access)
        }
        var animations = SetupFlow(step: .animations)
        let fromAnimations = animations.update(access: .notTrusted)
        #expect(fromAnimations && animations.step == .access)
        var finished = SetupFlow(step: .done)
        let fromDone = finished.update(access: .notTrusted)
        #expect(!fromDone && finished.step == .done)   // the last page stays
        var welcome = SetupFlow()
        let fromWelcome = welcome.update(access: .notTrusted)
        #expect(!fromWelcome && welcome.step == .welcome)   // the welcome page stays
    }

    @Test func thePermissionStepMovesOnByItselfOnlyAfterAProblemWasSolved() {
        // Opened on purpose with working access: it stays (its button can switch a stuck grant off and on).
        var onPurpose = SetupFlow(step: .access)
        #expect(onPurpose.react(to: .working) == .none && onPurpose.step == .access)
        // A problem first, then working: it moves on (after a pause, the app's part).
        var solved = SetupFlow(step: .access)
        #expect(solved.react(to: .trustedButBroken) == .none)
        #expect(solved.react(to: .working) == .advanceAfterPause && solved.sawProblem)
        // Later steps: losing access goes back at once.
        var later = SetupFlow(step: .basics)
        #expect(later.react(to: .working) == .none)
        #expect(later.react(to: .notTrusted) == .changed && later.step == .access)
    }

    @Test func closingCountsAsDoneWithWorkingAccessOrAfterThePermissionStep() {
        #expect(SetupFlow(step: .welcome).closingCompletes(access: .working))
        #expect(!SetupFlow(step: .access).closingCompletes(access: .trustedUntested))
        #expect(SetupFlow(step: .displays).closingCompletes(access: .notTrusted))
        #expect(SetupFlow(step: .basics).closingCompletes(access: .notTrusted))
        #expect(SetupFlow(step: .done).closingCompletes(access: .trustedUntested))
    }
}
