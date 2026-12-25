/// Conversion between the two global coordinate systems macOS uses.
///
/// - AppKit (`NSScreen.frame`, `NSEvent.mouseLocation`): origin at the bottom-left of the
///   primary display (the one with the menu bar), y grows upwards.
/// - Accessibility and CoreGraphics (`AXPosition`, `CGDisplayBounds`, `CGEvent.location`):
///   origin at the top-left of the primary display, y grows downwards.
///
/// The Core works exclusively in the **top-left (Accessibility) space**, because that is what
/// window frames are read and written in. The app converts AppKit values once, at the boundary,
/// with `flipped`. For the cursor, prefer `CGEvent.location`, which is already top-left;
/// converting `NSEvent.mouseLocation` maps the very bottom pixel row to `y == primaryHeight`.
/// Displays above or left of the primary display get negative coordinates
/// in both systems; that is expected.
public enum Coordinates {
    /// The one conversion: flips a rectangle between AppKit (bottom-left) and Accessibility
    /// (top-left) space. The flip is its own inverse, so it serves both directions.
    /// `primaryHeight` is the full height of the primary display (`NSScreen.screens[0].frame.height`).
    public static func flipped(_ rect: ScreenRect, primaryHeight: Double) -> ScreenRect {
        ScreenRect(x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    /// The same flip for a point (a point has no height).
    public static func flipped(_ point: ScreenPoint, primaryHeight: Double) -> ScreenPoint {
        ScreenPoint(x: point.x, y: primaryHeight - point.y)
    }

    /// A top-left rectangle relative to its display's top-left corner (ScreenCaptureKit's
    /// `sourceRect` is in the display's own points). An offset, not a flip.
    public static func local(_ rect: ScreenRect, in display: ScreenRect) -> ScreenRect {
        ScreenRect(x: rect.minX - display.minX, y: rect.minY - display.minY, width: rect.width, height: rect.height)
    }
}
