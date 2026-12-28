/// The shelf windows of a strip (SPEC §6): which of them fit, and how the column is packed.
/// Pure; part of `ShelfStrip.layout`.
extension ShelfStrip {
    /// The column slots that fit `height` at their floors, and those that don't (`overflow`: they go
    /// behind a tab). The one placed last (`anchor`) is counted first, so what the user just dropped
    /// stays. Without tabs to go behind (`mayHide` false) every slot stays.
    static func fitting(_ column: [Int], height: Double, anchor: Int?, floor: (Int) -> Double,
                        mayHide: Bool) -> (column: [Int], overflow: [Int]) {
        guard mayHide else { return (column, []) }
        var load = 0.0
        var kept: Set<Int> = []
        for index in column.filter({ $0 == anchor }) + column.filter({ $0 != anchor }) {
            let need = floor(index) + (kept.isEmpty ? 0 : gap)
            guard load + need <= height + 0.5 else { continue }
            load += need
            kept.insert(index)
        }
        return (column.filter { kept.contains($0) }, column.filter { !kept.contains($0) })
    }

    /// The column: heights (shrunk together down to the floors when they don't all fit),
    /// tops, and the frames, flush with the strip's outer edge. `size`: a slot's card size.
    static func packColumn(_ column: [Int], in part: ScreenRect, side: ShelfSide, slots: [Slot], anchor: Int?,
                           size: (Int) -> ScreenSize, minimum: (Int) -> ScreenSize, into result: inout [[ShelfPlacement]]) {
        guard !column.isEmpty else { return }
        func cascade(_ slot: Slot) -> Double { Double(max(slot.cards.count - 1, 0)) * stackOffset }
        var heights: [Int: Double] = [:]
        for index in column { heights[index] = size(index).height + cascade(slots[index]) }
        let gaps = gap * Double(max(column.count - 1, 0))
        let needed = column.map { heights[$0]! }.reduce(0, +) + gaps
        if needed > part.height {
            let scale = (part.height - gaps) / max(column.map { heights[$0]! }.reduce(0, +), 1)
            for index in column {
                let floor = max(minSlotHeight, minimum(index).height) + cascade(slots[index])
                heights[index] = max((heights[index]! * scale).rounded(.down), floor)
            }
        }
        let tops = columnTops(column, heights: heights, wishes: slots.map(\.top), anchor: anchor, strip: part)
        for index in column {
            let slot = slots[index]
            let size = size(index)
            let cardHeight = max(heights[index]! - cascade(slot), minimum(index).height)
            let x = side.outerEdgeIsLeft ? part.minX : part.maxX - size.width
            for card in slot.cards.indices {
                let frame = ScreenRect(x: x, y: tops[index]! + Double(card) * stackOffset, width: size.width, height: cardHeight).alignedToPoints()
                let isFront = card == slot.cards.count - 1
                let hit = isFront ? frame : ScreenRect(x: frame.minX, y: frame.minY, width: frame.width, height: stackOffset)
                result[index][card] = ShelfPlacement(frame: frame, isBehindTab: false, hit: hit)
            }
        }
    }

    /// Tops for the column: where wished (else below the others), clamped into the part; then
    /// nudged apart, away from the anchor; then pulled back inside the part from the bottom and
    /// from the top (overlap only when even the shrunken windows can't fit, and never past the part).
    static func columnTops(_ column: [Int], heights: [Int: Double], wishes: [Double?], anchor: Int?, strip: ScreenRect) -> [Int: Double] {
        var tops: [Int: Double] = [:]
        var nextFree = strip.minY
        for index in column {
            let h = heights[index]!
            tops[index] = min(max(wishes[index] ?? nextFree, strip.minY), strip.maxY - h)
            nextFree = max(nextFree, tops[index]! + h + gap)
        }
        let order = column.sorted { tops[$0]! != tops[$1]! ? tops[$0]! < tops[$1]! : ($0 == anchor ? true : ($1 == anchor ? false : $0 < $1)) }
        if let anchor, let at = order.firstIndex(of: anchor) {
            var cursor = tops[anchor]! + heights[anchor]! + gap
            for index in order[(at + 1)...] {
                tops[index] = max(tops[index]!, cursor)
                cursor = tops[index]! + heights[index]! + gap
            }
            cursor = tops[anchor]! - gap
            for index in order[..<at].reversed() {
                tops[index] = min(tops[index]!, cursor - heights[index]!)
                cursor = tops[index]! - gap
            }
        } else {
            var cursor = strip.minY
            for index in order {
                tops[index] = max(tops[index]!, cursor)
                cursor = tops[index]! + heights[index]! + gap
            }
        }
        var limit = strip.maxY
        for index in order.reversed() {
            tops[index] = min(tops[index]!, limit - heights[index]!)
            limit = tops[index]! - gap
        }
        var floorY = strip.minY
        for index in order {
            tops[index] = max(tops[index]!, floorY)
            floorY = tops[index]! + heights[index]! + gap
        }
        for index in order { tops[index] = max(min(tops[index]!, strip.maxY - heights[index]!), strip.minY) }
        return tops
    }
}
