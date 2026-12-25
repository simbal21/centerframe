import AppKit
import CenterFrameCore

/// A display gone for good (missing longer than `DisplayPresence.goneAfter` while things were
/// calm; SPEC §9 "Sleep, lock and displays coming and going"): its windows behind tabs stay tabs.
/// They are carried to the MacBook's left lane (else another display's) and wait in that
/// display's hiding spot at their tab-window size; when their display is back they go back to the
/// shelf they came from. Its visible shelf windows were moved onto a remaining display by macOS:
/// they leave their shelf there, as ordinary windows. Where no display can hide the tabs, their
/// windows come back on screen (D7). The rules are the Core's `TabCarry`.
extension ShelfController {
    /// The displays that could take carried tabs into their left lane now.
    private func carryHosts() -> [TabCarry.Host] {
        model.displays.map { display in
            TabCarry.Host(key: display.identity.key, isBuiltIn: display.isBuiltIn, canHideLeft: canTakeTabs(display),
                          minX: display.frame.minX)
        }
    }

    /// Whether a display's left lane can hold tabs: its left strip exists (the MacBook is taken
    /// in for tabs when it is not switched on, SPEC §11) and windows can hide there.
    private func canTakeTabs(_ display: DisplayInfo) -> Bool {
        if display.isBuiltIn, !model.isManaged(display) { return canHideTabs(on: display) }
        guard model.isManaged(display), let strip = zone(for: ShelfKey(display: display.identity.key, side: .left)) else { return false }
        return canHide(strip: strip.rect, side: .left, on: display)
    }

    /// `gone`: displays missing for good. Called by `SystemTransitions` before everything is laid
    /// out again.
    func displaysGone(_ gone: Set<String>) {
        let keys = book.shelves.keys.filter { gone.contains($0.display) }
        guard !keys.isEmpty else { return }
        let host = TabCarry.host(among: carryHosts(), gone: gone)
        let hostKey = host.map { ShelfKey(display: $0, side: .left) }
        var bringBack: [CGWindowID] = []
        var carried = 0
        for key in keys {
            clearReveal(key)
            strips[key]?.laidOut = nil
            strips[key]?.newcomer = nil
            for member in book.members(of: key) {
                let id = member.window
                // A tab made on the gone display loses its tab state: an ordinary window again (released together, D7).
                switch TabCarry.fate(behindTab: shelved[id]?.tab != nil || ledger.isHidden(id), host: host,
                                     createdHere: TabCarry.createdHere(carriedFrom: shelved[id]?.carriedFrom != nil,
                                                                       goneIsBuiltIn: model.builtInKeys.contains(key.display))) {
                case .carry:
                    guard let hostKey else { continue }
                    carry(id, member: member, from: key, to: hostKey)
                    carried += 1
                case .bringBack:
                    bringBack.append(id)
                case .leave:
                    // On screen where macOS put it: an ordinary window now.
                    release(id)
                }
            }
        }
        if !bringBack.isEmpty { releaseTogether(bringBack) }
        Log.safety.notice("display gone: \(carried, privacy: .public) tab(s) carried to \(host ?? "nowhere", privacy: .public), \(bringBack.count, privacy: .public) back on screen")
        if let hostKey {
            if let display = display(withKey: hostKey.display), display.isBuiltIn, !model.isManaged(display) { model.adoptForTabs(display) }
            scheduleLayout(hostKey)
        }
        for key in keys where book.members(of: key).isEmpty { book.drop(key) }
        rebuildMirrors()
        saveRecord()
        onChange?()
    }

    /// Quitting while a display is missing only briefly: its windows behind tabs
    /// come back on screen on another display, and a relaunch would find them neither hidden nor
    /// on their shelf, and forget them. So they are carried first, by the same rules as for a
    /// display gone for good, and the record keeps them as carried tabs: the relaunch puts them
    /// behind their tab on the host, and they go home once their display is back. Its visible
    /// shelf windows are left as they are (macOS moved them; a relaunch finds them off their shelf).
    func carryBrieflyMissingBeforeQuit() {
        let missing = transitions.brieflyMissing
        let keys = book.shelves.keys.filter { missing.contains($0.display) }
        guard !keys.isEmpty, let host = TabCarry.host(among: carryHosts(), gone: missing) else { return }
        let hostKey = ShelfKey(display: host, side: .left)
        var carried = 0
        for key in keys {
            clearReveal(key)
            for member in book.members(of: key) where shelved[member.window]?.tab != nil || ledger.isHidden(member.window) {
                carry(member.window, member: member, from: key, to: hostKey)
                carried += 1
            }
        }
        if let display = display(withKey: host), display.isBuiltIn, !model.isManaged(display) { model.adoptForTabs(display) }
        for key in keys where book.members(of: key).isEmpty { book.drop(key) }
        Log.safety.notice("quit: \(carried, privacy: .public) tab(s) of a briefly missing display kept as carried to \(host, privacy: .public)")
        saveRecord()
    }

    /// Moves one window behind its tab onto another shelf, still behind a tab. A window carried
    /// before keeps the shelf it first came from.
    private func carry(_ id: CGWindowID, member: ShelfMember, from key: ShelfKey, to host: ShelfKey) {
        stopAnimation(id)
        let state = shelved[id]
        shelved[id]?.carriedFrom = state?.carriedFrom
            ?? ShelfRecord.CarriedFrom(display: key.display, side: key.side, columnTop: state?.columnTop, tabTop: state?.tabTop)
        // Its tab comes with the host's next layout, below the tabs there.
        shelved[id]?.tab = nil
        shelved[id]?.columnTop = nil
        shelved[id]?.tabTop = nil
        shelved[id]?.placed = nil
        shelved[id]?.wasOut = false
        shelved[id]?.mirrorOrigin = nil
        // It keeps its tab group: a group stands on one shelf, so its members are carried together.
        book.park(member, on: host)
        // It may stand visibly where macOS put it: still hidden for the rules (it never left its
        // shelf), and the host's layout puts it into the hiding spot.
        ledger.hide(id, on: host)
        awaitTab(id)
        Log.safety.notice("window \(id, privacy: .public) carried behind its tab from \(key.display, privacy: .public) to \(host.display, privacy: .public)")
    }

    /// Carried windows whose display is back (and calm): back to the shelf they came from, with
    /// their places there. Called every time things are calm again.
    func carryBack() {
        var carried: [UInt32: ShelfKey] = [:]
        for (id, window) in shelved { if let from = window.carriedFrom, book.shelf(of: id) != nil { carried[id] = from.key } }
        guard !carried.isEmpty else { return }
        var available: Set<ShelfKey> = []
        for key in Set(carried.values) {
            guard let display = display(withKey: key.display) else { continue }
            if display.isBuiltIn, !model.isManaged(display), key.side == .left, canHideTabs(on: display) { model.adoptForTabs(display) }
            if model.isManaged(display), zone(for: key) != nil { available.insert(key) }
        }
        let returns = TabCarry.returns(carried: carried, available: available)
        guard !returns.isEmpty else { return }
        var touched: Set<ShelfKey> = []
        for (id, home) in returns.sorted(by: { $0.key < $1.key }) {
            guard let now = book.shelf(of: id), let member = member(id), let from = shelved[id]?.carriedFrom else { continue }
            if isRevealed(now, id) { endReveal(now, id) }
            stopAnimation(id)
            shelved[id]?.carriedFrom = nil
            shelved[id]?.tab = nil
            shelved[id]?.columnTop = from.columnTop
            shelved[id]?.tabTop = from.tabTop
            shelved[id]?.placed = nil
            shelved[id]?.wasOut = false
            book.park(member, on: home)
            if ledger.isHidden(id) { ledger.hide(id, on: home) }
            awaitTab(id)
            touched.formUnion([now, home])
            Log.safety.notice("window \(id, privacy: .public) back to its shelf on \(home.display, privacy: .public)")
        }
        rebuildMirrors()
        saveRecord()
        // A group split by the carry back (members on different shelves now) keeps one lane.
        settleTabGroups()
        for key in touched { scheduleLayout(key) }
        onChange?()
    }

    /// A window just moved to another shelf behind its tab: the watchdog leaves it alone until
    /// the layout that places it there (at most `carryGrace`). Expired graces go here, so the
    /// list never grows.
    private func awaitTab(_ id: CGWindowID) {
        let now = ProcessInfo.processInfo.systemUptime
        awaitingTab = awaitingTab.filter { $0.value > now }
        awaitingTab[id] = now + Self.carryGrace
    }

    /// Windows the watchdog leaves alone for a moment: just carried (their new tab comes with the
    /// layout that places them), or on a display that is missing only briefly (their tab waits
    /// with it).
    var exemptFromWatchdog: Set<CGWindowID> {
        let now = ProcessInfo.processInfo.systemUptime
        let missing = transitions.brieflyMissing
        let waiting = ledger.hidden.filter { missing.contains($0.value.display) }.map(\.key)
        return Set(awaitingTab.filter { $0.value > now }.keys).union(waiting)
    }
}
