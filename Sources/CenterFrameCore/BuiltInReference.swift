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

    public init(visibleSize: ScreenSize, displaySize: ScreenSize) {
        self.visibleSize = visibleSize
        self.displaySize = displaySize
    }

    /// Captures the reference from the current built-in display.
    public init?(builtIn display: DisplayInfo) {
        guard display.isBuiltIn, !display.frame.isEmpty else { return nil }
        let size = ScreenSize(width: display.frame.width, height: display.frame.height - display.menuBarInset)
        self.init(visibleSize: size, displaySize: display.frame.size)
    }

    /// True if the built-in display's scaling changed since this reference was captured.
    /// Menu bar and Dock changes do not count.
    public func needsUpdate(from display: DisplayInfo) -> Bool {
        display.isBuiltIn && display.frame.size != displaySize
    }

    private enum CodingKeys: String, CodingKey { case visibleSize, displaySize }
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

    public var reference: BuiltInReference {
        let s = specs
        return BuiltInReference(visibleSize: ScreenSize(width: s.points.width, height: s.points.height - s.menuBar),
                                displaySize: s.points)
    }
}
