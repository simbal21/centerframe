import AppKit
import CenterFrameCore

/// One tab at the side (SPEC §7): a too-wide shelf window, every window in focus mode, every
/// window on the MacBook alone; and the mirrors of those in other displays' left lanes.
struct SideTab {
    let key: ShelfKey
    let side: ShelfSide
    let window: CGWindowID
    let pid: pid_t
    let title: String?
    let tab: ScreenRect
    /// Where the window comes out.
    let out: ScreenRect
    let isOut: Bool
    /// Out and pinned by a click: it stays out until its tab is clicked again (SPEC §7 "Pinned").
    let isPinned: Bool
    /// The display whose lane this tab stands in (the strip's own display, or another one).
    let host: String
    /// In a tab group: which one, its place there and its own tab in the open fan. Its `tab`
    /// is then the group tab.
    var group: TabGroupMark?

    var isMirror: Bool { host != key.display }
    /// Its own tab: in a group, the one in the fan.
    var own: ScreenRect { group?.member ?? tab }
    /// The lane it stands in: the host display's left (or, natively, own side) lane.
    var laneKey: ShelfKey { ShelfKey(display: host, side: side) }
}

/// A mirror tab: one window's tab in another display's left lane.
struct MirrorKey: Hashable {
    let window: CGWindowID
    let host: String
}

struct MirrorTab {
    var tab: ScreenRect
    var out: ScreenRect
    var group: TabGroupMark?

    var own: ScreenRect { group?.member ?? tab }
}

/// Which tabs exist (SPEC §7): the windows behind tabs on every strip, with their mirrors in the
/// other displays' left lanes and the tab order. The groups the user made are in `TabGroupEdits`.
/// The panels are `TabLaneController`'s.
extension ShelfController {
    /// Every tab to show: the windows behind tabs on every strip (own lane first), then their
    /// mirrors in the other displays' left lanes.
    func sideTabs() -> [SideTab] {
        var result: [SideTab] = shelved.compactMap { id, window -> SideTab? in
            guard let spot = window.tab, book.shelf(of: id) == spot.key, let pid = pid(of: id) else { return nil }
            let isOut = isRevealed(spot.key, id) && revealHost(spot.key, id) == nil
            return SideTab(key: spot.key, side: spot.key.side, window: id, pid: pid, title: window.title,
                           tab: spot.tab, out: spot.out, isOut: isOut, isPinned: isOut && isPinned(spot.key, id),
                           host: spot.key.display, group: spot.group)
        }
        for (mirror, info) in mirrorTabs {
            guard let window = shelved[mirror.window], let own = window.tab, book.shelf(of: mirror.window) == own.key,
                  own.key.display != mirror.host, let pid = pid(of: mirror.window) else { continue }
            let isOut = isRevealed(own.key, mirror.window) && revealHost(own.key, mirror.window) == mirror.host
            result.append(SideTab(key: own.key, side: .left, window: mirror.window, pid: pid, title: window.title,
                                  tab: info.tab, out: info.out, isOut: isOut, isPinned: isOut && isPinned(own.key, mirror.window),
                                  host: mirror.host, group: info.group))
        }
        return result
    }

    /// How tabs relate to desktops now: a second display attached means tabs work on every
    /// desktop. Changes only once things are calm (a display missing for a moment on wake must
    /// not make every panel again, `SystemTransitions`).
    var tabMode: TabDisplays.Mode { transitions.tabMode }

    /// The order of tabs after one was dragged: each window's new top (any consistent numbers; only
    /// their order counts). Only the tab order: the column places stay. One layout
    /// per shelf.
    func setTabOrder(_ tops: [CGWindowID: Double]) {
        var keys: Set<ShelfKey> = []
        for (id, top) in tops {
            guard let key = book.shelf(of: id) else { continue }
            shelved[id]?.tabTop = top
            keys.insert(key)
        }
        for key in keys { scheduleLayout(key) }
    }

    // MARK: Mirrors

    /// A display's home lane for tabs: the left lane of its (virtual or real) left strip, cut to
    /// the strip's tab band on a monitor (SPEC §6); `full`: the whole lane.
    private func homeLane(of display: DisplayInfo) -> (lane: ScreenRect, strip: ScreenRect, full: ScreenRect)? {
        let key = ShelfKey(display: display.identity.key, side: .left)
        guard model.isManaged(display), let zone = zone(for: key) else { return nil }
        let full = TabLane.lane(strip: zone.rect, side: .left, display: display.visibleFrame)
        guard let band = band(of: key) else { return (full, zone.rect, full) }
        return (ScreenRect(x: full.minX, y: band.minY, width: full.width, height: band.height), zone.rect, full)
    }

    /// Rebuilds the mirrors: on each managed display's left lane, a tab for every window that is
    /// behind a tab on another display, placed around that lane's shelf windows and own tabs.
    /// Where a mirror already stood it stays (calm).
    func rebuildMirrors() {
        var next: [MirrorKey: MirrorTab] = [:]
        let tabSpots = shelved.compactMapValues(\.tab)
        let displays = model.displays.filter { model.isManaged($0) }
        if displays.count > 1 {
            for host in displays {
                guard let home = homeLane(of: host) else { continue }
                let hostKey = ShelfKey(display: host.identity.key, side: .left)
                let foreign = tabSpots.filter { $0.value.key.display != host.identity.key && book.shelf(of: $0.key) == $0.value.key }
                    .sorted { $0.key < $1.key }
                guard !foreign.isEmpty else { continue }
                let native = tabSpots.values.filter { $0.key == hostKey }.map(\.tab)
                let columnWindows = (strips[hostKey]?.laidOut ?? []).joined().map(\.placement).filter { !$0.isBehindTab }.map(\.frame)
                let blocked = TabLane.blockedRanges(lane: home.lane, windows: columnWindows)
                // Same height as the lane's own tabs (one height per lane).
                let tabHeight = native.map(\.height).max() ?? TabLane.maxTab
                let heights = foreign.map { _ in tabHeight }
                // Foreign tabs are grouped by app first when the lane is crowded.
                let apps: [String?] = foreign.map { entry in pid(of: entry.key).flatMap { groupApp(of: entry.key, pid: $0) } }
                let wishes: [Double?] = foreign.map { mirrorTabs[MirrorKey(window: $0.key, host: host.identity.key)]?.tab.minY }
                // The groups the user made stand as groups here too (same name, same members).
                var groupMembers: [Int: [(position: Int, offset: Int)]] = [:]
                for (offset, entry) in foreign.enumerated() {
                    if let ref = tabGroups.ref(of: entry.key) { groupMembers[ref.id, default: []].append((ref.position, offset)) }
                }
                let ids = groupMembers.keys.sorted()
                let groups = ids.map { groupMembers[$0]!.sorted { $0.position < $1.position }.map(\.offset) }
                var arranged = TabLane.arrangeForeign(lane: home.lane, heights: heights, tops: wishes, windows: blocked, nativeTabs: native,
                                                        groups: groups, fanArea: home.full.minY...home.full.maxY, apps: apps)
                // Calm only while it fits: where the lane's own tabs moved onto a mirror's old place
                // (they re-centre when one joins), the mirrors are placed afresh in the free gaps.
                let collides = arranged.rects.contains { mirror in
                    native.contains { $0.minY < mirror.maxY - 0.5 && mirror.minY < $0.maxY - 0.5 }
                }
                if collides {
                    arranged = TabLane.arrangeForeign(lane: home.lane, heights: heights, tops: foreign.map { _ in nil }, windows: blocked,
                                                        nativeTabs: native, groups: groups, fanArea: home.full.minY...home.full.maxY, apps: apps)
                }
                let marks = TabLane.marks(arranged, ids: ids)
                for (index, (id, info)) in foreign.enumerated() {
                    // It comes out at its tab-window size, the same on every display (SPEC §7).
                    let size = TabLane.revealSize(tabWindowSize(of: id), minimum: outMinimum(of: id, on: info.key), visible: TabLane.outArea(visible: host.visibleFrame))
                    let tab = arranged.rects[index]
                    let mark = marks[index]
                    next[MirrorKey(window: id, host: host.identity.key)] = MirrorTab(
                        tab: tab, out: TabLane.reveal(tab: mark?.member ?? tab, size: size, lane: home.lane, side: .left, visible: TabLane.outArea(visible: host.visibleFrame)),
                        group: mark)
                }
            }
        }
        mirrorTabs = next
        // Reveal state that pointed at a mirror which no longer exists.
        for key in strips.keys {
            for id in revealedWindows(key) {
                guard let host = revealHost(key, id), next[MirrorKey(window: id, host: host)] == nil else { continue }
                endReveal(key, id)
                scheduleLayout(key)
            }
        }
        for (id, window) in shelved {
            if let origin = window.mirrorOrigin, next[MirrorKey(window: id, host: origin.host)] == nil { shelved[id]?.mirrorOrigin = nil }
        }
    }
}
