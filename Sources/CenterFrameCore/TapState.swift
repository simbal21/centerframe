/// What the event taps decide on their own thread (MACOS.md fact 161). The taps never wait for the
/// main thread: the app publishes these plain values from the main actor whenever they change, and
/// the tap callbacks decide from the latest copy with the pure functions below.

/// The drag as the sticky-edge detent and F3-during-a-drag need it (SPEC §4): published by the
/// drag controller when its gesture changes.
public struct DragSnapshot: Equatable, Sendable {
    public enum Gesture: Equatable, Sendable {
        case moving(start: ScreenRect)
        case resizing(start: ScreenRect)
    }

    /// A window move or resize under way, with the window's frame when it began.
    public var gesture: Gesture?
    /// The button is down on a window the drag found (the detent acts only then).
    public var tracking: Bool
    /// Where the mouse went down.
    public var down: ScreenPoint
    /// All connected displays.
    public var displays: [DisplayInfo]
    /// The zones of each display (by identity key) F3 acts on: managed, not tabs only, with a valid
    /// layout. Displays missing here are left alone.
    public var zones: [String: [Zone]]
    /// The lines the detent holds edges on, where they differ from the zones' (a shelf beside its
    /// tab lane).
    public var lines: [String: [Zone]]
    /// macOS' own edge tiling is on: CenterFrame steps aside at the very screen edge.
    public var edgeTilingIsOn: Bool

    public init(gesture: Gesture? = nil, tracking: Bool = false, down: ScreenPoint = ScreenPoint(x: 0, y: 0),
                displays: [DisplayInfo] = [], zones: [String: [Zone]] = [:],
                lines: [String: [Zone]] = [:], edgeTilingIsOn: Bool = false) {
        self.gesture = gesture
        self.tracking = tracking
        self.down = down
        self.displays = displays
        self.zones = zones
        self.lines = lines
        self.edgeTilingIsOn = edgeTilingIsOn
    }

    public static let idle = DragSnapshot()

    /// Sticky edges (SPEC §4): the drag position the app should see, so that a dragged edge near a
    /// zone line sits on it; nil leaves the event alone. ⌘ turns it off for moves and resizes; ⌥
    /// too for moves (⌥ while resizing is macOS' own resize-both-sides and keeps the detent).
    ///
    /// `pressedAt`: where the tap saw the mouse go down last (nil: unknown). A snapshot from
    /// another press (the main actor a gesture behind) is left alone; the drag controller takes
    /// its mouse-down point from the same event location, so the two match exactly.
    public func detent(cursor: ScreenPoint, command: Bool, option: Bool,
                       pressedAt: ScreenPoint? = nil) -> (point: ScreenPoint, isMove: Bool)? {
        guard tracking, let gesture, !command, isFor(pressedAt) else { return nil }
        let isMove: Bool
        let start: ScreenRect
        switch gesture {
        case let .moving(frame): isMove = true; start = frame
        case let .resizing(frame): isMove = false; start = frame
        }
        if isMove, option { return nil }
        guard let display = Displays.display(at: cursor, in: displays),
              let zones = lines[display.identity.key] ?? zones[display.identity.key] else { return nil }
        // At the very screen edge with macOS' edge tiling on, CenterFrame steps aside, as the
        // lines do (SPEC §4).
        if isMove, macOSTiles(at: cursor, on: display) { return nil }
        let edges: Snapping.DragEdges = isMove ? [] : Snapping.resizeEdges(down: down, start: start)
        let point = Snapping.detent(cursor: cursor, down: down, start: start, edges: edges, isMove: isMove, zones: zones)
        return (point, isMove)
    }

    /// F3 during a window move over a zone of a managed monitor: the window takes the whole zone
    /// on drop, and the key is CenterFrame's.
    public func takesF3(at cursor: ScreenPoint, pressedAt: ScreenPoint? = nil) -> Bool {
        guard case .moving = gesture, isFor(pressedAt), let display = Displays.display(at: cursor, in: displays),
              let zones = zones[display.identity.key] else { return false }
        return Snapping.zone(at: cursor, in: zones) != nil
    }

    /// Whether this snapshot belongs to the press the tap saw last.
    public func isFor(_ pressedAt: ScreenPoint?) -> Bool {
        pressedAt.map { $0 == down } ?? true
    }

    private func macOSTiles(at cursor: ScreenPoint, on display: DisplayInfo) -> Bool {
        edgeTilingIsOn && EdgeTiling.isAtScreenEdge(
            cursor, of: display.frame, neighbours: displays.filter { $0.identity != display.identity }.map(\.frame))
    }
}

/// The app state the key tap's decision needs (SPEC §5): published by the main actor whenever the
/// model changes.
public struct KeyTapContext: Equatable, Sendable {
    public var trusted: Bool
    public var pausedForSetup: Bool
    public var hasFrameDisplay: Bool
    public var hasActiveDisplay: Bool
    public var canToggleFocusMode: Bool
    /// The screens, whole, top-left based (a full-screen window covers one).
    public var screens: [ScreenRect]
    /// The frontmost app, as the main actor last heard (`didActivateApplication`).
    public var frontPID: Int32?

    public init(trusted: Bool = false, pausedForSetup: Bool = false, hasFrameDisplay: Bool = false,
                hasActiveDisplay: Bool = false, canToggleFocusMode: Bool = false, screens: [ScreenRect] = [],
                frontPID: Int32? = nil) {
        self.trusted = trusted
        self.pausedForSetup = pausedForSetup
        self.hasFrameDisplay = hasFrameDisplay
        self.hasActiveDisplay = hasActiveDisplay
        self.canToggleFocusMode = canToggleFocusMode
        self.screens = screens
        self.frontPID = frontPID
    }
}

/// What the key tap does with a press of one of its shortcuts.
public enum KeyTapDecision: Equatable, Sendable {
    /// Not CenterFrame's now: the key stays macOS' (Mission Control).
    case pass
    /// F3 during a window move: the zone's size on drop.
    case dragFill
    /// Swallow the key and run the action on the main actor.
    case run(HotKeyAction)

    public var swallows: Bool { self != .pass }

    /// F3 is taken only when CenterFrame can do something; otherwise it stays Mission Control's
    /// (SPEC §5). The window-server questions are closures, asked only when needed and in this
    /// order (Mission Control keeps a baseline, fact 23).
    public static func decide(_ action: HotKeyAction, context: KeyTapContext, dragTakesF3: Bool,
                              missionControlShowing: () -> Bool, frontAppOwnsTop: () -> Bool) -> KeyTapDecision {
        // During a window drag F3 means "the zone's size on drop".
        if action == .frameToggle, dragTakesF3 { return .dragFill }
        guard context.trusted, !context.pausedForSetup else { return .pass }
        // Mission Control open: the key belongs to it (to close it), whatever is behind.
        if missionControlShowing() { return .pass }
        switch action {
        case .frameToggle:
            // F3 needs a frame somewhere; the MacBook without one has none.
            guard context.hasFrameDisplay, frontAppOwnsTop() else { return .pass }
        case .toShelf:
            guard context.hasActiveDisplay, frontAppOwnsTop() else { return .pass }
        case .focusMode:
            // Nothing to tuck away (the MacBook alone has no shelves): the key stays macOS'.
            guard context.canToggleFocusMode else { return .pass }
        case .leftHalf, .rightHalf, .topHalf, .bottomHalf, .almostMaximize, .bringAllBack:
            break   // Carbon hotkeys; never through the tap
        }
        return .run(action)
    }
}

/// The key codes whose key-down the key tap swallowed: their key-up is swallowed too, so macOS
/// never sees half a key press (fact 35); a held key's repeats follow the first press.
public struct SwallowedKeys: Equatable, Sendable {
    private var codes: Set<Int64> = []

    public init() {}

    /// A first key-down was decided: remember it, or make sure its key-up passes.
    public mutating func pressed(_ code: Int64, swallowed: Bool) {
        if swallowed { codes.insert(code) } else { codes.remove(code) }
    }

    /// A repeat of a held key: whatever the first press decided.
    public func repeats(_ code: Int64) -> Bool { codes.contains(code) }

    /// A key-up: swallowed exactly when its key-down was, whatever the modifiers now.
    public mutating func released(_ code: Int64) -> Bool { codes.remove(code) != nil }

    /// The tap was switched off or stopped: key-ups may have slipped past meanwhile.
    public mutating func forget() { codes.removeAll() }
}
