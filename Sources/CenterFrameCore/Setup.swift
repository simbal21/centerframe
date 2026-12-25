/// The setup assistant (SPEC §2): a few steps that get CenterFrame working, shown on first launch,
/// whenever the Accessibility access is missing or broken at launch, and from the menu. This is
/// the pure part: the steps, what the access looks like, and when a step may or does move on.
public enum SetupStep: Int, CaseIterable, Sendable {
    case welcome
    case access
    /// Which displays CenterFrame works on: a switch per display, external monitors on by default.
    case displays
    /// Frame and shelves: dragging, F3, ⇧F3, the halves, ⌘ and Esc.
    case basics
    /// Tabs: pointing and clicking, focus mode, the MacBook's drop box.
    case tabs
    /// Optional: Screen Recording for smooth animations. Never blocks "Continue".
    case animations
    case done
}

/// What a live Accessibility probe found: CenterFrame reads the windows of apps that show some.
public enum AccessProbe: Equatable, Sendable {
    /// At least one app answered with real windows (a role and a frame).
    case readable
    /// Apps with windows on screen answered with nothing usable (errors, or windows without
    /// role or frame): macOS says "trusted", but the permission doesn't work.
    case unreadable
    /// No app with a window on screen to ask.
    case nothingToRead
}

/// The state of the Accessibility permission as the assistant shows it.
public enum AccessState: Equatable, Sendable {
    /// Not allowed in System Settings.
    case notTrusted
    /// Allowed, but macOS hands out no windows (an outdated entry; switch it off and on).
    case trustedButBroken
    /// Allowed and working.
    case working
    /// Allowed; nothing to test it with right now. Counts as working.
    case trustedUntested

    public static func from(trusted: Bool, probe: AccessProbe) -> AccessState {
        guard trusted else { return .notTrusted }
        switch probe {
        case .readable: return .working
        case .unreadable: return .trustedButBroken
        case .nothingToRead: return .trustedUntested
        }
    }

    /// Whether CenterFrame can move windows with this.
    public var isUsable: Bool { self == .working || self == .trustedUntested }
}

/// Where the assistant is. Pure value type; the window shows it and feeds it the access state.
public struct SetupFlow: Equatable, Sendable {
    public private(set) var step: SetupStep
    /// Access was missing or broken at some point while the assistant was open.
    public private(set) var sawProblem = false

    public init(step: SetupStep = .welcome) {
        self.step = step
    }

    /// What happens at launch (SPEC §2).
    public enum AtLaunch: Equatable, Sendable {
        /// Open the assistant now, at this step (nil: `firstStep`).
        case open(SetupStep?)
        /// Setup was done before: check access five times, a second apart, and open the
        /// assistant at the permission step only if it is still missing or broken, because right
        /// after login the answer can be wrong for a moment, the missing grant too.
        case confirmAccessFirst
    }

    /// `forced`: asked for with `-CFShowSetup YES`.
    public static func atLaunch(forced: Bool, completed: Bool) -> AtLaunch {
        if forced { return .open(.welcome) }
        return completed ? .confirmAccessFirst : .open(nil)
    }

    /// How often and how far apart `confirmAccessFirst` looks.
    public static let launchChecks = 5
    public static let launchCheckInterval: Double = 1

    /// The step to open on: straight to the permission when only that is missing.
    public static func firstStep(completed: Bool, access: AccessState) -> SetupStep {
        completed && !access.isUsable ? .access : .welcome
    }

    /// Progress for the indicator, 0…1.
    public var progress: Double {
        Double(step.rawValue) / Double(SetupStep.allCases.count - 1)
    }

    public var isFirst: Bool { step == .welcome }
    public var isLast: Bool { step == .done }

    /// Whether "Next" is allowed: the permission step only once access is usable.
    public func canContinue(access: AccessState) -> Bool {
        switch step {
        case .access: return access.isUsable
        case .done: return false
        default: return true
        }
    }

    /// Whether the step moves on by itself: the permission step as soon as access really works.
    func advancesByItself(access: AccessState) -> Bool {
        step == .access && access == .working
    }

    /// Whether closing the window counts as setup done: access works, or a step after the
    /// permission was reached.
    public func closingCompletes(access: AccessState) -> Bool {
        access == .working || step.rawValue > SetupStep.access.rawValue
    }

    /// What the assistant does with a new access state (`react(to:)`).
    public enum Reaction: Equatable, Sendable {
        case none
        /// The permission step is solved: move on after a short pause on the green check.
        case advanceAfterPause
        /// The step changed now (access lost later: back to the permission step).
        case changed
    }

    /// Feeds a new access state, as it is polled. The permission step moves on by itself only
    /// after a problem was solved on it (MACOS.md fact 93): opened on purpose with working access,
    /// it stays, so its button can be used to switch a stuck permission off and on. On a later
    /// step, losing access goes back to it.
    public mutating func react(to access: AccessState) -> Reaction {
        if !access.isUsable { sawProblem = true }
        if advancesByItself(access: access) { return sawProblem ? .advanceAfterPause : .none }
        return step != .access && update(access: access) ? .changed : .none
    }

    /// One step on, if allowed. Returns whether it moved.
    @discardableResult
    public mutating func next(access: AccessState) -> Bool {
        guard canContinue(access: access), let next = SetupStep(rawValue: step.rawValue + 1) else { return false }
        step = next
        return true
    }

    /// One step back (never before the first).
    public mutating func back() {
        if let previous = SetupStep(rawValue: step.rawValue - 1) { step = previous }
    }

    /// Feeds a new access state: moves on when the step completes itself, and goes back to the
    /// permission step when access stops working later on. Returns whether the step changed.
    @discardableResult
    public mutating func update(access: AccessState) -> Bool {
        if advancesByItself(access: access) { return next(access: access) }
        if step.rawValue > SetupStep.access.rawValue, step != .done, !access.isUsable {
            step = .access
            return true
        }
        return false
    }
}
