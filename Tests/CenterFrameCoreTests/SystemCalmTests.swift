import Testing
@testable import CenterFrameCore

/// Sleep, lock and displays coming and going (SPEC §9): nothing is given up on a moment that is
/// about to change again. Device log 2026-11-04: on wake the monitor was gone for 2.3 s, the
/// tab mode switched twice and four tabs were lost.
@Suite("Sleep, lock and displays coming and going")
struct SystemCalmTests {
    @Test func calmUntilSomethingHappens() {
        let calm = SystemCalm()
        #expect(calm.isCalm(now: 0))
        #expect(calm.calmAt(now: 0) == nil)
    }

    @Test func sleepHoldsEverythingUntilWakeAndTheSettleTimeAfterIt() {
        var calm = SystemCalm()
        calm.note(.willSleep, now: 100)
        #expect(!calm.isCalm(now: 101))
        #expect(calm.calmAt(now: 101) == nil)   // waits for macOS, not for a clock
        calm.note(.didWake, now: 102)
        #expect(!calm.isCalm(now: 102 + SystemCalm.settleAfterWake - 0.1))
        #expect(calm.calmAt(now: 103) == 102 + SystemCalm.settleAfterWake)
        #expect(calm.isCalm(now: 102 + SystemCalm.settleAfterWake))
        #expect(calm.calmSince(now: 110) == 102 + SystemCalm.settleAfterWake)
    }

    @Test func aMissedWakeEndsAfterTheAwakeClockRanOn() {
        var calm = SystemCalm()
        calm.note(.willSleep, now: 10)
        calm.expire(now: 10 + SystemCalm.maxSleepWithoutWake - 1)
        #expect(calm.isAway)
        calm.expire(now: 10 + SystemCalm.maxSleepWithoutWake + 1)
        #expect(!calm.isAway)
        #expect(calm.isCalm(now: 10 + SystemCalm.maxSleepWithoutWake + 1 + SystemCalm.settleAfterWake))
    }

    @Test func displaySleepLockAndAnotherSessionEachHoldUntilTheirEnd() {
        for (start, end) in [(SystemCalm.Event.screensDidSleep, SystemCalm.Event.screensDidWake),
                             (.screenLocked, .screenUnlocked), (.sessionResigned, .sessionActive)] {
            var calm = SystemCalm()
            calm.note(start, now: 0)
            #expect(!calm.isCalm(now: 1000))
            calm.note(end, now: 1000)
            #expect(!calm.isCalm(now: 1001))
            #expect(calm.isCalm(now: 1000 + SystemCalm.settleAfterWake))
        }
    }

    @Test func comingBackToTheSessionAlsoEndsTheLock() {
        var calm = SystemCalm()
        calm.note(.screenLocked, now: 0)
        calm.note(.sessionResigned, now: 1)
        calm.note(.sessionActive, now: 50)
        #expect(!calm.isLocked)
        #expect(calm.isCalm(now: 50 + SystemCalm.settleAfterWake))
    }

    @Test func displayChangesSettleAfterTheLastOneButNeverHoldForever() {
        var calm = SystemCalm()
        calm.note(.displaysChanged, now: 0)
        #expect(!calm.isCalm(now: 2))
        calm.note(.displaysChanged, now: 2)
        #expect(!calm.isCalm(now: 4))
        #expect(calm.isCalm(now: 2 + SystemCalm.settleAfterDisplays))
        // A display that keeps flickering: calm again at the latest after `maxDisplayUnrest`.
        var flicker = SystemCalm()
        var t = 100.0
        while t < 100 + SystemCalm.maxDisplayUnrest + 10 {
            flicker.note(.displaysChanged, now: t)
            t += 1
        }
        #expect(flicker.isCalm(now: 100 + SystemCalm.maxDisplayUnrest))
    }

    // A dock or HDMI handshake that reconnects every 3–5 s started a new burst with
    // every change, so the 20 s cap never applied and the watchdog stayed off for as long as the
    // cable blinked.
    @Test func aCableThatBlinksEveryFewSecondsIsCalmForGoodAfterTheCap() {
        var calm = SystemCalm()
        var t = 0.0
        while t <= 120 {
            calm.note(.displaysChanged, now: t)
            if t >= SystemCalm.maxDisplayUnrest { #expect(calm.isCalm(now: t)) }
            t += 4
        }
        #expect(calm.isCalm(now: SystemCalm.maxDisplayUnrest))
        #expect(calm.calmSince(now: 60) == SystemCalm.maxDisplayUnrest)
        // Once the cable has been still for `burstEndsAfter`, a new change holds things again.
        calm.note(.displaysChanged, now: 120 + SystemCalm.burstEndsAfter)
        #expect(!calm.isCalm(now: 120 + SystemCalm.burstEndsAfter + 1))
    }

    @Test func onlyDisplayChangesCountAsDisplayOnlyUnrest() {
        var calm = SystemCalm()
        calm.note(.displaysChanged, now: 0)
        #expect(calm.isDisplayOnlyUnrest(now: 1))
        #expect(!calm.isDisplayOnlyUnrest(now: SystemCalm.settleAfterDisplays))   // calm again
        // The settle time after a wake is not display-only, nor is anything away.
        calm.note(.didWake, now: 10)
        calm.note(.displaysChanged, now: 11)
        #expect(!calm.isDisplayOnlyUnrest(now: 12))
        calm.note(.screenLocked, now: 20)
        calm.note(.displaysChanged, now: 21)
        #expect(!calm.isDisplayOnlyUnrest(now: 22))
    }

    // Together with the watchdog as `HiddenWindowGuard` runs it: changes at
    // t = 0, 4, 8, … with a check every 0.5 s. A window hidden without a visible tab is released,
    // and the display-only unrest pauses its clock rather than starting it over.
    @Test func theWatchdogStillReleasesWhileACableBlinks() {
        var calm = SystemCalm()
        var watchdog = HiddenWindowWatchdog()
        var released: Double?
        var t = 0.0
        while t <= 60, released == nil {
            if t.truncatingRemainder(dividingBy: 4) == 0 { calm.note(.displaysChanged, now: t) }
            if calm.isCalm(now: t) {
                if !watchdog.orphans(hidden: [7], withVisibleTab: [], now: t).isEmpty { released = t }
            } else if calm.isDisplayOnlyUnrest(now: t) {
                watchdog.pause(now: t)
            } else {
                watchdog = HiddenWindowWatchdog()
            }
            t += 0.5
        }
        // Calm slices of 1 s (3–4 s, 7–8 s, 11–12 s): more than 1.5 s of calm time by the third.
        // Started over at every change, the clock would never get past 1 s.
        #expect(released == 11)
    }

    @Test func aDisplayChangeDuringWakeDoesNotShortenTheSettleTime() {
        var calm = SystemCalm()
        calm.note(.willSleep, now: 0)
        calm.note(.didWake, now: 10)
        calm.note(.displaysChanged, now: 11)
        #expect(!calm.isCalm(now: 10 + SystemCalm.settleAfterWake - 0.5))
    }
}

@Suite("Displays missing briefly or for good")
struct DisplayPresenceTests {
    @Test func aBrieflyMissingDisplayStillCounts() {
        // The device log of 2026-11-04: the monitor vanished on wake and was back 2.3 s later.
        var presence = DisplayPresence(present: ["mac", "monitor"])
        var change = presence.update(connected: ["mac"], now: 0, calmSince: nil)
        #expect(change.isEmpty)
        #expect(presence.present == ["mac", "monitor"])
        #expect(presence.brieflyMissing == ["monitor"])
        change = presence.update(connected: ["mac", "monitor"], now: 2.3, calmSince: nil)
        #expect(change.returned == ["monitor"] && change.gone.isEmpty)
        #expect(presence.brieflyMissing.isEmpty)
    }

    @Test func goneOnlyAfterItWasMissingInCalmTimes() {
        var presence = DisplayPresence(present: ["mac", "monitor"])
        _ = presence.update(connected: ["mac"], now: 0, calmSince: nil)
        // Not calm (asleep, settling): the clock does not run, however long it takes.
        #expect(presence.update(connected: ["mac"], now: 600, calmSince: nil).gone.isEmpty)
        // Calm from 605 on: gone only `goneAfter` later.
        #expect(presence.goneAt(calmSince: 605) == 605 + DisplayPresence.goneAfter)
        #expect(presence.update(connected: ["mac"], now: 605 + DisplayPresence.goneAfter - 0.1, calmSince: 605).gone.isEmpty)
        let change = presence.update(connected: ["mac"], now: 605 + DisplayPresence.goneAfter, calmSince: 605)
        #expect(change.gone == ["monitor"])
        #expect(presence.present == ["mac"])
        #expect(presence.goneAt(calmSince: 0) == nil)
        // Plugged in again later: a new display as far as the presence goes.
        #expect(presence.update(connected: ["mac", "monitor"], now: 700, calmSince: 605).added == ["monitor"])
    }

    @Test func unpluggedWhileAwakeCountsFromTheMomentItWentMissing() {
        var presence = DisplayPresence(present: ["mac", "monitor"])
        _ = presence.update(connected: ["mac"], now: 10, calmSince: nil)
        // Calm since long before (no settle after this change yet): its own time counts.
        #expect(presence.goneAt(calmSince: 0) == 10 + DisplayPresence.goneAfter)
    }
}
