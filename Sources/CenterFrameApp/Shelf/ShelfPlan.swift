import AppKit
import CenterFrameCore

/// What a layout of one strip decides before anything moves (SPEC §6, §7): the column, the tabs,
/// and the windows out of their tabs (`ShelfStrip.layout`). Also asked without a layout, for a
/// pin's room, a hover's gap and a pinned tab's drag (`TabPins`).
extension ShelfController {
    /// What one layout of a strip works with.
    struct StripContext {
        let key: ShelfKey
        let display: DisplayInfo
        let strip: ScreenRect
        let canHide: Bool
        let tabsOnly: Bool
        let allBehindTabs: Bool
        let newcomer: CGWindowID?
        /// The slot that stays put (the window placed last); the others move aside.
        let anchor: Int?
    }

    /// What a layout of `key` works with now; nil while its display or zone is not there.
    func stripContext(_ key: ShelfKey, newcomer: CGWindowID?) -> StripContext? {
        guard let display = display(withKey: key.display), let zone = zone(for: key) else { return nil }
        let slots = book.slots(of: key)
        let canHide = canHide(strip: zone.rect, side: key.side, on: display)
        let tabsOnly = model.isTabsOnly(display)
        return StripContext(key: key, display: display, strip: zone.rect, canHide: canHide, tabsOnly: tabsOnly,
                            allBehindTabs: (isFocusMode || tabsOnly) && canHide, newcomer: newcomer,
                            anchor: slots.firstIndex { $0.contains { $0.window == newcomer || $0.window == strips[key]?.anchor } })
    }

    /// The placements of a layout now, with the strip's pins and hover. Pinned windows without
    /// room any more go back behind their tab; a hover without a gap ends; the pinned windows are
    /// wished where they stand now (so the next layout is calm).
    func packNow(_ slots: [[ShelfMember]], _ context: StripContext) -> [[ShelfPlacement]] {
        let key = context.key
        let strip = strips[key] ?? StripState()
        let hovered = strip.reveal.flatMap { $0.host == nil ? $0.window : nil }
        let result = pack(slots, context, pins: strip.pins, anchor: strip.pinAnchor, hovered: hovered)
        for index in result.unpinned {
            let id = slots[index.slot][index.card].window
            Log.tabs.notice("window \(id, privacy: .public) no longer has room beside the pinned windows; it goes back behind its tab")
            endReveal(key, id)
        }
        if !result.hoverFits, let hovered {
            Log.tabs.notice("window \(hovered, privacy: .public) has no gap beside the pinned windows; it goes back")
            endReveal(key, hovered)
        }
        for (slot, (members, places)) in zip(slots, result.placements).enumerated() {
            for (card, (member, place)) in zip(members, places).enumerated() {
                let id = member.window
                if isPinnedElsewhere(key, id) { continue }
                shelved[id]?.fitScaled = result.fitScaled.contains(ShelfStrip.CardIndex(slot: slot, card: card))
                // Back in the column (no longer behind a tab): nothing of it is out of a tab.
                if !place.isBehindTab {
                    if isRevealed(key, id) { endReveal(key, id) }
                    continue
                }
                if let pin = strips[key]?.pins[id], pin.host == nil, strips[key]?.carried[id] == nil {
                    strips[key]?.pins[id]?.top = place.frame.minY
                }
            }
        }
        return result.placements
    }

    /// `packNow`, and a window just dropped that goes straight behind a tab keeps the size it was
    /// dropped at (`ShelvedWindow.droppedSize`).
    func packFirst(_ slots: [[ShelfMember]], _ context: StripContext) -> [[ShelfPlacement]] {
        let result = packNow(slots, context)
        var differs = false
        for (member, place) in zip(slots.joined(), result.joined()) where place.isBehindTab {
            guard let dropped = shelved[member.window]?.droppedSize, shelved[member.window]?.tabSize == nil,
                  shelved[member.window]?.fitScaled != true else { continue }
            shelved[member.window]?.tabSize = dropped
            differs = true
        }
        return differs ? packNow(slots, context) : result
    }

    /// The size a window comes out of its tab at (SPEC §7 "Tab-window size") is decided by
    /// `ShelfStrip.place`: the size given by hand while out (`tabSize`), else the standard tab size.
    /// `pins`, `anchor`, `hovered`: the windows out of their tabs in this lane (a preview may
    /// ask with others); `held`: during a pinned tab's drag, where each pinned window's top was
    /// when it began (`ShelfStrip.Pin.from`); `real`: where windows really stand (during a drag), so their
    /// real heights count.
    func pack(_ slots: [[ShelfMember]], _ context: StripContext, pins: [CGWindowID: PinnedOut], anchor: CGWindowID?,
              hovered: CGWindowID?, held: [CGWindowID: Double] = [:], real: [CGWindowID: ScreenRect] = [:]) -> ShelfStrip.Placed {
        func pin(_ id: CGWindowID) -> ShelfStrip.Pin? {
            guard let out = pins[id], out.host == nil, !isPinnedElsewhere(context.key, id) else { return nil }
            return ShelfStrip.Pin(top: out.top, hand: real[id] ?? shelved[id]?.outPlace, age: out.age, isAnchor: id == anchor, from: held[id])
        }
        let input = slots.map { members in
            ShelfStrip.Slot(cards: members.map { ShelfStrip.Card(minimum: minimums.size(of: $0.window, on: context.key),
                                                                 shelfSize: shelved[$0.window]?.shelfSize,
                                                                 tabSize: shelved[$0.window]?.tabSize,
                                                                 tabGroup: tabGroups.ref(of: $0.window)?.id,
                                                                 groupPosition: tabGroups.ref(of: $0.window)?.position ?? 0,
                                                                 staysBehindTab: shelved[$0.window]?.carriedFrom != nil || shelved[$0.window]?.asTab == true,
                                                                 outMinimum: shelved[$0.window]?.outMinimum,
                                                                 pin: pin($0.window), hovered: $0.window == hovered,
                                                                 app: groupApp(of: $0.window, pid: $0.pid),
                                                                 groupFirst: shelved[$0.window]?.carriedFrom != nil) },
                            top: members.first.flatMap { shelved[$0.window]?.columnTop },
                            tabTop: members.first.flatMap { shelved[$0.window]?.tabTop })
        }
        return ShelfStrip.layout(strip: context.strip, side: context.key.side, visible: context.display.visibleFrame, canHide: context.canHide,
                                 allBehindTabs: context.allBehindTabs, tabSize: standardTabSize, slots: input, anchor: context.anchor,
                                 fixed: fixedRanges(for: context.key))
    }
}
