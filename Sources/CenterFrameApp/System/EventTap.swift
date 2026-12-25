import AppKit
import CenterFrameCore
import os

/// One event tap (the key tap or the detent tap): start, stop, a watchdog that switches it back
/// on, and the switch-off macOS does when a tap was slow once.
///
/// Both taps run on `TapThread`, never on the main run loop (MACOS.md fact 161): every key press
/// and mouse drag on the whole Mac waits for a tap's answer, so it must not wait for CenterFrame's
/// animations and layouts. The handler runs on the tap thread and must not touch main-actor
/// state; it reads what the main actor published (`TapState`) and sends work to the main actor.
/// Start, stop and the watchdog may be called from any thread; the port is behind a lock.
final class EventTap: @unchecked Sendable {
    /// Called on the tap thread for every event of the mask; returns the event (maybe changed) or
    /// nil to swallow it.
    typealias Handler = @Sendable (CGEventType, CGEvent) -> Unmanaged<CGEvent>?

    private struct Port {
        let tap: CFMachPort
        let source: CFRunLoopSource
        let loop: CFRunLoop
    }

    let name: String
    private let log: Logger
    private let mask: CGEventMask
    private let handler: Handler
    /// Called on the tap thread when macOS switched the tap off (it is switched on again right
    /// after), and on stop: state kept per press may be stale, since events slipped past meanwhile.
    private let onDisabled: @Sendable () -> Void
    private let port = OSAllocatedUnfairLock<Port?>(uncheckedState: nil)

    init(name: String, log: Logger, events: [CGEventType], handler: @escaping Handler,
         onDisabled: @escaping @Sendable () -> Void = {}) {
        self.name = name
        self.log = log
        mask = events.reduce(CGEventMask(0)) { $0 | CGEventMask(1 << $1.rawValue) }
        self.handler = handler
        self.onDisabled = onDisabled
    }

    var isRunning: Bool { port.withLockUnchecked { $0 != nil } }

    /// Returns false if macOS refused the tap.
    @MainActor @discardableResult
    func start() -> Bool {
        guard !isRunning else { return true }
        // Never an active tap without the permission (fact 160), whatever the model believes.
        guard AXIsProcessTrusted() else {
            log.notice("\(self.name, privacy: .public) tap not started: accessibility answers no")
            return false
        }
        let loop = TapThread.shared.runLoop()
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                          eventsOfInterest: mask, callback: eventTapCallback,
                                          userInfo: Unmanaged.passUnretained(self).toOpaque()) else {
            log.notice("\(self.name, privacy: .public) tap refused (accessibility trusted: \(AXIsProcessTrusted(), privacy: .public))")
            return false
        }
        let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        port.withLockUnchecked { $0 = Port(tap: tap, source: source!, loop: loop) }
        CFRunLoopAddSource(loop, source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        CFRunLoopWakeUp(loop)
        TapThread.shared.register(self)
        log.notice("\(self.name, privacy: .public) tap installed (own thread)")
        return true
    }

    /// Watchdog: switches the tap back on if macOS switched it off without telling the callback.
    func ensureEnabled() {
        guard let tap = port.withLockUnchecked({ $0?.tap }), !CGEvent.tapIsEnabled(tap: tap) else { return }
        log.notice("\(self.name, privacy: .public) tap found disabled; re-enabling")
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    /// Switches the tap off and removes it: Accessibility taken away (fact 160), or quitting. Safe
    /// from any thread, and more than once.
    func stop(reason: String) {
        guard let old = port.withLockUnchecked({ current -> Port? in
            defer { current = nil }
            return current
        }) else { return }
        CGEvent.tapEnable(tap: old.tap, enable: false)
        CFRunLoopRemoveSource(old.loop, old.source, .commonModes)
        CFMachPortInvalidate(old.tap)
        onDisabled()
        log.notice("\(self.name, privacy: .public) tap removed (\(reason, privacy: .public))")
    }

    /// On the tap thread, for every event.
    fileprivate func handle(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        // macOS switched the tap off (it was too slow once, or user input): forget per-press
        // state, switch it back on here, and let the event pass unchanged (fact 38).
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            log.notice("\(self.name, privacy: .public) tap disabled by macOS (\(type == .tapDisabledByTimeout ? "timeout" : "user input", privacy: .public)); re-enabling")
            onDisabled()
            if let tap = port.withLockUnchecked({ $0?.tap }) { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        return handler(type, event)
    }
}

/// The C callback of every tap: finds its `EventTap` through the user info. The taps live as long
/// as the app (`KeyTap.shared`, `DetentTap.shared`), so the unretained pointer stays valid.
private func eventTapCallback(
    proxy: CGEventTapProxy, type: CGEventType, event: CGEvent, refcon: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    guard let refcon else { return Unmanaged.passUnretained(event) }
    return Unmanaged<EventTap>.fromOpaque(refcon).takeUnretainedValue().handle(type, event)
}

/// The thread both event taps run on, with its own run loop (MACOS.md fact 161), and the
/// Accessibility watch that cuts the taps off the moment the permission is gone (fact 160).
///
/// An active tap that outlives a revoked Accessibility grant can freeze keyboard and mouse
/// Mac-wide on macOS 27, without a `tapDisabled` event first. So while the thread runs it asks
/// `AXIsProcessTrusted()` (on this thread, so a busy main thread cannot delay it) as often as
/// `TrustWatch.interval` says: once a second while System Settings runs, where a user takes the
/// permission away, else rarely (fact 33). It stops every tap at once when the answer is no; the main actor then hears of the change
/// (`onTrustChanged`) and takes the usual path (`AppModel.refreshTrust`: taps stop, Carbon hotkeys
/// take over; when the permission is back, everything starts again).
final class TapThread: @unchecked Sendable {
    static let shared = TapThread()

    private struct State {
        var loop: CFRunLoop?
        var timer: CFRunLoopTimer?
        var taps: [EventTap] = []
        var stopping = false
        /// The last answer of `AXIsProcessTrusted`, as the tap thread saw it.
        var trusted = AXIsProcessTrusted()
        /// System Settings runs: the permission may be taken away any moment.
        var settingsOpen = false
    }

    private let state = OSAllocatedUnfairLock<State>(uncheckedState: State())
    /// Called on the main actor when the tap thread saw the permission change.
    nonisolated(unsafe) var onTrustChanged: (@MainActor () -> Void)?

    /// Told by the main actor when System Settings starts or ends: the next check comes at once and
    /// the pace follows.
    func setSettingsOpen(_ open: Bool) {
        let changed = state.withLockUnchecked { state -> Bool in
            defer { state.settingsOpen = open }
            return state.settingsOpen != open
        }
        if changed { checkTrustSoon(reason: open ? "System Settings opened" : "System Settings closed") }
    }

    private func nextCheck() -> CFTimeInterval {
        let (open, trusted) = state.withLockUnchecked { ($0.settingsOpen, $0.trusted) }
        return TrustWatch.interval(settingsOpen: open, trusted: trusted, idle: UserActivity.idleSeconds)
    }

    /// The tap thread's run loop; starts the thread on first use (waits a few milliseconds, once).
    @MainActor
    func runLoop() -> CFRunLoop {
        if let loop = state.withLockUnchecked({ $0.loop }) { return loop }
        let ready = DispatchSemaphore(value: 0)
        let thread = Thread { [self] in run(ready: ready) }
        thread.name = "CenterFrame event taps"
        thread.qualityOfService = .userInteractive
        thread.start()
        ready.wait()
        return state.withLockUnchecked { $0.loop }!
    }

    private func run(ready: DispatchSemaphore) {
        let loop = CFRunLoopGetCurrent()!
        // The trust watch also keeps the run loop alive while no tap is in it.
        // Repeating only on paper: every check sets when the next one comes (`TrustWatch`).
        let timer = CFRunLoopTimerCreateWithHandler(nil, CFAbsoluteTimeGetCurrent() + 1,
                                                    TrustWatch.longest, 0, 0) { [self] _ in checkTrust(reason: nil) }!
        CFRunLoopAddTimer(loop, timer, .commonModes)
        state.withLockUnchecked { $0.loop = loop; $0.timer = timer; $0.stopping = false }
        Log.app.notice("event tap thread started")
        ready.signal()
        while true {
            let result = CFRunLoopRunInMode(.defaultMode, 3600, false)
            if state.withLockUnchecked({ $0.stopping }) || result == .finished { break }
        }
        state.withLockUnchecked { $0.loop = nil; $0.timer = nil }
        Log.app.notice("event tap thread ended")
    }

    /// A tap went onto this thread: the trust watch covers it.
    func register(_ tap: EventTap) {
        state.withLockUnchecked { state in
            if !state.taps.contains(where: { $0 === tap }) { state.taps.append(tap) }
        }
    }

    /// Asks for the permission on the tap thread now, e.g. on the (undocumented) notice that the
    /// Accessibility list changed. A hint only: the answer of `AXIsProcessTrusted` decides.
    func checkTrustSoon(reason: String) {
        guard let loop = state.withLockUnchecked({ $0.loop }) else { return }
        CFRunLoopPerformBlock(loop, CFRunLoopMode.commonModes.rawValue) { [self] in checkTrust(reason: reason) }
        CFRunLoopWakeUp(loop)
    }

    /// On the tap thread.
    private func checkTrust(reason: String?) {
        defer {
            if let timer = state.withLockUnchecked({ $0.timer }) {
                let wait = nextCheck()
                CFRunLoopTimerSetTolerance(timer, wait / 10)
                CFRunLoopTimerSetNextFireDate(timer, CFAbsoluteTimeGetCurrent() + wait)
            }
        }
        let trusted = AXIsProcessTrusted()
        let (running, changed) = state.withLockUnchecked { state -> ([EventTap], Bool) in
            defer { state.trusted = trusted }
            return (state.taps.filter(\.isRunning), state.trusted != trusted)
        }
        if !trusted, !running.isEmpty {
            Log.app.notice("accessibility gone while the \(running.map(\.name).joined(separator: " and "), privacy: .public) tap ran (\(reason ?? "timed check", privacy: .public)): stopping the taps at once")
            for tap in running { tap.stop(reason: "accessibility gone") }
        }
        guard changed else { return }
        Log.app.notice("accessibility \(trusted ? "back" : "gone", privacy: .public) (seen on the tap thread, \(reason ?? "timed check", privacy: .public))")
        DispatchQueue.main.async { [self] in
            MainActor.assumeIsolated { onTrustChanged?() }
        }
    }

    /// Quitting: the taps are stopped first; then the thread ends.
    func stop() {
        guard let (loop, timer) = state.withLockUnchecked({ state -> (CFRunLoop, CFRunLoopTimer?)? in
            guard let loop = state.loop else { return nil }
            state.stopping = true
            return (loop, state.timer)
        }) else { return }
        if let timer { CFRunLoopTimerInvalidate(timer) }
        CFRunLoopStop(loop)
        CFRunLoopWakeUp(loop)
    }
}
