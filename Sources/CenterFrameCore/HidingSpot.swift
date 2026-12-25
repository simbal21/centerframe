/// Where a window behind a tab waits out of sight (SPEC §9): the bottom-right corner of its
/// display, and when that is allowed. Pure geometry; the app moves the windows.
public enum HidingSpot {
    /// How far macOS may lift a window parked in the corner. Measured on the maintainer's Mac (2026-10-28,
    /// a titled window pushed to the corner by Accessibility): macOS always keeps a 1 pt wide
    /// column of it on screen, lifted about 107 to 127 pt (it moved a 691 × 518 window from y 1116
    /// to 1010, Finder's to 990), however far down it was asked to go; pushed fully past the edge
    /// it brings back 40 pt instead. Generous here for other macOS versions and taller title bars.
    static let cornerLift: Double = 400

    /// How far beyond the outer edge the space must be free of other displays for tabs and hiding
    /// (a tab slides out there when it tucks away, and a window must never show up on a neighbour).
    static let beyondEdge: Double = 2000

    /// Where a window waits: past the right edge AND below the display, so only a 1 pt column
    /// touches it (macOS keeps up to ~40 pt of a window on screen when it is only pushed
    /// sideways). Always the bottom-right corner, whatever the shelf's side: macOS lets a window
    /// go much further past the right edge than past the left one.
    ///
    /// At its real size (`parkingSize`), never shrunk (MACOS.md fact 69; maintainer, 2026-11-06: "better
    /// if they are kept at the size they are, otherwise it looks laggy in Mission Control"): apps remember the frame a window last had and open new windows at it,
    /// and Mission Control shows every window at its current size.
    public static func cornerFrame(display: ScreenRect, size: ScreenSize) -> ScreenRect {
        ScreenRect(x: display.maxX - 1, y: display.maxY - 1, width: size.width, height: size.height).alignedToPoints()
    }

    /// The size a window waits at: the size it comes out at (its card), so the way back is only a
    /// move. Never larger than its display, so the corner kept free (`cornerIsFree`) holds it whole.
    public static func parkingSize(_ size: ScreenSize, display: ScreenRect) -> ScreenSize {
        ScreenSize(width: max(1, min(size.width, display.width)), height: max(1, min(size.height, display.height)))
    }

    /// Whether `frame` is a window parked in `display`'s corner: its left edge at the corner
    /// column, its top at the bottom edge or lifted by macOS. Any size.
    public static func isInCorner(_ frame: ScreenRect, display: ScreenRect) -> Bool {
        abs(frame.minX - (display.maxX - 1)) <= 3
            && frame.minY >= display.maxY - cornerLift && frame.minY <= display.maxY + 1
    }

    /// Whether `frame` is exactly a parking spot of `display` (`cornerFrame`'s origin): a target
    /// that goes out of sight, never a visible one beside the display (a monitor right of it).
    public static func isCornerSpot(_ frame: ScreenRect, display: ScreenRect) -> Bool {
        abs(frame.minX - (display.maxX - 1)) < 0.5 && abs(frame.minY - (display.maxY - 1)) < 0.5
    }

    /// Whether `frame` waits in the corner `asked` (a `cornerFrame` of `display`) as asked: it
    /// never matches the asked frame exactly (macOS lifted it), so only its place in the corner and
    /// its size count, and per axis larger than asked counts too (its app's minimum: asking again
    /// would change nothing), but never larger than the display (`parkingSize`: the corner is kept
    /// free for that much). Smaller (parked shrunk by an older build) does not.
    public static func isParked(_ frame: ScreenRect, asked: ScreenRect, display: ScreenRect) -> Bool {
        isInCorner(frame, display: display) && frame.width >= asked.width - 1 && frame.height >= asked.height - 1
            && frame.width <= display.width + 1 && frame.height <= display.height + 1
    }

    /// Whether the corner below and right of `display` is free of other displays, for a window of
    /// `size` (nil: any window parked from this display, at most as large as the display,
    /// `parkingSize`). Checked generously (lifted by macOS up to 130 pt, at least 3000 × 2000 pt),
    /// since a display there would show the "hidden" window, which waits there at its real size.
    static func cornerIsFree(display: ScreenRect, otherDisplays: [ScreenRect], size: ScreenSize? = nil) -> Bool {
        let window = size ?? display.size
        let corner = ScreenRect(x: display.maxX - 1, y: display.maxY - 130,
                                width: max(3000, window.width + 1), height: max(2000, window.height + 130))
        return isFree(corner, otherDisplays: otherDisplays)
    }

    /// Whether windows of the strip `strip` on side `side` of `display` may go behind tabs: the
    /// space beyond the outer edge (along the strip) and the bottom-right corner are both free of
    /// other displays. Where not, windows stay on screen (a MacBook with a monitor beside it).
    public static func canHide(strip: ScreenRect, side: ShelfSide, display: ScreenRect, otherDisplays: [ScreenRect]) -> Bool {
        let beyond = ScreenRect(x: side == .left ? display.minX - beyondEdge : display.maxX, y: strip.minY,
                                width: beyondEdge, height: strip.height)
        return isFree(beyond, otherDisplays: otherDisplays) && cornerIsFree(display: display, otherDisplays: otherDisplays)
    }

    /// Hidden windows coming back together from one lane would all land on the same spot beside
    /// it (they come out there): each one `step` (a title bar) lower than the one before, in the
    /// given order (MACOS.md fact 74). The cards themselves stay as they are.
    public static func staggered(_ cards: [ScreenRect], step: Double) -> [ScreenRect] {
        cards.enumerated().map { index, card in
            ScreenRect(x: card.minX, y: card.minY + Double(index) * step, width: card.width, height: card.height)
        }
    }

    private static func isFree(_ area: ScreenRect, otherDisplays: [ScreenRect]) -> Bool {
        !otherDisplays.contains { other in
            area.overlaps(other)
        }
    }
}
