import AppKit
import CenterFrameCore

/// Per-window desktop choice for the tabs (SPEC §7 "Tabs and desktops", MACOS.md fact 52), public API only.
///
/// macOS offers no public way to ask "which Space is this?". So the app learns the desktops it
/// has been on with *probe panels*: a tiny invisible panel is left on every desktop we see
/// (deliberately without `canJoinAllSpaces`, so it stays where it was ordered). A probe's
/// `isOnActiveSpace` says whether the active Space is that one, which gives each desktop a
/// number. Choices are stored in those numbers (`TabDesktopChoice`, pure and tested in Core), and
/// the safety rule is enforced there: a tab may be hidden on a desktop only while it still shows
/// on another *known* desktop, so a tab is never hidden everywhere. In memory only: after a
/// restart every tab is on all desktops again. No private API (DECISIONS D6).
@MainActor
final class TabDesktops {
    private var probes: [Int: NSPanel] = [:]
    private var nextProbe = 0
    /// A probe that cannot be placed (a full-screen Space) is not retried more than once a second.
    private var lastAttempt = Date.distantPast
    private var choices: [CGWindowID: TabDesktopChoice] = [:]
    /// Only the MacBook (a tab lives on its window's desktop): the desktop each window behind a
    /// tab was last seen on, noted only when the window server lists it on screen AND its tab
    /// panel is on the active desktop (both say "here"). Never from a "not on screen": a parked
    /// window can report that on its own desktop (MACOS.md fact 131).
    private var seenOn: [CGWindowID: Int] = [:]
    /// Only the MacBook: the desktop a group member's group tab was first ordered in on while its
    /// window's desktop was not known. Its group tab keeps standing there, as a window's tab panel
    /// stays on the desktop it was ordered in on (`TabDisplays.panelDesk`).
    private var placedOn: [CGWindowID: Int] = [:]

    /// The desktops seen so far (a full-screen Space whose probe could not be placed is not one).
    private var knownSpaces: Set<Int> { Set(probes.keys) }

    /// The number of the active desktop; nil when it cannot be told (nothing placed there yet).
    private var currentSpace: Int? { probes.filter { $0.value.isOnActiveSpace }.keys.min() }

    /// Call after a Space change (and once at start): makes sure the active desktop has a probe,
    /// and folds probes that turned out to be on the same desktop (after desktops were merged).
    func noteSpace(force: Bool = false) {
        let here = probes.filter { $0.value.isOnActiveSpace }.keys.sorted()
        if here.isEmpty, force || Date().timeIntervalSince(lastAttempt) > 1 {
            lastAttempt = Date()
            let probe = Self.makeProbe()
            if probe.isOnActiveSpace {
                probes[nextProbe] = probe
                nextProbe += 1
            } else {
                // Could not be placed on this desktop (e.g. a full-screen Space): forget it.
                probe.orderOut(nil)
            }
        } else if here.count > 1, let keep = here.first {
            for other in here.dropFirst() {
                probes.removeValue(forKey: other)?.orderOut(nil)
                for (id, choice) in choices { choices[id] = choice.merging(other, into: keep) }
                for (id, space) in seenOn where space == other { seenOn[id] = keep }
                for (id, space) in placedOn where space == other { placedOn[id] = keep }
            }
        }
        sanitize()
    }

    /// A desktop that went away (its probe moved elsewhere) can leave a choice that shows
    /// nowhere; such a choice goes back to "all desktops".
    private func sanitize() {
        let known = knownSpaces
        for (id, choice) in choices {
            let fixed = choice.sanitized(among: known)
            if fixed != choice { choices[id] = fixed.mode == .all ? nil : fixed }
        }
    }

    func choice(of id: CGWindowID) -> TabDesktopChoice { choices[id] ?? TabDesktopChoice() }

    func mode(of id: CGWindowID) -> TabDesktopMode { choice(of: id).mode }

    /// Whether the tab shows on the active desktop by the user's choice.
    func isVisible(_ id: CGWindowID) -> Bool { choice(of: id).isShown(on: currentSpace) }

    /// Whether "not on this desktop" can be chosen here now (it must leave the tab elsewhere).
    func canHideHere(_ id: CGWindowID) -> Bool {
        guard let here = currentSpace else { return false }
        return choice(of: id).canHide(on: here, among: knownSpaces)
    }

    /// Whether "only on this desktop" can be chosen here now (the desktop must be known).
    var canLimitToHere: Bool { currentSpace != nil }

    /// Applies a choice for the active desktop. Refused choices (a tab that would show nowhere,
    /// or a desktop that cannot be told) change nothing and return false.
    @discardableResult
    func set(_ mode: TabDesktopMode, for id: CGWindowID) -> Bool {
        noteSpace()
        switch mode {
        case .all:
            choices[id] = nil
        case .onlyHere:
            guard let here = currentSpace else { return false }
            choices[id] = TabDesktopChoice(onlySpace: here)
        case .hiddenHere:
            guard let here = currentSpace, canHideHere(id) else { return false }
            choices[id] = choice(of: id).hiding(on: here)
        }
        return true
    }

    /// For the watchdog (see `TabSpaces.countsAsVisible`): a tab the user's choice hides on this
    /// desktop is no lost window while it shows on another known desktop.
    func countsAsVisible(_ id: CGWindowID, tabOnScreenHere: Bool) -> Bool {
        TabSpaces.countsAsVisible(choice(of: id), current: currentSpace, known: knownSpaces, tabOnScreenHere: tabOnScreenHere)
    }

    /// The window is on the active desktop (its caller checked both the window server and the
    /// tab panel): remembered as its desktop.
    func noteSeenHere(_ id: CGWindowID) {
        guard let here = currentSpace else { return }
        seenOn[id] = here
    }

    /// Which desktop a window behind a tab is on, as far as can be told (`TabDisplays.membership`).
    func membership(of id: CGWindowID, onScreenNow: Bool) -> TabDisplays.Membership {
        TabDisplays.membership(onScreenNow: onScreenNow, remembered: seenOn[id], current: currentSpace, known: knownSpaces)
    }

    /// Only the MacBook: the desktop whose group tab shows this member (`TabDisplays.panelDesk`).
    func groupDesk(of id: CGWindowID, onScreenNow: Bool) -> Int? {
        TabDisplays.panelDesk(onScreenNow: onScreenNow, seen: seenOn[id], placed: placedOn[id], current: currentSpace, known: knownSpaces)
    }

    /// The number of the active desktop, nil when it cannot be told.
    var activeDesk: Int? { currentSpace }

    /// A member's group tab was ordered in on the active desktop: unless its window's desktop is
    /// known, the member keeps standing there.
    func notePlacedHere(_ id: CGWindowID) {
        guard placedOn[id] == nil, let here = currentSpace else { return }
        placedOn[id] = here
    }

    /// Forget windows that have no tab any more, and where tabs that are no longer group members
    /// were placed.
    func prune(keeping ids: Set<CGWindowID>, members: Set<CGWindowID>) {
        for id in choices.keys where !ids.contains(id) { choices[id] = nil }
        for id in seenOn.keys where !ids.contains(id) { seenOn[id] = nil }
        for id in placedOn.keys where !members.contains(id) { placedOn[id] = nil }
    }

    /// The panels are made again (the tab mode changed) or all removed: choices and the
    /// remembered desktops start over (a window may have hopped desktops meanwhile).
    func clearAll() {
        choices.removeAll()
        seenOn.removeAll()
        placedOn.removeAll()
    }

    /// 1x1, invisible, click-through. No `canJoinAllSpaces`: it stays on the Space it was ordered
    /// onto. `fullScreenAuxiliary` lets it exist on a full-screen Space too.
    private static func makeProbe() -> NSPanel {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 1, height: 1),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.alphaValue = 0
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .none
        panel.level = .normal
        panel.collectionBehavior = [.transient, .ignoresCycle, .fullScreenAuxiliary]
        panel.setFrameOrigin(NSPoint(x: NSScreen.main?.frame.minX ?? 0, y: NSScreen.main?.frame.minY ?? 0))
        panel.orderFrontRegardless()
        return panel
    }
}
