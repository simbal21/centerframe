import AppKit
import CenterFrameCore

/// Sleep, display sleep, the lock screen, another user's session and displays coming and going
/// (SPEC §9 "Sleep, lock and displays coming and going", MACOS.md facts 131–135). While one of
/// them is under way (and a settle time after it) CenterFrame gives nothing up: no tab-mode
/// switch, no watchdog release, no shelf ended for a display that is only briefly missing. Once
/// things are calm everything is checked again (`onCalm`). The rules are the Core's `SystemCalm`
/// and `DisplayPresence`; this class feeds them macOS' notifications and the clock.
@MainActor
final class SystemTransitions {
    private let model: AppModel
    private var calm = SystemCalm()
    private var presence: DisplayPresence
    /// How tabs relate to desktops (`TabDisplays.mode`): changes only when things are calm, by
    /// the displays that count (a briefly missing one still counts).
    private(set) var tabMode: TabDisplays.Mode
    /// The mode was last decided with one display.
    private var wasAlone = false
    private var wasCalm = true
    /// The timer ran between "will sleep" and "did wake" (a dark wake?); logged once per sleep.
    private var loggedTimerWhileAsleep = false
    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []

    /// Things became calm again (or a display went for good while they were): check everything.
    var onCalm: (() -> Void)?
    /// Displays missing for good: their shelves end (tabs are carried). Called before `onCalm`.
    var onDisplaysGone: ((Set<String>) -> Void)?
    /// Things stopped being calm: the watchdog holds (pauses or starts over, `holdHiddenWatchdog`).
    var onUnrest: (() -> Void)?

    /// While another session or the lock screen holds the screen, or the displays sleep, macOS is
    /// asked again this often whether that is over (in case its notification was missed).
    private static let pollInterval: TimeInterval = 5

    init(model: AppModel) {
        self.model = model
        presence = DisplayPresence(present: Set(model.displays.map(\.identity.key)))
        tabMode = TabDisplays.mode(displayCount: model.displays.count, canBringApps: AppDesktop.current() != nil)
        observe()
        readStateAtLaunch()
    }

    /// macOS tells nothing about a state that was already on when CenterFrame started (installed
    /// or launched while the Mac is locked or its displays sleep, 2026-11-05): read it once, so
    /// nothing is judged (Accessibility, hidden windows) before the screen is back.
    private func readStateAtLaunch() {
        let now = Self.now
        if CGDisplayIsAsleep(CGMainDisplayID()) != 0 { calm.note(.screensDidSleep, now: now) }
        if let session = CGSessionCopyCurrentDictionary() as? [String: Any] {
            if (session[kCGSessionOnConsoleKey as String] as? Bool) == false { calm.note(.sessionResigned, now: now) }
            if (session["CGSSessionScreenIsLocked"] as? Bool) == true { calm.note(.screenLocked, now: now) }
        }
        guard calm.isAway else { return }
        Log.app.notice("system: away at launch; \(self.state, privacy: .public)")
        evaluate()
    }

    private static var now: Double { ProcessInfo.processInfo.systemUptime }

    /// Nothing under way, and the settle time after the last thing is over.
    var isCalm: Bool { calm.isCalm(now: Self.now) }

    /// Only display changes hold things still right now (`SystemCalm.isDisplayOnlyUnrest`).
    var isDisplayOnlyUnrest: Bool { calm.isDisplayOnlyUnrest(now: Self.now) }

    /// A display missing only briefly: its shelves and tabs wait for it (MACOS.md fact 62).
    func isBrieflyMissing(_ key: String) -> Bool { presence.brieflyMissing.contains(key) }
    var brieflyMissing: Set<String> { presence.brieflyMissing }

    /// The app delegate read the displays again after macOS said they changed.
    func displaysChanged() { note(.displaysChanged) }

    private func note(_ event: SystemCalm.Event) {
        if event == .willSleep { loggedTimerWhileAsleep = false }
        calm.note(event, now: Self.now)
        Log.app.notice("system: \(String(describing: event), privacy: .public); calm \(self.calm.isCalm(now: Self.now), privacy: .public); \(self.state, privacy: .public)")
        evaluate()
    }

    /// For the log (MACOS.md Open, "Power Nap / dark wake"): what counts as away right now, and
    /// whether CoreGraphics calls the main display asleep.
    private var state: String {
        "asleep \(calm.isAsleep), screens asleep \(calm.screensAreAsleep), locked \(calm.isLocked), other session \(calm.isInOtherSession), main display asleep (CG) \(CGDisplayIsAsleep(CGMainDisplayID()) != 0)"
    }

    private func observe() {
        let workspace = NSWorkspace.shared.notificationCenter
        let events: [(Notification.Name, SystemCalm.Event)] = [
            (NSWorkspace.willSleepNotification, .willSleep), (NSWorkspace.didWakeNotification, .didWake),
            (NSWorkspace.screensDidSleepNotification, .screensDidSleep), (NSWorkspace.screensDidWakeNotification, .screensDidWake),
            (NSWorkspace.sessionDidResignActiveNotification, .sessionResigned),
            (NSWorkspace.sessionDidBecomeActiveNotification, .sessionActive),
        ]
        for (name, event) in events {
            observers.append(workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.note(event) }
            })
        }
        // The lock screen has no NSWorkspace notification; these two are posted by macOS to
        // everyone (fact 133). A missed one is found by `pollSession`.
        let distributed = DistributedNotificationCenter.default()
        for (name, event) in [("com.apple.screenIsLocked", SystemCalm.Event.screenLocked),
                              ("com.apple.screenIsUnlocked", .screenUnlocked)] {
            observers.append(distributed.addObserver(forName: Notification.Name(name), object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.note(event) }
            })
        }
    }

    /// Re-reads the state and calls the parts that must act; sets the timer for the next moment
    /// something can change by itself (settled, a display gone for good, a poll).
    private func evaluate() {
        let now = Self.now
        if calm.expire(now: now) {
            Log.app.notice("system: no wake was told; awake by the clock after \(Int(SystemCalm.maxSleepWithoutWake), privacy: .public) s of uptime; \(self.state, privacy: .public)")
        }
        let settled = calm.isCalm(now: now)
        let connected = Set(model.displays.map(\.identity.key))
        let change = presence.update(connected: connected, now: now, calmSince: calm.calmSince(now: now))
        if !change.returned.isEmpty {
            Log.displays.notice("back after a short absence: \(change.returned.sorted().joined(separator: ", "), privacy: .public); shelves and tabs kept")
        }
        // The mode first: the shelves carried below already make their tabs for it.
        if settled {
            // With one display macOS says which desktop shows; asked only then.
            let count = presence.present.count
            tabMode = TabDisplays.mode(displayCount: count, canBringApps: count == 1 && ((wasAlone && tabMode == .everywhere) || AppDesktop.current() != nil))
            wasAlone = count == 1
        }
        if !change.gone.isEmpty {
            Log.displays.notice("gone for good: \(change.gone.sorted().joined(separator: ", "), privacy: .public)")
            onDisplaysGone?(change.gone)
        }
        if settled != wasCalm {
            wasCalm = settled
            Log.app.notice("system: \(settled ? "calm again; everything is checked" : "under way; nothing is given up", privacy: .public)")
            if settled { onCalm?() } else { onUnrest?() }
        } else if settled, !change.gone.isEmpty || !change.added.isEmpty {
            onCalm?()
        }
        schedule(now: now)
    }

    private func schedule(now: Double) {
        timer?.invalidate()
        timer = nil
        var next: Double?
        if let at = calm.calmAt(now: now) { next = at }
        if calm.isAway { next = min(next ?? .infinity, now + Self.pollInterval) }
        if let calmSince = calm.calmSince(now: now) ?? calm.calmAt(now: now), let gone = presence.goneAt(calmSince: calmSince) {
            next = min(next ?? .infinity, gone)
        }
        guard let next else { return }
        let timer = Timer(timeInterval: max(next - now, 0.05) + 0.01, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                // CenterFrame's clock runs although macOS said "will sleep" and no wake came: a
                // dark wake (Power Nap) or a missed wake. Whether the screens counted as asleep
                // then decides whether the 30 s expiry can wake the watchdog with displays off.
                if self.calm.isAsleep, !self.loggedTimerWhileAsleep {
                    self.loggedTimerWhileAsleep = true
                    Log.app.notice("system: timer runs while asleep (dark wake or missed wake); \(self.state, privacy: .public)")
                }
                self.model.refreshDisplays()
                // Only on the timer: right after its notification macOS may not report the
                // new state yet, and the poll would end it at once.
                self.pollSession()
                self.evaluate()
            }
        }
        timer.tolerance = 0.1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// Asks macOS directly whether the lock screen, another session or display sleep is over
    /// (public CoreGraphics calls; the lock key is undocumented, fact 133). Only ever ends a
    /// state, never starts one: the notifications do that.
    private func pollSession() {
        let now = Self.now
        if calm.isLocked || calm.isInOtherSession,
           let session = CGSessionCopyCurrentDictionary() as? [String: Any] {
            let onConsole = (session[kCGSessionOnConsoleKey as String] as? Bool) ?? true
            let locked = (session["CGSSessionScreenIsLocked"] as? Bool) ?? false
            if calm.isInOtherSession, onConsole {
                calm.note(.sessionActive, now: now)
                Log.app.notice("system: poll finds the session back (its notification was missed)")
            }
            if calm.isLocked, onConsole, !locked {
                calm.note(.screenUnlocked, now: now)
                Log.app.notice("system: poll finds the screen unlocked (its notification was missed)")
            }
        }
        if calm.screensAreAsleep, CGDisplayIsAsleep(CGMainDisplayID()) == 0 {
            calm.note(.screensDidWake, now: now)
            Log.app.notice("system: poll finds the displays awake (their notification was missed)")
        }
    }
}
