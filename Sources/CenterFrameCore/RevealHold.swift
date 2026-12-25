/// When a window that came out of its tab (a "revealed" window) goes back (SPEC §7): when the
/// mouse has been outside tab + window + `margin` for `delay`. Pure decisions; the app reads the
/// mouse, the buttons and the window server and asks these.
public enum RevealHold {
    /// Margin around the tab and the window inside which the mouse still holds it out (room to
    /// grab an edge and resize).
    public static let margin: Double = 32
    /// How long the mouse must stay away before the window goes back.
    public static let delay: Double = 0.35
    /// How long the mouse rests on a tab before its window comes out (like the Dock: a pass
    /// over it does nothing).
    public static let hoverDwell: Double = 0.18

    /// Whether the revealed window stays out right now. Any one reason is enough: the mouse is
    /// near the tab or window (`margin`), a button is down (a resize or drag is on), the mouse is
    /// over another window of the same app (a dropdown, popover, sheet) or a menu of that app is open.
    public static func keepRevealed(mouse: ScreenPoint, tab: ScreenRect, window: ScreenRect,
                                    buttonDown: Bool, overSameAppWindow: Bool, menuOpen: Bool,
                                    margin: Double = RevealHold.margin) -> Bool {
        if buttonDown || overSameAppWindow || menuOpen { return true }
        return tab.union(window).insetBy(dx: -margin, dy: -margin).contains(mouse)
    }

    /// Whether another window of the revealed window's app, under the mouse, holds the reveal: a
    /// popover, dropdown or menu (any layer but 0), or an ordinary window that overlaps the
    /// revealed one (a sheet). Other ordinary windows of the app do not: they would pin the reveal
    /// open for as long as the mouse rests on them.
    public static func sameAppWindowHolds(layer: Int, frame: ScreenRect, revealed: ScreenRect, mouse: ScreenPoint) -> Bool {
        guard frame.contains(mouse) else { return false }
        if layer != 0 { return true }
        return frame.overlaps(revealed)
    }
}
