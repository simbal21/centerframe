/// Sleep, display sleep, the lock screen, another user's session and displays coming and going
/// (SPEC §9 "Sleep, lock and displays coming and going", MACOS.md facts 131–135). While any of
/// them is under way, macOS reports displays, Spaces and windows that are about to change again:
/// a monitor vanishes for two seconds on wake, the window server answers badly. Nothing that
/// ends a shelf, switches the tab mode or releases a hidden window may be decided on such a
/// moment. `SystemCalm` says when things are calm again; `DisplayPresence` says which displays
/// count as there. Pure: the app feeds the events and the clock (system uptime, which stands still
/// while the Mac sleeps).
public struct SystemCalm: Sendable, Equatable {
    public enum Event: Sendable, Equatable {
        case willSleep, didWake
        case screensDidSleep, screensDidWake
        case screenLocked, screenUnlocked
        /// Another user's session took the screen (fast user switching), or came back.
        case sessionResigned, sessionActive
        case displaysChanged
    }

    /// After wake, display wake, unlock or coming back to the session: this long before anything
    /// is judged again (monitors come back a few seconds after the Mac; the device log of
    /// 2026-11-04 shows a 2.3 s gap).
    public static let settleAfterWake: Double = 5
    /// After the last display change of a burst.
    public static let settleAfterDisplays: Double = 3
    /// A burst of display changes holds things still at most this long (a display that keeps
    /// flickering must not switch the safety rules off for good).
    public static let maxDisplayUnrest: Double = 20
    /// A burst ends only once no display changed for this long. A cable that blinks every few
    /// seconds is one long burst, so the cap above holds for it too (with a new
    /// burst per change it never applied).
    public static let burstEndsAfter: Double = 10
    /// A sleep whose wake was never told: once the clock (which stands still in sleep) has run
    /// this long after "will sleep", the Mac is awake.
    public static let maxSleepWithoutWake: Double = 30

    private var asleepSince: Double?
    private var screensAsleep = false
    private var locked = false
    private var away = false
    /// Not calm before this time: after wake, display wake, unlock or coming back.
    private var settleUntil = -Double.infinity
    /// Not calm before this time: after display changes.
    private var displayQuietUntil = -Double.infinity
    private var quietUntil: Double { max(settleUntil, displayQuietUntil) }
    /// The display burst under way: when it began and when its last change came.
    private var burstStart: Double?
    private var lastDisplayChange = -Double.infinity

    public init() {}

    public mutating func note(_ event: Event, now: Double) {
        switch event {
        case .willSleep:
            asleepSince = now
        case .didWake:
            asleepSince = nil
            // The displays wake with the Mac; if they don't, "screens did sleep" comes again.
            screensAsleep = false
            settle(now)
        case .screensDidSleep:
            screensAsleep = true
        case .screensDidWake:
            screensAsleep = false
            settle(now)
        case .screenLocked:
            locked = true
        case .screenUnlocked:
            locked = false
            settle(now)
        case .sessionResigned:
            away = true
        case .sessionActive:
            // Back from another session means through the login window: unlocked too.
            away = false
            locked = false
            settle(now)
        case .displaysChanged:
            if burstStart == nil || now - lastDisplayChange >= Self.burstEndsAfter { burstStart = now }
            lastDisplayChange = now
            let end = min(now + Self.settleAfterDisplays, (burstStart ?? now) + Self.maxDisplayUnrest)
            displayQuietUntil = max(displayQuietUntil, end)
        }
    }

    private mutating func settle(_ now: Double) {
        settleUntil = max(settleUntil, now + Self.settleAfterWake)
    }

    /// A sleep without its wake is over once the awake clock ran on (see `maxSleepWithoutWake`).
    /// Returns whether it ended now (the app logs it: a dark wake would show here, MACOS.md Open).
    @discardableResult
    public mutating func expire(now: Double) -> Bool {
        guard let since = asleepSince, now - since > Self.maxSleepWithoutWake else { return false }
        asleepSince = nil
        settle(now)
        return true
    }

    /// Something that lasts until macOS says it is over: asleep, displays asleep, locked, another session.
    public var isAway: Bool { asleepSince != nil || screensAsleep || locked || away }

    /// "Will sleep" came and its wake did not yet.
    public var isAsleep: Bool { asleepSince != nil }

    /// Only display changes hold things still right now (nothing away, no settle time after a
    /// wake or unlock running). The watchdog pauses then instead of starting over, so its clocks
    /// add up across short calm moments between the changes of a blinking cable.
    public func isDisplayOnlyUnrest(now: Double) -> Bool {
        !isAway && now >= settleUntil && now < displayQuietUntil
    }

    public var isLocked: Bool { locked }
    public var screensAreAsleep: Bool { screensAsleep }
    public var isInOtherSession: Bool { away }

    /// Whether things are calm: nothing under way and the settle time after the last one is over.
    public func isCalm(now: Double) -> Bool { !isAway && now >= quietUntil }

    /// Since when things are calm (nil: they are not). Clocks that only run in calm times (a
    /// display missing for good) count from here.
    public func calmSince(now: Double) -> Double? { isCalm(now: now) ? quietUntil : nil }

    /// When things will be calm if nothing else happens; nil when that waits for macOS (asleep,
    /// locked …) or they are calm already.
    public func calmAt(now: Double) -> Double? {
        guard !isAway, now < quietUntil else { return nil }
        return quietUntil
    }
}

/// Which displays count as there (SPEC §9, MACOS.md fact 62): a display that is missing only
/// briefly (reconnecting, waking, a cable that blinks) still counts, with its shelves, tabs and
/// the tab mode. It is gone for good only after it was missing for `goneAfter` seconds of calm
/// time (the clock does not run while `SystemCalm` is not calm).
public struct DisplayPresence: Sendable, Equatable {
    public static let goneAfter: Double = 5

    /// Connected now, or missing only briefly.
    public private(set) var present: Set<String>
    /// Missing displays that still count, and when they went missing.
    private var missingSince: [String: Double] = [:]

    public init(present: Set<String> = []) {
        self.present = present
    }

    public struct Change: Equatable, Sendable {
        /// Missing for good now: their shelves end (tabs are carried, `TabCarry`).
        public var gone: Set<String> = []
        /// Back after being missing only briefly: nothing of theirs was given up.
        public var returned: Set<String> = []
        /// Connected and not counted before (new, or back after being gone for good).
        public var added: Set<String> = []
        public var isEmpty: Bool { gone.isEmpty && returned.isEmpty && added.isEmpty }
    }

    /// Displays missing but still counted.
    public var brieflyMissing: Set<String> { Set(missingSince.keys) }

    /// `connected`: the display keys macOS lists now. `calmSince`: from `SystemCalm.calmSince`
    /// (nil while not calm: no display is called gone then).
    public mutating func update(connected: Set<String>, now: Double, calmSince: Double?) -> Change {
        var change = Change()
        for key in connected {
            if missingSince.removeValue(forKey: key) != nil {
                change.returned.insert(key)
            } else if !present.contains(key) {
                present.insert(key)
                change.added.insert(key)
            }
        }
        for key in present where !connected.contains(key) {
            let since = missingSince[key] ?? now
            missingSince[key] = since
            guard let calm = calmSince, now - max(since, calm) >= Self.goneAfter else { continue }
            missingSince[key] = nil
            change.gone.insert(key)
        }
        present.subtract(change.gone)
        return change
    }

    /// When the next briefly missing display will count as gone (if things stay calm from
    /// `calmSince` on); nil when none is missing.
    public func goneAt(calmSince: Double) -> Double? {
        missingSince.values.map { max($0, calmSince) + Self.goneAfter }.min()
    }
}
