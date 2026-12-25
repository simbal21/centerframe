/// The shelf windows of a strip (SPEC §6): which part of the strip (above or below the tab band)
/// each stands in, and how one part's column is packed. Pure; part of `ShelfStrip.layout`.
extension ShelfStrip {
    /// Hands each column slot to a part of the strip: the one nearest where it was wished (its top
    /// plus half its height), else the emptier one; the other part when that one has no room even
    /// at the slots' floors. A slot no part holds is `overflow`: it goes behind a tab. With one
    /// part (`mayHide` false: no tabs to go behind) every slot stays in it, as before.
    static func assign(_ column: [Int], to parts: [ScreenRect], slots: [Slot], height: (Int) -> Double, floor: (Int) -> Double,
                       mayHide: Bool) -> (assigned: [[Int]], overflow: [Int]) {
        var assigned: [[Int]] = parts.map { _ in [] }
        guard mayHide else {
            if !assigned.isEmpty { assigned[0] = column }
            return (assigned, assigned.isEmpty ? column : [])
        }
        var load = Array(repeating: 0.0, count: parts.count)
        var overflow: [Int] = []
        for index in column {
            var order = Array(parts.indices)
            if let top = slots[index].top {
                let middle = top + height(index) / 2
                func distance(_ part: Int) -> Double { max(parts[part].minY - middle, middle - parts[part].maxY, 0) }
                order.sort { distance($0) != distance($1) ? distance($0) < distance($1) : $0 < $1 }
            } else {
                order.sort { load[$0] != load[$1] ? load[$0] < load[$1] : $0 < $1 }
            }
            let need = floor(index)
            if let part = order.first(where: { load[$0] + need + (assigned[$0].isEmpty ? 0 : gap) <= parts[$0].height + 0.5 }) {
                load[part] += need + (assigned[part].isEmpty ? 0 : gap)
                assigned[part].append(index)
            } else {
                overflow.append(index)
            }
        }
        return (assigned, overflow)
    }

    /// One part's column: heights (shrunk together down to the floors when they don't all fit),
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
