import CoreGraphics
import CenterFrameCore

/// The tab band of a monitor's strips and the parts left for shelf windows (SPEC §6), as the
/// layout sees them (`ShelfStrip.layout`): asked for the drop, the overlay and the containment.
extension ShelfController {
    /// The tab band of `key`'s strip now; nil where the strip has none (focus mode, the MacBook
    /// alone, nowhere to hide: the whole strip is one part or all tabs).
    func band(of key: ShelfKey) -> ScreenRect? {
        guard let zone = zone(for: key), let display = display(withKey: key.display),
              canHide(strip: zone.rect, side: key.side, on: display),
              !(isFocusMode || model.isTabsOnly(display)) else { return nil }
        return TabLane.tabBand(strip: zone.rect, allBehindTabs: false)
    }

    /// The bands of both sides of a display, for the drag overlay.
    func bands(on display: DisplayInfo) -> [ShelfSide: ScreenRect] {
        var result: [ShelfSide: ScreenRect] = [:]
        for side in ShelfSide.allCases {
            if let band = band(of: ShelfKey(display: display.identity.key, side: side)) { result[side] = band }
        }
        return result
    }

    /// A size given by hand to a window at `frame`, its height held to its part of the strip
    /// (a hand size taller than the part would only be shrunk again by the next layout).
    func shelfSize(_ size: ScreenSize, at frame: ScreenRect, on key: ShelfKey) -> ScreenSize {
        guard let part = shelfPart(of: frame, on: key) else { return size }
        return ScreenSize(width: size.width, height: min(size.height, part.height))
    }

    /// The part of `key`'s strip a window at `frame` belongs to: the one nearest its middle; the
    /// whole strip where there is no band (nil: no strip, or no part is left for windows).
    func shelfPart(of frame: ScreenRect, on key: ShelfKey) -> ScreenRect? {
        guard let zone = zone(for: key) else { return nil }
        guard let band = band(of: key) else { return zone.rect }
        return TabLane.part(of: frame, in: TabLane.shelfParts(strip: zone.rect, band: band))
    }
}
