import CoreGraphics
import CenterFrameCore

/// Where a monitor's strips hold windows and where tabs (SPEC §6), as the layout sees it
/// (`ShelfStrip.layout`): asked for the drop, the lines and the containment.
extension ShelfController {
    /// Whether the outer edge of `key`'s strip is kept free for tabs. Not in focus mode or on the
    /// MacBook alone (all tabs), nor where windows can't hide (no tabs).
    private func keepsLane(_ key: ShelfKey, strip: ScreenRect, on display: DisplayInfo) -> Bool {
        canHide(strip: strip, side: key.side, on: display) && !isFocusMode && !model.isTabsOnly(display)
    }

    /// Where the shelf windows of `key` stand: its strip beside the tab lane, the whole strip where
    /// no lane is kept free; nil without a strip, or when beside the lane is no room for windows.
    func shelfArea(of key: ShelfKey) -> ScreenRect? {
        guard let zone = zone(for: key), let display = display(withKey: key.display) else { return nil }
        guard keepsLane(key, strip: zone.rect, on: display) else { return zone.rect }
        return TabLane.shelfArea(strip: zone.rect, side: key.side, display: display.visibleFrame)
    }

    /// The sides of a monitor that take a window into a tab: each shows a drop box while a window
    /// is moved there.
    func dropBoxSides(on display: DisplayInfo) -> [ShelfSide] {
        ShelfSide.allCases.filter { side in
            let key = ShelfKey(display: display.identity.key, side: side)
            guard model.isManaged(display), let zone = zone(for: key) else { return false }
            return keepsLane(key, strip: zone.rect, on: display)
        }
    }

    /// The zones as the lines show them: a side zone is outlined where its windows will stand.
    /// A side with room for tabs only has no outline (its drop box says it).
    func outlined(_ zones: [Zone], on display: DisplayInfo) -> [Zone] {
        zones.compactMap { zone in
            guard let side = ShelfSide(zone: zone.id),
                  keepsLane(ShelfKey(display: display.identity.key, side: side), strip: zone.rect, on: display) else { return zone }
            return TabLane.shelfArea(strip: zone.rect, side: side, display: display.visibleFrame).map { Zone(id: zone.id, rect: $0) }
        }
    }

    /// A size given by hand to a shelf window, its height held to the shelf's (a taller one would
    /// only be shrunk again by the next layout).
    func shelfSize(_ size: ScreenSize, on key: ShelfKey) -> ScreenSize {
        guard let area = shelfArea(of: key) else { return size }
        return ScreenSize(width: size.width, height: min(size.height, area.height))
    }
}
