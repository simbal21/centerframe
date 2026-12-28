/// Measurements of the MacBook's built-in display, captured whenever it is connected so the frame
/// size is still known in clamshell mode.
///
/// The usable size is the display minus the menu bar, deliberately **not** minus the Dock: the
/// Dock moves between displays and auto-hides, and the frame size must not jump when it does.
public struct BuiltInReference: Equatable, Sendable, Codable {
    /// Display size minus the menu bar, in points, at the scaling active when captured.
    public var visibleSize: ScreenSize
    /// Full display size in points when captured. A different value means the scaling changed.
    public var displaySize: ScreenSize
    /// Points per millimetre of the MacBook's screen when captured; nil when unknown (a file from
    /// before 2026-12-28 until the next capture): the frame then takes the MacBook's size in points.
    public var pointsPerMillimetre: Double?

    public init(visibleSize: ScreenSize, displaySize: ScreenSize, pointsPerMillimetre: Double? = nil) {
        self.visibleSize = visibleSize
        self.displaySize = displaySize
        self.pointsPerMillimetre = pointsPerMillimetre
    }

    /// The size on `display`, in its points, that is as large on the desk as the MacBook's usable
    /// screen; the same number of points where either physical size is unknown.
    public func size(on display: DisplayInfo) -> ScreenSize {
        guard !display.isBuiltIn, let own = pointsPerMillimetre, own.isFinite, own > 0, let there = display.pointsPerMillimetre else { return visibleSize }
        let scale = there / own
        return ScreenSize(width: (visibleSize.width * scale).rounded(), height: (visibleSize.height * scale).rounded())
    }

    /// Captures the reference from the current built-in display.
    public init?(builtIn display: DisplayInfo) {
        guard display.isBuiltIn, !display.frame.isEmpty else { return nil }
        let size = ScreenSize(width: display.frame.width, height: display.frame.height - display.menuBarInset)
        self.init(visibleSize: size, displaySize: display.frame.size, pointsPerMillimetre: display.pointsPerMillimetre)
    }

    /// True if the built-in display's scaling changed since this reference was captured.
    /// Menu bar and Dock changes do not count. Also true while its physical size is still missing.
    public func needsUpdate(from display: DisplayInfo) -> Bool {
        display.isBuiltIn && (display.frame.size != displaySize || (pointsPerMillimetre == nil && display.pointsPerMillimetre != nil))
    }

    private enum CodingKeys: String, CodingKey { case visibleSize, displaySize, pointsPerMillimetre }
}

/// Default-scaling measurements of MacBook models, for setting CenterFrame up while the lid is
/// closed (no built-in display to measure). Approximate; a live measurement replaces them as
/// soon as the built-in display is connected.
public enum BuiltInPreset: String, Codable, Sendable, CaseIterable {
    case macBookPro14
    case macBookPro16

    /// Points at the default "looks like" scaling and the approximate menu bar height.
    private var specs: (points: ScreenSize, menuBar: Double) {
        switch self {
        case .macBookPro14: return (ScreenSize(width: 1512, height: 982), 37)
        case .macBookPro16: return (ScreenSize(width: 1728, height: 1117), 37)
        }
    }

    /// Both models: 254 pixels per inch, two pixels a point at the default scaling.
    private static let defaultPointsPerMillimetre: Double = 254 / 2 / 25.4

    public var reference: BuiltInReference {
        let s = specs
        return BuiltInReference(visibleSize: ScreenSize(width: s.points.width, height: s.points.height - s.menuBar),
                                displaySize: s.points,
                                pointsPerMillimetre: Self.defaultPointsPerMillimetre)
    }
}
