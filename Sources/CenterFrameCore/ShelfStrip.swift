/// The shelf (SPEC §6): on each managed display the side zone left of the frame and the
/// one right of it are each one strip. Shelved windows stand in the strip as real, resized windows
/// where they were dropped; a window too wide for the strip, every window in focus mode, and every
/// window on the MacBook alone waits behind a tab instead (`TabLane`). Pure geometry; the app
/// moves the windows.
public enum ShelfSide: String, Codable, Sendable, CaseIterable {
    case left, right

    /// The side a side zone stands for; nil for the frame.
    public init?(zone: ZoneID) {
        switch zone {
        case .left: self = .left
        case .right: self = .right
        case .center: return nil
        }
    }

    /// The side zone of this side.
    public var zone: ZoneID { self == .left ? .left : .right }

    /// The display's outer edge is on this side: left shelves hug the left edge.
    public var outerEdgeIsLeft: Bool { self == .left }
}

/// Where one shelved window goes, and where the mouse finds it.
public struct ShelfPlacement: Equatable, Sendable {
    /// In the column: its frame there. Behind a tab: where it comes out of the tab.
    public var frame: ScreenRect
    /// It waits out of sight behind a tab (in its hiding spot) rather than standing in the column.
    public var isBehindTab: Bool
    /// Where the mouse counts as "on" it: the window (a back card of a stack: its title band),
    /// or its tab (a member of a tab group: the group tab).
    public var hit: ScreenRect
    /// A tab in a tab group: which group, its place there and its own tab in the open fan
    /// (where it comes out beside). nil: a tab of its own (or not a tab).
    public var group: TabGroupMark?

    public init(frame: ScreenRect, isBehindTab: Bool, hit: ScreenRect, group: TabGroupMark? = nil) {
        self.frame = frame
        self.isBehindTab = isBehindTab
        self.hit = hit
        self.group = group
    }

    /// Its tab, when it is behind one.
    public var tab: ScreenRect? { isBehindTab ? hit : nil }
}

public enum ShelfStrip {
    /// Space between windows in the column.
    public static let gap: Double = 12
    /// Cascade within a stack, and the title band of a back card.
    public static let stackOffset: Double = 44
    /// The shortest a window gets when the column is crowded: title bar plus some content.
    static let minSlotHeight: Double = 160
    /// Shelf windows are the strip's width at 4:3.
    public static let aspect: Double = 0.75
    /// Stacking: a window dragged onto this top band of a shelf window and held still (within
    /// `stackHoldStillness`) for `stackHoldDelay` joins it as a stack.
    public static let stackHoldDelay: Double = 0.5
    public static let stackHoldStillness: Double = 6

    /// Whether the cursor is still held still for stacking: within `stackHoldStillness` (≤ 6 pt)
    /// of where the hold began (SPEC §6).
    public static func isHeldStill(_ cursor: ScreenPoint, since anchor: ScreenPoint) -> Bool {
        let dx = cursor.x - anchor.x, dy = cursor.y - anchor.y
        return (dx * dx + dy * dy).squareRoot() <= stackHoldStillness
    }

    /// One strip per side of a layout: that side's side zone.
    public static func strips(zones: [Zone]) -> [ShelfSide: ScreenRect] {
        var result: [ShelfSide: ScreenRect] = [:]
        for zone in zones {
            guard let side = ShelfSide(zone: zone.id) else { continue }
            result[side] = result[side].map { $0.union(zone.rect) } ?? zone.rect
        }
        return result
    }

    /// One window as the placement sees it.
    public struct Card: Equatable, Sendable {
        /// The smallest size its app allows, once learned (nil: none known).
        public var minimum: ScreenSize?
        /// The size the user gave it by hand on the shelf: its size in the column from then on.
        public var shelfSize: ScreenSize?
        /// The size the user gave it by hand while it was out of its tab: its tab-window size from
        /// then on (SPEC §7 "Tab-window size"). nil: the standard tab size.
        public var tabSize: ScreenSize?
        /// The tab group the user put it in (`TabGroupBook`) and its place there.
        public var tabGroup: Int?
        public var groupPosition: Int
        /// Carried here behind its tab from a display that is gone (`TabCarry`): it stays behind
        /// a tab on this shelf, whatever the column would do.
        public var staysBehindTab: Bool
        /// What its app keeps at least when it comes out of its tab (`RevealFit`): sizes only the
        /// window out of its tab, never the column.
        public var outMinimum: ScreenSize?
        /// Behind a tab and pinned out of it by a click in its own lane (SPEC §7 "Pinned").
        public var pin: Pin?
        /// Behind a tab and out of it on hover in its own lane: it comes out only in a gap
        /// between the pinned windows (`Placed.hoverFits`).
        public var hovered: Bool
        /// Its app (nil: none, or it is not to be grouped by app) and whether its tab is a foreign one
        /// (carried here): tabs of one app become a group when the lane is crowded, foreign ones first.
        public var app: String?
        public var groupFirst: Bool

        public init(minimum: ScreenSize? = nil, shelfSize: ScreenSize? = nil, tabSize: ScreenSize? = nil, tabGroup: Int? = nil,
                    groupPosition: Int = 0, staysBehindTab: Bool = false, outMinimum: ScreenSize? = nil, pin: Pin? = nil,
                    hovered: Bool = false, app: String? = nil, groupFirst: Bool = false) {
            self.minimum = minimum
            self.shelfSize = shelfSize
            self.tabSize = tabSize
            self.tabGroup = tabGroup
            self.groupPosition = groupPosition
            self.staysBehindTab = staysBehindTab
            self.outMinimum = outMinimum
            self.pin = pin
            self.hovered = hovered
            self.app = app
            self.groupFirst = groupFirst
        }
    }

    /// A window pinned out of its tab: where its top is wished (where it stood, was dragged or
    /// put by hand), its frame when placed by hand while out (its left edge and size stay), how
    /// old the pin is (larger is newer: the oldest goes first when room runs out) and whether it
    /// was pinned, dragged or placed last (it stays, the others move aside). `from`: during a
    /// drag of a pinned tab, its top when the drag began (`PinnedStack.Item.from`).
    public struct Pin: Equatable, Sendable {
        public var top: Double
        public var hand: ScreenRect?
        public var age: Int
        public var isAnchor: Bool
        public var from: Double?

        public init(top: Double, hand: ScreenRect? = nil, age: Int = 0, isAnchor: Bool = false, from: Double? = nil) {
            self.top = top
            self.hand = hand
            self.age = age
            self.isAnchor = isAnchor
            self.from = from
        }
    }

    /// One card of the input: its slot and its place in the slot.
    public struct CardIndex: Hashable, Sendable {
        public var slot: Int
        public var card: Int

        public init(slot: Int, card: Int) {
            self.slot = slot
            self.card = card
        }
    }

    /// A layout with what it decided about the windows out of their tabs.
    public struct Placed: Equatable, Sendable {
        public var placements: [[ShelfPlacement]]
        /// Pinned windows without room any more: they go back behind their tab.
        public var unpinned: [CardIndex]
        /// The hovered window fits in a gap between the pinned ones (true when none is hovered).
        public var hoverFits: Bool
        /// The pinned windows fit only with their gaps taken (touching, or one over a fixed range):
        /// room for those already pinned, not for a new pin.
        public var squeezed = false
        /// Pinned windows shown smaller than their own size so that all fit (`PinnedStack.fitScale`);
        /// never saved: with room again they grow back at the next layout.
        public var fitScaled: Set<CardIndex> = []
    }

    /// One slot of the column: a window, or a stack (back card first), and where its top should
    /// be (where it was dropped, or where it was last). Behind a tab, `tabTop` orders its tab in
    /// the lane (the tab's last top, or where it was dragged); without one, `top` does.
    public struct Slot: Equatable, Sendable {
        public var cards: [Card]
        public var top: Double?
        public var tabTop: Double?

        public init(cards: [Card], top: Double? = nil, tabTop: Double? = nil) {
            self.cards = cards
            self.top = top
            self.tabTop = tabTop
        }
    }

    /// What one placed slot keeps for the next layout: in the column, its top as its column
    /// place, and any tab order it had is forgotten (nil), so focus mode on again orders the tabs
    /// by the column (SPEC §8); behind a tab, its tab's top as its tab order, and its column place
    /// is left as it was, so focus mode off puts every window back where it stood.
    public static func remembered(_ slot: [ShelfPlacement]) -> (columnTop: Double?, tabTop: Double?) {
        guard let first = slot.first else { return (nil, nil) }
        if let tab = first.tab { return (nil, tab.minY) }
        return (first.frame.minY, nil)
    }

    /// Calm placement (SPEC §6): every window the strip's width at 4:3 (or its hand size, never
    /// below its app's minimum), flush with the strip's outer edge, its top where it was put.
    /// Only when windows would overlap or run past the strip are the others nudged, just enough
    /// (`gap`), away from the `anchor` (the window placed last, which stays). If the column can't
    /// hold them, heights shrink proportionally down to `minSlotHeight` (or the minimum); overlap
    /// only if even that doesn't fit. Nothing closes up when a window leaves.
    ///
    /// Behind tabs (only where `canHide`): a slot whose apps need more width than the strip
    /// (+1 pt), a slot with a card carried from a gone display (`Card.staysBehindTab`), or every
    /// slot with `allBehindTabs` (focus mode, the MacBook alone). Its tab
    /// stands in the lane at a height where no column window crosses it (in the automatic "More"
    /// group when there is none; a group the user made is one tab), and it comes out beside the
    /// lane (`TabLane.revealSize`) at its tab-window size: the size the user gave it while out,
    /// else `tabSize` (the standard tab size, SPEC §7), raised to what its app keeps at least
    /// (`minimum`, `outMinimum`). One
    /// rule for every window behind a tab (too wide, focus mode, the MacBook alone).
    public static func place(strip: ScreenRect, side: ShelfSide, visible: ScreenRect,
                             canHide: Bool, allBehindTabs: Bool = false,
                             tabSize standard: ScreenSize = TabLane.standardSize(macBookWidth: TabLane.defaultMacBookWidth),
                             slots: [Slot], anchor: Int? = nil) -> [[ShelfPlacement]] {
        layout(strip: strip, side: side, visible: visible, canHide: canHide, allBehindTabs: allBehindTabs, tabSize: standard,
               slots: slots, anchor: anchor).placements
    }

    /// `place`, with the windows out of their tabs: pinned ones (`Card.pin`) stand one below the
    /// other in the lane and their tabs centred on them (`PinnedStack`; `fixed`: ranges taken by
    /// windows out of mirror tabs here), a hovered one only in a gap between them.
    public static func layout(strip: ScreenRect, side: ShelfSide, visible: ScreenRect,
                              canHide: Bool, allBehindTabs: Bool = false,
                              tabSize standard: ScreenSize = TabLane.standardSize(macBookWidth: TabLane.defaultMacBookWidth),
                              slots: [Slot], anchor: Int? = nil, fixed: [ClosedRange<Double>] = []) -> Placed {
        let width = strip.width.rounded(.down)
        func minimum(_ slot: Slot) -> ScreenSize {
            ScreenSize(width: slot.cards.compactMap { $0.minimum?.width }.max() ?? 0,
                       height: slot.cards.compactMap { $0.minimum?.height }.max() ?? 0)
        }
        func cascade(_ slot: Slot) -> Double { Double(max(slot.cards.count - 1, 0)) * stackOffset }
        // On a monitor the strip has a tab band in the middle; shelf windows stand above or below
        // it, each in one part. Without one (focus mode, the MacBook alone, nowhere to hide) the
        // strip is one part.
        let banded = canHide && !allBehindTabs
        let band = TabLane.tabBand(strip: strip, allBehindTabs: !banded)
        let parts = banded ? TabLane.shelfParts(strip: strip, band: band) : [strip]
        let tallest = parts.map(\.height).max() ?? 0
        let filled = slots.indices.filter { !slots[$0].cards.isEmpty }
        func tooWide(_ index: Int) -> Bool { minimum(slots[index]).width > strip.width + 1 }
        func tooTall(_ index: Int) -> Bool { parts.isEmpty || minimum(slots[index]).height + cascade(slots[index]) > tallest + 1 }
        func carried(_ index: Int) -> Bool { slots[index].cards.contains(where: \.staysBehindTab) }
        var behindTabs = Set(filled.filter { canHide && (allBehindTabs || tooWide($0) || tooTall($0) || carried($0)) })

        // A slot's size: its hand size, else the strip's width at 4:3; never below its apps'
        // minimums; never wider than the strip (without tabs to hide behind: the usable area) or
        // taller than its biggest part. Every card of a stack has that one size.
        func cardSize(_ index: Int) -> ScreenSize {
            let slot = slots[index]
            let hand = slot.cards.last?.shelfSize ?? slot.cards.compactMap(\.shelfSize).first
            let low = minimum(slot)
            let w = max(hand?.width ?? width, low.width)
            let h = max(hand?.height ?? (width * aspect).rounded(.down), low.height)
            return ScreenSize(width: min(w, canHide ? strip.width : visible.width), height: min(h, tallest))
        }

        let handed = assign(filled.filter { !behindTabs.contains($0) }, to: parts, slots: slots,
                            height: { cardSize($0).height + cascade(slots[$0]) },
                            floor: { max(minSlotHeight, minimum(slots[$0]).height) + cascade(slots[$0]) }, mayHide: canHide && banded)
        behindTabs.formUnion(handed.overflow)

        let empty = ScreenRect(x: 0, y: 0, width: 0, height: 0)
        var result: [[ShelfPlacement]] = slots.map { Array(repeating: ShelfPlacement(frame: empty, isBehindTab: false, hit: empty), count: $0.cards.count) }
        for (part, column) in zip(parts, handed.assigned) {
            packColumn(column, in: part, side: side, slots: slots, anchor: anchor.flatMap { column.contains($0) ? $0 : nil },
                       size: cardSize, minimum: { minimum(slots[$0]) }, into: &result)
        }
        let column = handed.assigned.flatMap { $0 }

        // Behind tabs: their tabs in the lane (`placeBehindTabs`).
        let hidden = behindTabs.sorted().flatMap { index in slots[index].cards.indices.map { CardIndex(slot: index, card: $0) } }
        guard !hidden.isEmpty else { return Placed(placements: result, unpinned: [], hoverFits: true) }
        let decided = placeBehindTabs(hidden, slots: slots, strip: strip, side: side, visible: visible, standard: standard,
                                      column: column.flatMap { result[$0].map(\.frame) }, band: band, fixed: fixed, into: &result)
        return Placed(placements: result, unpinned: decided.unpinned, hoverFits: decided.hoverFits, squeezed: decided.squeezed,
                      fitScaled: decided.fitScaled)
    }

    /// The one order value of the `index`-th card of a slot whose top is `top`: every writer of a
    /// slot's order uses it, so the cards can never swap on a later layout.
    public static func orderValue(top: Double, index: Int) -> Double { top + 0.01 * Double(index) }

    /// The window under `point`: tabs first (they stand above the shelf windows, over the strip's
    /// outer margin), then a stack's front card and its back cards' bands. Returns (slot, card).
    public static func hitTest(_ point: ScreenPoint, in placements: [[ShelfPlacement]]) -> (slot: Int, card: Int)? {
        for (slot, cards) in placements.enumerated() {
            for card in cards.indices where cards[card].isBehindTab && cards[card].hit.contains(point) {
                return (slot, card)
            }
        }
        for (slot, cards) in placements.enumerated() {
            for card in cards.indices.reversed() where !cards[card].isBehindTab && cards[card].hit.contains(point) {
                return (slot, card)
            }
        }
        return nil
    }

    /// How long after CenterFrame placed a column window its app may still settle its size in
    /// place (Safari animates its resize; Spotify keeps its minimum): any size it takes then, top
    /// and anchored edge kept, is the app settling, never "moved by something else".
    public static let settleTime: Double = 3

    /// Whether `frame` is `placed` with only its size changed by its app: its top kept, and its
    /// left edge kept (apps grow and shrink from the top-left corner) or, on a right strip, its
    /// right edge (a window CenterFrame put flush with the outer edge at its real width).
    public static func settledInPlace(_ frame: ScreenRect, placed: ScreenRect, side: ShelfSide) -> Bool {
        let topKept = abs(frame.minY - placed.minY) <= 4
        let leftKept = abs(frame.minX - placed.minX) <= 4
        let rightKept = !side.outerEdgeIsLeft && abs(frame.maxX - placed.maxX) <= 4
        return topKept && (leftKept || rightKept)
    }

    /// Whether a column window was moved by something other than CenterFrame or the user's drag
    /// (macOS tiling, its own app, another tool), once things settled: it no longer stands where
    /// CenterFrame put it (±4 pt), and it is more than its app settling its size in place
    /// (`settledInPlace`). Within `settleTime` of the placement any such size counts as settling,
    /// larger than asked too (SPEC §6 "Always inside the strip": the minimum learning decides,
    /// then the window is contained or goes behind a tab). Later only a size that keeps it on
    /// the shelf (no wider than the strip or than it was) does, so macOS tiling a window from its
    /// place is still noticed. Such a window leaves its shelf where it is (SPEC §6 "Leaves", D5).
    public static func movedByOthers(_ frame: ScreenRect, placed: ScreenRect, strip: ScreenRect, side: ShelfSide,
                                     sincePlaced: Double) -> Bool {
        if Snapping.matches(frame, placed, tolerance: 4) { return false }
        guard settledInPlace(frame, placed: placed, side: side) else { return true }
        if sincePlaced <= settleTime { return false }
        let keptOnShelf = frame.width <= max(strip.width, placed.width) + 4
            && stillOnShelf(frame, strip: strip, side: side, lastPlaced: nil)
        return !keptOnShelf
    }

    /// Where a column window that sticks out of its strip belongs (SPEC §6 "Always inside the
    /// strip"): at the size it really has, flush with the strip's outer edge (a right strip:
    /// x = strip.maxX − its width), its top moved up as far as needed to end inside `vertical`
    /// (its part of the strip), never above it. A window wider than
    /// the strip then sticks out inward, toward the frame, never off the screen.
    public static func contained(_ frame: ScreenRect, strip: ScreenRect, side: ShelfSide, vertical: ScreenRect) -> ScreenRect {
        let x = side.outerEdgeIsLeft ? strip.minX : strip.maxX - frame.width
        let y = max(min(frame.minY, vertical.maxY - frame.height), vertical.minY)
        return ScreenRect(x: x, y: y, width: frame.width, height: frame.height).alignedToPoints()
    }

    /// Whether a column window sticks out of its strip (more than 2 pt): wider than the strip, or
    /// past one of its edges, or (`part`: the part of the strip it belongs to, `TabLane.part(of:in:)`)
    /// past the top or bottom of that part. It must be laid out again: contained, or behind a tab.
    public static func sticksOut(_ frame: ScreenRect, strip: ScreenRect, part: ScreenRect? = nil) -> Bool {
        let slack = strip.insetBy(dx: -2, dy: -2), rows = (part ?? strip).insetBy(dx: -2, dy: -2)
        return frame.minX < slack.minX || frame.maxX > slack.maxX || frame.minY < rows.minY || frame.maxY > rows.maxY
    }

    /// Whether a window still stands on its shelf: where CenterFrame last put it (±4 pt) or only
    /// resized there by its app (`settledInPlace`: a right-strip window grown past the screen
    /// edge is still shelved, to be contained), or with the top corner on the strip's outer side
    /// still inside the strip (±2 pt). A window wider than its strip sticks out inward, so its
    /// centre can lie outside while it is still shelved.
    public static func stillOnShelf(_ frame: ScreenRect, strip: ScreenRect, side: ShelfSide, lastPlaced: ScreenRect?) -> Bool {
        if let lastPlaced, Snapping.matches(frame, lastPlaced, tolerance: 4) || settledInPlace(frame, placed: lastPlaced, side: side) {
            return true
        }
        let corner = ScreenPoint(x: side.outerEdgeIsLeft ? frame.minX + 1 : frame.maxX - 1, y: frame.minY + 1)
        return strip.insetBy(dx: -2, dy: -2).contains(corner)
    }

    /// Why a window leaves its strip at the start of a layout (SPEC §6 "Leaves"); nil while it stays.
    public enum Leaving: Equatable, Sendable {
        /// The window server no longer knows it.
        case gone
        /// In the column, but not on screen.
        case notOnScreen
        /// In the column, moved off the strip.
        case movedOff
    }

    /// The window server's check at the start of a layout. `bounds`, `onScreen`: the window
    /// server's view. A window behind or out of its tab (`held`), anything while things are under
    /// way (`calm` false), and a window back from the record that no layout placed yet
    /// (`rejoined`) stay while the window exists: the record pass read its own frame a moment ago,
    /// and the window server's view can say "not on screen" (MACOS.md fact 131) or be transformed
    /// for seconds (fact 166); its own frame decides at this layout (`rejoinedLeaves`). The
    /// window just dropped (`newcomer`) stays wherever it is.
    public static func leaving(bounds: ScreenRect?, onScreen: Bool, held: Bool, calm: Bool, rejoined: Bool, newcomer: Bool,
                               strip: ScreenRect, side: ShelfSide, lastPlaced: ScreenRect?) -> Leaving? {
        guard let bounds else { return .gone }
        if held || !calm || rejoined { return nil }
        guard onScreen else { return .notOnScreen }
        if newcomer || stillOnShelf(bounds, strip: strip, side: side, lastPlaced: lastPlaced) { return nil }
        return .movedOff
    }

    /// A window back from the record, at its first layout: whether it was moved off its shelf
    /// since the record pass, by its own frame (Accessibility, `ownFrame`) against where it stood
    /// then (`rejoinedAt`). An app that does not answer (nil) leaves nothing: it stays.
    public static func rejoinedLeaves(ownFrame: ScreenRect?, rejoinedAt: ScreenRect?, strip: ScreenRect, side: ShelfSide) -> Bool {
        guard let ownFrame else { return false }
        return !stillOnShelf(ownFrame, strip: strip, side: side, lastPlaced: rejoinedAt)
    }
}
