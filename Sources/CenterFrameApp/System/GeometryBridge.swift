import AppKit
import CenterFrameCore

// Conversions between the Core's geometry types and CoreGraphics.
// Living in an AppKit-importing file also proves the Core names don't clash with MacTypes.

extension ScreenRect {
    init(_ rect: CGRect) {
        self.init(x: rect.origin.x, y: rect.origin.y, width: rect.size.width, height: rect.size.height)
    }

    var cgRect: CGRect {
        CGRect(x: minX, y: minY, width: width, height: height)
    }
}

extension ScreenPoint {
    init(_ point: CGPoint) {
        self.init(x: point.x, y: point.y)
    }

    var cgPoint: CGPoint {
        CGPoint(x: x, y: y)
    }
}

/// The screens as AppKit has them right now. AppKit counts from the bottom-left corner of the
/// primary screen, the Core and the window server from its top-left corner (MACOS.md fact 60).
enum Screens {
    /// The primary screen's height right now. For geometry taken from `AppModel.displays`, use
    /// `AppModel.primaryHeight` (the same snapshot) instead.
    static var primaryHeight: Double { Double(NSScreen.screens.first?.frame.height ?? 0) }

    /// The screens AppKit has right now, whole (menu bar and Dock included), top-left based.
    static var frames: [ScreenRect] {
        NSScreen.screens.map { Coordinates.flipped(ScreenRect($0.frame), primaryHeight: primaryHeight) }
    }

    /// The usable areas of the screens AppKit has right now, top-left based (a display can still
    /// be listed by the window server after it went away or fell asleep).
    static var visibleFrames: [ScreenRect] {
        NSScreen.screens.map { Coordinates.flipped(ScreenRect($0.visibleFrame), primaryHeight: primaryHeight) }
    }
}

/// The mouse in global top-left coordinates (the one place it is converted).
@MainActor
enum MouseLocation {
    static var topLeft: ScreenPoint {
        Coordinates.flipped(ScreenPoint(NSEvent.mouseLocation), primaryHeight: Screens.primaryHeight)
    }
}
