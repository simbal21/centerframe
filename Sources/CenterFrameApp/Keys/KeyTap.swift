import AppKit
import CenterFrameCore
import os

/// Catches F3 before macOS does. On Apple keyboards the F3 key is the Mission Control key
/// (key code 160) unless "Use F1, F2 … as standard function keys" is on, and macOS handles it
/// before any registered hotkey can see it (MACOS.md fact 34). A keyboard event tap sees it first
/// and can swallow it. It serves F3, ⇧F3 and ⌃⇧F3 (macOS 15+ refuses ⇧F3 as a hotkey, fact 37).
///
/// The tap needs only the Accessibility permission CenterFrame already has. It lets every key
/// except the shortcuts in `bindings` through untouched, and those only when CenterFrame acts on
/// them; a swallowed key-down always takes its key-up with it.
///
/// The tap runs on its own thread (fact 161) and decides there, from what the main actor
/// published (`publish`, `DetentTap.publish`) and window-server queries; the action runs on the
/// main actor afterwards.
@MainActor
final class KeyTap {
    static let shared = KeyTap()

    /// Everything the tap thread reads or keeps, behind one lock.
    private struct Shared {
        var bindings: [Shortcut: HotKeyAction] = [:]
        var context = KeyTapContext()
        var swallowed = SwallowedKeys()
        /// ⌘-Tab, for the tabs of an app the user switched to (`TabFromAnywhere`).
        var switcher = AppSwitcherWatch()
        /// ⌘W and ⌘M: macOS may bring the next app forward after them (`TabFromAnywhere`).
        var windowKeys = WindowKeyWatch()
    }

    /// When ⌘ was let go after the user's last ⌘-Tab (system uptime), for the main actor.
    nonisolated static var switcherEndedAt: Double? { state.withLock { $0.switcher.endedAt } }
    /// When ⌘W or ⌘M was pressed last (system uptime), for the main actor.
    nonisolated static var closeKeyAt: Double? { state.withLock { $0.windowKeys.at } }

    private nonisolated static let state = OSAllocatedUnfairLock<Shared>(initialState: Shared())
    private nonisolated static let ownPID = ProcessInfo.processInfo.processIdentifier

    /// The shortcuts this tap decides (the F3 combinations, see `WindowCommands.applyBindings`).
    /// The Mission Control key code counts as F3.
    var bindings: [Shortcut: HotKeyAction] = [:] {
        didSet { let bindings = bindings; Self.state.withLock { $0.bindings = bindings } }
    }
    /// Runs a shortcut the tap took (on the main actor, after the tap returned).
    var onHotKey: ((HotKeyAction) -> Void)?
    /// F3 during a window move: the zone's size on drop.
    var onDragF3: (() -> Void)?

    private lazy var tap = EventTap(name: "key", log: Log.keys, events: [.keyDown, .keyUp, .flagsChanged], handler: Self.handle,
                                    onDisabled: { Self.state.withLock { $0.swallowed.forget() } })

    /// Returns false if macOS refused the tap (then the Carbon hotkeys remain the fallback).
    @discardableResult
    func start() -> Bool { tap.start() }
    var isRunning: Bool { tap.isRunning }
    func ensureEnabled() { tap.ensureEnabled() }
    /// Removes the tap, e.g. after the Accessibility permission was taken away.
    func stop() { tap.stop(reason: "stopped") }

    /// The app state the decision needs; the app delegate calls this whenever the model changed.
    func publish(_ context: KeyTapContext) {
        Self.state.withLock { $0.context = context }
    }

    private func perform(_ decision: KeyTapDecision) {
        switch decision {
        case .pass: break
        case .dragFill: onDragF3?()
        case let .run(action): onHotKey?(action)
        }
    }

    /// On the tap thread, for every key-down, key-up and modifier change.
    private nonisolated static func handle(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        let code = event.getIntegerValueField(.keyboardEventKeycode)
        // ⌘-Tab is only watched (the app switcher is macOS'): Tab with ⌘ held, then ⌘ let go.
        let command = event.flags.contains(.maskCommand)
        if type == .flagsChanged {
            let now = ProcessInfo.processInfo.systemUptime
            state.withLock { $0.switcher.modifiersChanged(command: command, now: now) }
            return Unmanaged.passUnretained(event)
        }
        if type == .keyDown {
            let now = ProcessInfo.processInfo.systemUptime
            state.withLock {
                $0.switcher.keyDown(code: code, command: command)
                $0.windowKeys.keyDown(code: code, command: command, now: now)
            }
        }
        if type == .keyUp {
            // Swallow the key-up exactly when its key-down was swallowed, whatever the modifiers now.
            let ours = state.withLock { $0.swallowed.released(code) }
            return ours ? nil : Unmanaged.passUnretained(event)
        }
        guard type == .keyDown else { return Unmanaged.passUnretained(event) }
        // A held key repeats: keep whatever the first press decided.
        if event.getIntegerValueField(.keyboardEventAutorepeat) != 0 {
            return state.withLock { $0.swallowed.repeats(code) } ? nil : Unmanaged.passUnretained(event)
        }
        let shortcut = Shortcut(keyCode: Int(code), modifiers: ShortcutModifiers(event.flags))
        let (action, context) = state.withLock { ($0.bindings[shortcut], $0.context) }
        // Not one of ours (⌘F3 …): make sure its key-up passes too.
        guard let action else {
            state.withLock { $0.swallowed.pressed(code, swallowed: false) }
            return Unmanaged.passUnretained(event)
        }
        let drag = DetentTap.current
        let decision = KeyTapDecision.decide(
            action, context: context,
            dragTakesF3: drag.snapshot.takesF3(at: ScreenPoint(event.location), pressedAt: drag.pressedAt),
            missionControlShowing: { MissionControl.isShowing() },
            frontAppOwnsTop: { frontAppOwnsTopWindow(context) })
        state.withLock { $0.swallowed.pressed(code, swallowed: decision.swallows) }
        Log.keys.debug("hotkey \(String(describing: action), privacy: .public) key code \(code, privacy: .public) taken \(decision.swallows, privacy: .public)")
        if decision.swallows {
            DispatchQueue.main.async { MainActor.assumeIsolated { KeyTap.shared.perform(decision) } }
        }
        return decision.swallows ? nil : Unmanaged.passUnretained(event)
    }

    /// Whether the front app owns the topmost normal window and it is not full screen (window
    /// server only, fast enough for the key tap; Core `KeyTarget`). Otherwise F3 stays the Mission
    /// Control key: on the bare desktop, and on a full-screen Space. The front app and the screens
    /// are what the main actor published; AppKit is never asked off the main thread.
    private nonisolated static func frontAppOwnsTopWindow(_ context: KeyTapContext) -> Bool {
        let top = WindowServer.topNormalWindow()
        return KeyTarget.frontAppOwnsMovableTop(frontPID: context.frontPID, ownPID: ownPID,
                                                top: top.map { ($0.pid, $0.frame) }, screens: context.screens)
    }
}
