/// The windows of a strip that wait behind tabs (SPEC §7): their tabs in the lane, where each
/// comes out, and the windows pinned out (`PinnedStack`). Pure; part of `ShelfStrip.layout`.
extension ShelfStrip {
    /// Places `hidden` (cards behind tabs) into `result`.
    /// - Pinned windows of their own (not in a group) stand one below the other at their sizes,
    ///   each with its tab centred on it; the lane's other tabs stand around those tabs, in the
    ///   order of their tops, at heights where no column window is (no free height: "More"). A
    ///   member of a group comes out beside its own tab in the open fan; pinned, it keeps its
    ///   place among the pinned windows (its tab stays in the fan).
    /// - A pinned window counts at most as large as the usable area (one sized past the Dock, or
    ///   zoomed, stands inside it).
    /// - Pinned windows without room any more (all at their sizes, even touching) go back behind
    ///   their tab, the oldest first (`unpinned`); never the anchor.
    /// - A hovered window comes out only in the gap its tab's middle lies in (`hoverFits`).
    static func placeBehindTabs(_ hidden: [CardIndex], slots: [Slot], strip: ScreenRect, side: ShelfSide, visible: ScreenRect,
                                standard: ScreenSize, column: [ScreenRect], band: ScreenRect, fixed: [ClosedRange<Double>],
                                into result: inout [[ShelfPlacement]]) -> (unpinned: [CardIndex], hoverFits: Bool, squeezed: Bool, fitScaled: Set<CardIndex>) {
        let lane = TabLane.lane(strip: strip, side: side, display: visible)
        // Unpinned tabs stand in the band (the whole lane when there is none); pinned ones, at their windows.
        let bandLane = ScreenRect(x: lane.minX, y: band.minY, width: lane.width, height: band.height)
        func card(_ at: CardIndex) -> Card { slots[at.slot].cards[at.card] }
        let sizes = hidden.map { at in
            let it = card(at)
            // No taller than the band it stands in (`outArea`), so it never reaches past it.
            return TabLane.revealSize(it.tabSize ?? standard, minimum: RevealFit.floor(it.minimum, it.outMinimum), visible: TabLane.outArea(visible: visible))
        }
        // A pinned window stands at most `LayoutEngine.gap` from the edges of the usable area (menu bar, Dock);
        // a hovered one is bound the same, so it does not move when pinned (maintainer, 2026-11-12: the top tab's window snapped down when pinned).
        let area = TabLane.outArea(visible: visible)
        func naturalSize(_ order: Int) -> ScreenSize {
            guard let hand = card(hidden[order]).pin?.hand?.size else { return ScreenSize(width: sizes[order].width, height: min(sizes[order].height, area.height)) }
            return ScreenSize(width: min(hand.width, visible.width), height: min(hand.height, area.height))
        }
        // Pinned windows that do not all fit at their own sizes share the room (`fitScale`), each
        // down to its floor; the new size is for this layout only.
        var shrunk: [Int: ScreenSize] = [:]
        func outSize(_ order: Int) -> ScreenSize { shrunk[order] ?? naturalSize(order) }

        // The pinned windows first: one below the other, the anchor where it was wished.
        let pinned = hidden.indices.filter { card(hidden[$0]).pin != nil }
        let items = pinned.map { PinnedStack.Item(height: naturalSize($0).height, top: card(hidden[$0]).pin!.top, from: card(hidden[$0]).pin!.from) }
        // During a drag of a pinned tab (`from`) the sizes are frozen: they stay as they are.
        let frozen = pinned.contains { card(hidden[$0]).pin!.from != nil }
        let floors = pinned.map { order -> Double in
            let it = card(hidden[order])
            return max(RevealFit.floor(it.minimum, it.outMinimum)?.height ?? 0, 0.5 * naturalSize(order).height)
        }
        let kept = PinnedStack.keep(items, ages: pinned.map { card(hidden[$0]).pin!.age },
                                    in: area.minY...area.maxY, fixed: fixed,
                                    anchor: pinned.firstIndex { card(hidden[$0]).pin!.isAnchor }, floors: frozen ? nil : floors)
        for (local, height) in kept.heights {
            let order = pinned[local], base = naturalSize(order), it = card(hidden[order])
            let narrowest = RevealFit.floor(it.minimum, it.outMinimum)?.width ?? 0
            shrunk[order] = ScreenSize(width: min(base.width, max((base.width * height / max(base.height, 1)).rounded(.down), narrowest)), height: height)
        }
        var outs: [Int: ScreenRect] = [:]
        for (local, top) in kept.tops {
            let order = pinned[local], size = outSize(order)
            let x: Double
            if let hand = card(hidden[order]).pin?.hand {
                x = hand.minX
            } else {
                x = TabLane.reveal(tab: ScreenRect(x: lane.minX, y: top, width: lane.width, height: size.height), size: size,
                                   lane: lane, side: side, visible: visible).minX
            }
            outs[order] = ScreenRect(x: x, y: top, width: size.width, height: size.height).alignedToPoints()
        }
        // Their own tabs (not a group's member) are centred on them; the other tabs stand around.
        var fixedTabs: [Int: ScreenRect] = [:]
        for (order, frame) in outs where card(hidden[order]).tabGroup == nil {
            fixedTabs[order] = PinnedStack.tab(centredOn: frame, height: PinnedStack.tabHeight(window: frame.height), lane: lane)
        }
        let rest = hidden.indices.filter { fixedTabs[$0] == nil }
        let blocked = TabLane.blockedRanges(lane: lane, windows: column) + fixedTabs.values.map { $0.minY...$0.maxY }
        var members: [Int: [(position: Int, order: Int)]] = [:]
        for (local, order) in rest.enumerated() {
            let it = card(hidden[order])
            if let group = it.tabGroup { members[group, default: []].append((it.groupPosition, local)) }
        }
        let ids = members.keys.sorted()
        let arranged = TabLane.arrange(lane: bandLane, heights: rest.map { sizes[$0].height },
                                       tops: rest.map { slots[hidden[$0].slot].tabTop ?? slots[hidden[$0].slot].top },
                                       avoiding: blocked, groups: ids.map { members[$0]!.sorted { $0.position < $1.position }.map(\.order) },
                                       fanArea: lane.minY...lane.maxY, apps: rest.map { card(hidden[$0]).app },
                                       groupFirst: rest.map { card(hidden[$0]).groupFirst })
        let marks = TabLane.marks(arranged, ids: ids)
        for (order, tab) in fixedTabs {
            let at = hidden[order]
            result[at.slot][at.card] = ShelfPlacement(frame: outs[order]!, isBehindTab: true, hit: tab)
        }
        var hoverFits = true
        let occupied = outs.values.map { $0.minY...$0.maxY } + fixed
        for (local, order) in rest.enumerated() {
            let at = hidden[order]
            let tab = arranged.rects[local], mark = marks[local]
            var frame = outs[order]
                ?? TabLane.reveal(tab: mark?.member ?? tab, size: sizes[order], lane: lane, side: side, visible: area)
            if card(at).hovered, outs[order] == nil, !occupied.isEmpty {
                if let top = PinnedStack.inGap(height: frame.height, top: frame.minY, occupied: occupied, in: visible.minY...visible.maxY) {
                    frame.origin.y = top
                } else {
                    hoverFits = false
                }
            }
            result[at.slot][at.card] = ShelfPlacement(frame: frame, isBehindTab: true, hit: tab, group: mark)
        }
        return (kept.dropped.map { hidden[pinned[$0]] }, hoverFits, kept.squeezed, Set(kept.heights.keys.map { hidden[pinned[$0]] }))
    }
}
