/// Whether a window can be seen, and the last word before a window is put somewhere it should be
/// seen (a shelf place, a window out of its tab, a tab torn out, a window coming back): the place
/// must lie on a screen that exists now. A display can still be listed after it went away, or be
/// asleep, so a place on no current screen goes to the nearest real one instead. Pure.
public enum ScreenGuard {
    /// At least this much of a window (both ways) must be on some screen to count as seen.
    static let minimumVisible: Double = 50

    /// Whether some screen shows at least `minimumVisible` × `minimumVisible` of `rect`.
    static func isSeen(_ rect: ScreenRect, screens: [ScreenRect]) -> Bool {
        screens.contains { screen in
            guard let part = rect.intersection(screen) else { return false }
            return part.width >= minimumVisible && part.height >= minimumVisible
        }
    }

    /// Whether a window is out of sight: no display shows enough of it (a window in its hiding
    /// spot, or one an app left off screen).
    public static func isOutOfSight(_ rect: ScreenRect, displays: [ScreenRect]) -> Bool {
        !isSeen(rect, screens: displays)
    }

    /// `screens`: the usable areas of the screens there are now (top-left coordinates).
    public static func visiblePlace(for rect: ScreenRect, screens: [ScreenRect]) -> ScreenRect {
        guard !screens.isEmpty, !isSeen(rect, screens: screens) else { return rect }
        // The nearest screen by centre distance; the window kept whole inside it where it fits.
        let nearest = screens.min { distance(rect, $0) < distance(rect, $1) }!
        return rect.movedInside(nearest)
    }

    static func distance(_ a: ScreenRect, _ b: ScreenRect) -> Double {
        let dx = a.midX - b.midX, dy = a.midY - b.midY
        return (dx * dx + dy * dy).squareRoot()
    }
}
