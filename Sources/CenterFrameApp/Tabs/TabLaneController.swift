import AppKit
import CenterFrameCore

/// The tab panels (SPEC §7, §8): one `SideTabPanel` per window waiting out of sight, in its
/// strip's lane near the outer edge (and a mirror in every other managed display's left lane),
/// or one per tab group (SPEC §7 "Groups": the user's groups and the automatic "More"; with the
/// MacBook alone one per desktop its members' tabs stand on). Hovering a tab brings its window
/// out beside the lane (`ShelfController`); leaving sends it back (`ShelfMouse`); hovering a
/// group tab opens its fan (`TabGroupFans`). Which tabs exist is the shelf's
/// (`ShelfController.sideTabs`); this class only shows them. What a tab does on hover, click,
/// drag and right-click is in `TabActions` and `TabMenus`, reordering and grouping by drag in
/// `TabReorder`, auto-hide in `TabTucker`, which panel shows on which desktop in `TabPanelDesktops`.
@MainActor
final class TabLaneController {
    let model: AppModel
    let shelves: ShelfController

    /// A window's tab: a window has one in its own strip's lane and a mirror in every other
    /// display's left lane, never two in one lane.
    struct TabKey: Hashable {
        let window: CGWindowID
        let host: String
    }
    /// A group tab: which group, in which lane, the lane's own tabs or the mirrors, and (only the
    /// MacBook) on which desktop: a group tab stands once on every desktop its members' tabs
    /// would stand on, like a window's tab (`TabDisplays.panelDesk`). nil with a second display.
    struct GroupKey: Hashable {
        let id: TabGroupID
        let lane: ShelfKey
        let mirror: Bool
        let desk: Int?
    }
    enum PanelKey: Hashable {
        case tab(TabKey)
        case group(GroupKey)
    }
    /// One tab in a lane: a window's, or a group's (its members in member order).
    struct LaneItem {
        let key: PanelKey
        let tabs: [SideTab]
        var first: SideTab { tabs[0] }
        var rect: ScreenRect { first.tab }
        var laneKey: ShelfKey { first.laneKey }
        var group: GroupKey? { if case let .group(key) = key { return key } else { return nil } }
    }

    func tabKey(_ tab: SideTab) -> TabKey { TabKey(window: tab.window, host: tab.host) }

    /// The panel a tab shows in: its own, or the group tab it is a member of.
    func panelKey(of tab: SideTab) -> PanelKey { itemKeys[tabKey(tab)] ?? freshKey(of: tab) }

    /// The panel a tab belongs in now (only the MacBook: a member's group tab on its desktop).
    private func freshKey(of tab: SideTab) -> PanelKey {
        guard let group = tab.group else { return .tab(tabKey(tab)) }
        let desk = shelves.tabMode == .ownDesktop
            ? desktops.groupDesk(of: tab.window, onScreenNow: WindowServer.isOnScreen(tab.window)) : nil
        return .group(GroupKey(id: group.id, lane: tab.laneKey, mirror: tab.isMirror, desk: desk))
    }

    var panels: [PanelKey: SideTabPanel] = [:]
    /// The tabs as of the last refresh (one per window and lane), the lane items they make, the
    /// panel each tab shows in, and the frame each panel is heading for.
    var lastTabs: [SideTab] = []
    var items: [LaneItem] = []
    private var itemKeys: [TabKey: PanelKey] = [:]
    /// What each tab says: its app's name, told apart from that app's other tabs in its lane.
    private var labels: [TabKey: TabNames.Label] = [:]
    var targets: [PanelKey: CGRect] = [:]
    /// Panels ordered in on their own desktop (only the MacBook: panels do not join all Spaces
    /// then); the watchdog counts their windows as reachable from other desktops.
    var orderedOnOwnDesktop: Set<PanelKey> = []
    /// How the panels are set up now (join all Spaces, or stay on their own desktop).
    var panelMode: TabDisplays.Mode?

    /// A tab being dragged up or down (`TabReorder`), and the neighbours' places meanwhile.
    var drag: TabDragSession?
    var dragFrames: [PanelKey: CGRect] = [:]
    /// A pinned tab being dragged carries its window along (and pushes the other pinned ones).
    var pinnedDrag: PinnedDragSession?
    let carry: PinnedCarry
    /// An app opened from anywhere whose tab is on another desktop: until when it still opens
    /// once macOS switched there (`TabFromAnywhere`).
    var pendingOpen: (pid: pid_t, until: Double, known: Set<CGWindowID>, previous: pid_t?)?
    /// What was seen that tells who brought an app to the front (a Dock item or window clicked,
    /// the wallpaper clicked, an app that left, a desktop change); ⌘-Tab and ⌘W/⌘M come from the
    /// key tap (`TabFromAnywhere`).
    var openClues = AppOpen.Clues()
    /// The app in front now, and the one before it (`TabFromAnywhere`).
    var frontApp: pid_t? = NSWorkspace.shared.frontmostApplication?.processIdentifier
    var previousFrontApp: pid_t?
    /// The latest left mouse-down landed on an ordinary window (`leftReleased`).
    var lastDownOnWindow = false
    /// Open fans (`TabGroupFans`) and their pending closes; per display, the fan a click pinned
    /// open (displays never touch each other's fans, SPEC §7 "Groups").
    var fans: [GroupKey: GroupFanPanel] = [:]
    var fanCloseTasks: [GroupKey: Task<Void, Never>] = [:]
    var pinnedFans: [String: GroupKey] = [:]
    /// Per display, while a fan is open there: where its lane's other tabs stand to make room,
    /// and those that step aside past the edge (`TabGroupFan.makeRoom`).
    var fanRooms: [String: FanRoom] = [:]
    struct FanRoom {
        var frames: [PanelKey: CGRect] = [:]
        var aside: Set<PanelKey> = []
    }
    /// Members lifted out of a fan and let go in the lane: the stand-in tab becomes the window's
    /// own tab once the layout made it.
    var ghosts: [CGWindowID: SideTabPanel] = [:]
    /// A member being dragged out of a fan, per group: its stand-in tab (owned here, so it is
    /// always cleaned up, whatever happens to the fan or the member's view meanwhile).
    var lifts: [GroupKey: (window: CGWindowID, ghost: SideTabPanel)] = [:]
    /// Fans held open until a picture has poured into one of their members.
    var pourHolds: [GroupKey: Date] = [:]
    let rename = GroupRename()
    /// The group whose name is being edited.
    var renaming: GroupKey?

    let tucker: TabTucker
    /// Tabs on all desktops: per-window choice (probe panels) and the Space watcher.
    let desktops = TabDesktops()
    private var workspaceObservers: [NSObjectProtocol] = []
    private var ownWindowObserver: NSObjectProtocol?
    /// Called when the tabs may have changed (refresh, desktop visibility): the safety check follows.
    var onTabsChanged: (() -> Void)?
    /// What follows the mouse may have changed (`needsMouseMoves`).
    var onMouseNeedChanged: (() -> Void)?

    init(model: AppModel, shelves: ShelfController) {
        self.model = model
        self.shelves = shelves
        tucker = TabTucker(model: model)
        carry = PinnedCarry(shelves: shelves)
        tucker.tabs = { [weak self] in self?.lastTabs ?? [] }
        tucker.isShelved = { [weak shelves] in shelves?.isShelved($0) ?? false }
        tucker.isDragging = { [weak self] key in
            guard let self else { return false }
            return self.items.contains { $0.laneKey == key && self.panels[$0.key]?.isDragging == true }
        }
        tucker.holdsOut = { [weak self] key in self?.fans.contains { $0.key.lane == key && $0.value.isOpen } ?? false }
        tucker.showsFullScreen = { [weak shelves] in shelves?.isAlone == true && AppDesktop.isFullScreen() }
        tucker.isOnOtherDesktop = { [weak shelves] in shelves?.isOnOtherDesktop($0) ?? false }
        tucker.onChange = { [weak self] in self?.slide() }
        tucker.fullScreen.ask = { [worker = shelves.worker] pid, id, frame in await worker.isFullScreen(pid: pid, windowID: id, frame: frame) }
        shelves.onChange = { [weak self] in self?.refresh() }
        // A picture flows into or out of a tab only once the tab is fully there (untucked, in front).
        shelves.prepareTab = { [weak self] id, host in await self?.prepareTab(for: id, host: host) }
        shelves.showsTabHere = { [weak self] in self?.desktops.isVisible($0) ?? true }
        shelves.pourTarget = { [weak self] id, host in self?.pourTarget(for: id, host: host) }
        shelves.revealArea = { [weak self] tab in self?.revealArea(of: tab) ?? tab.tab }
        rename.onActivate = { [weak shelves] pid in shelves?.noteOwnActivation(pid) }
        desktops.noteSpace()
        let center = NSWorkspace.shared.notificationCenter
        // A window coming to the front, hiding or showing may cover the lane: look then.
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.didHideApplicationNotification,
                     NSWorkspace.didUnhideApplicationNotification] {
            workspaceObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.tucker.requestCheck(after: 0.15) }
            })
        }
        // An app whose windows all wait behind tabs came to the front: its tab opens (`TabFromAnywhere`).
        workspaceObservers.append(center.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            let pid = app.processIdentifier
            MainActor.assumeIsolated { self?.appActivated(pid) }
        })
        // macOS brings the next app to the front by itself after these: never the user's choice.
        // macOS often tells it only after the next app's activation (`AppOpen.Clues.appLeft`).
        for name in [NSWorkspace.didTerminateApplicationNotification, NSWorkspace.didHideApplicationNotification] {
            workspaceObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                let pid = app?.processIdentifier ?? 0
                let regular = app.map { $0.activationPolicy == .regular } ?? true
                MainActor.assumeIsolated { self?.appLeft(pid, regular: regular) }
            })
        }
        workspaceObservers.append(center.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                Log.tabs.notice("desktop changed")
                self?.openClues.desktopChanged = ProcessInfo.processInfo.systemUptime
                // Full screen in or out always switches Space: ask every window again (fact 180).
                self?.tucker.fullScreen.spaceChanged()
                self?.desktopChanged()
                // Tucked at once in full screen, never seen over a video.
                if let self, self.shelves.isAlone, AppDesktop.isFullScreen() { self.tucker.checkNow() }
                // The window server may report the new Space a moment late: look again (fact 32).
                Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .milliseconds(300))
                    self?.desktopChanged()
                    // Covered or not on this desktop: tabs tuck or come back now, not once the mouse rests.
                    self?.tucker.checkNow()
                    // An app opened from anywhere whose tab waited for macOS to switch here
                    // (only once the new desktop is surely told).
                    self?.openTabWaitingForDesktop()
                    // An app going full screen fills its new Space only after its animation:
                    // look once more, so its lanes tuck before the 2 s timer would (fact 180).
                    try? await Task.sleep(for: .milliseconds(700))
                    // Asked again: an answer read mid-animation may still have been the old one.
                    self?.tucker.fullScreen.spaceChanged()
                    self?.tucker.checkNow()
                }
            }
        })
        watchOwnWindowsClosing()
    }

    /// One of CenterFrame's own windows (Settings, setup) closes: macOS brings the next app forward.
    private func watchOwnWindowsClosing() {
        ownWindowObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: nil, queue: .main
        ) { [weak self] note in
            let window = note.object as? NSWindow
            MainActor.assumeIsolated {
                guard let window, window.styleMask.contains(.titled) else { return }
                self?.openClues.ownWindowClosed = ProcessInfo.processInfo.systemUptime
            }
        }
    }

    /// No tabs, e.g. when the Accessibility permission was taken away.
    func stop() {
        if !panels.isEmpty { Log.tabs.notice("all \(self.panels.count, privacy: .public) panel(s) removed") }
        endRename(save: true, restoreFocus: true)
        removeAllPanels()
        panelMode = nil
        desktops.clearAll()
        forgetLaneState()
    }

    /// No tabs left: auto-hide, open fans and panel goals start over.
    private func forgetLaneState() {
        tucker.reset()
        closeAllFans(animated: false)
        lastTabs = []
        items = []
        itemKeys = [:]
        labels = [:]
        targets.removeAll()
    }

    static func describe(_ key: PanelKey) -> String {
        switch key {
        case let .tab(tab): return "window \(tab.window)"
        case let .group(group): return "group \(group.id)" + (group.desk.map { " on desktop \($0)" } ?? "")
        }
    }

    /// The lane items of `tabs`: a window's tab each, and one per group and desktop (members in
    /// member order).
    private func makeItems(_ tabs: [SideTab]) -> [LaneItem] {
        var result: [LaneItem] = []
        var groupAt: [GroupKey: Int] = [:]
        var members: [GroupKey: [SideTab]] = [:]
        for tab in tabs {
            switch freshKey(of: tab) {
            case let .group(group):
                if groupAt[group] == nil {
                    groupAt[group] = result.count
                    result.append(LaneItem(key: .group(group), tabs: [tab]))
                }
                members[group, default: []].append(tab)
            case let key:
                result.append(LaneItem(key: key, tabs: [tab]))
            }
        }
        for (group, index) in groupAt {
            let sorted = (members[group] ?? []).sorted { ($0.group?.position ?? 0) < ($1.group?.position ?? 0) }
            result[index] = LaneItem(key: .group(group), tabs: sorted)
        }
        return result
    }

    /// Each tab's label among the tabs of its lane (group members included), in lane order
    /// (`TabNames`: the app's name; several tabs of one app told apart by their titles).
    private func makeLabels(_ tabs: [SideTab]) -> [TabKey: TabNames.Label] {
        var result: [TabKey: TabNames.Label] = [:]
        for lane in Set(tabs.map(\.laneKey)) {
            let mine = tabs.filter { $0.laneKey == lane }
                .sorted { ($0.tab.minY, $0.own.minY, $0.window) < ($1.tab.minY, $1.own.minY, $1.window) }
            let entries = mine.map { TabNames.Entry(app: "\($0.pid)", appName: SideTabPanel.appName(of: $0), title: $0.title) }
            for (tab, label) in zip(mine, TabNames.labels(entries)) { result[tabKey(tab)] = label }
        }
        return result
    }

    /// What a window's tab shows and says.
    func face(of tab: SideTab) -> SideTabPanel.Face { SideTabPanel.face(of: tab, label: labels[tabKey(tab)]) }

    /// Brings the panels in line with the shelf's tabs: makes, moves and removes panels.
    func refresh() {
        defer {
            onTabsChanged?()
            onMouseNeedChanged?()
        }
        guard model.isTrusted else {
            stop()
            return
        }
        let remade = switchModeIfNeeded()
        // The active desktop first: a group tab's desktop is told by it.
        desktops.noteSpace()
        let wanted = shelves.sideTabs()
        desktops.prune(keeping: Set(wanted.map(\.window)), members: Set(wanted.filter { $0.group != nil }.map(\.window)))
        let wantedItems = makeItems(wanted)
        let keys = Set(wantedItems.map(\.key))
        for key in panels.keys where !keys.contains(key) {
            Log.tabs.notice("\(Self.describe(key), privacy: .public): tab removed")
            removePanel(key)
        }
        model.releaseIdleAdoptedDisplays(keys: Set(wanted.map(\.key.display)).union(shelves.displaysInUse))
        let placedBefore = Dictionary(items.map { ($0.key, $0.rect) }, uniquingKeysWith: { first, _ in first })
        let mouse = NSEvent.mouseLocation
        lastTabs = wanted
        items = wantedItems
        itemKeys = Dictionary(wantedItems.flatMap { item in item.tabs.map { (tabKey($0), item.key) } }, uniquingKeysWith: { first, _ in first })
        labels = makeLabels(wanted)
        if wanted.isEmpty { forgetLaneState() }
        let mode = shelves.tabMode
        var created = false
        for item in wantedItems {
            let key = item.key
            // Only the MacBook: a panel stays on the desktop it is ordered in on, so a new one is
            // made only on the desktop it stands on (a window's tab: its window's; a group tab: its
            // members'). (Otherwise the hard rule's watchdog brings the window back.) In doubt the
            // panel is made here: a parked window can report "not on screen" on its own desktop
            // (right after wake, device log 2026-11-04), and a window without a tab anywhere would
            // be brought back by the watchdog (fact 131).
            if panels[key] == nil, mode == .ownDesktop, !standsHere(item) {
                Log.tabs.notice("\(Self.describe(key), privacy: .public) stands on another desktop; its tab is made there")
                continue
            }
            var isNew = panels[key] == nil
            let panel = panels[key] ?? {
                // A member let go in the lane: its stand-in becomes its tab and glides home.
                if item.group == nil, let ghost = ghosts.removeValue(forKey: item.first.window) {
                    ghost.ignoresMouseEvents = false
                    panels[key] = ghost
                    isNew = false
                    return ghost
                }
                let panel = SideTabPanel(allSpaces: mode == .everywhere)
                panels[key] = panel
                created = true
                Log.tabs.notice("\(Self.describe(key), privacy: .public) created for \(String(describing: item.first.side), privacy: .public)")
                if !remade, item.group == nil, !item.first.isMirror { Self.announce(item.first) }
                return panel
            }()
            connect(panel, to: item)
            // Its label follows its title and the lane's other tabs of the same app.
            if item.group == nil { panel.showTab(face(of: item.first), side: item.first.side, isMirror: item.first.isMirror) }
            let frame = targetFrame(for: item)
            // A tab that appears or is moved under the resting mouse (a window just put into it
            // from the drop box) opens only after the mouse has left it and come back (SPEC §7).
            if isNew || placedBefore[key] != item.rect, frame.contains(mouse) { panel.waitForExit() }
            // A new tab slides in from the edge; a moved one glides on a spring.
            var slideIn = false
            if targets[key] != frame {
                targets[key] = frame
                if isNew, shouldShow(item), !Motion.reduceMotion {
                    panel.setFrame(entryFrame(for: item) ?? frame, display: false)
                    slideIn = true
                } else if isNew || !panel.isVisible {
                    panel.setFrame(frame, display: false)
                } else if !panel.isDragging {
                    panel.glide(to: frame)
                }
            }
            panel.setOut(item.group == nil && item.first.isOut)
            panel.setPinned(item.group.map(isFanPinned) ?? item.first.isPinned)
            panel.travel = travel(for: item)
            panel.setTuck(fade: shouldFade(item), animated: !isNew)
            if shouldShow(item) {
                if !panel.isVisible { orderIn(item, panel) }
            } else if panel.isVisible {
                orderOut(key, panel)
            }
            if slideIn { panel.glide(to: frame) }
        }
        dropStaleGhosts()
        // The group being renamed went: the field goes with it.
        if let renaming, !wantedItems.contains(where: { $0.key == .group(renaming) }) { endRename(save: false, restoreFocus: true) }
        refreshFans()
        tucker.watch(model.isTrusted && panels.values.contains { $0.isVisible })
        if created { tucker.requestCheck(after: 0.3) }
    }

    /// VoiceOver says when a window went behind a tab ("Mail moved to a tab"); nothing is said
    /// when the panels are only made again.
    private static func announce(_ tab: SideTab) {
        guard NSWorkspace.shared.isVoiceOverEnabled else { return }
        let name = NSRunningApplication(processIdentifier: tab.pid)?.localizedName ?? "A window"
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: "\(name) moved to a tab", .priority: NSAccessibilityPriorityLevel.medium.rawValue])
    }

    /// Called by the shelf right before a window's picture flows into (or out of) its tab: the
    /// tab must be fully there first. A tucked lane is called back (it tucks again afterwards if
    /// it is still covered), the panel is ordered in and to the front, and the picture waits for
    /// the slide-in to land, at most `maxWait`. The pictures sit below the tab panels
    /// (`Motion.pictureLevel` < `Motion.tabLevel`), so the picture goes under the tab, never over
    /// it. Nothing here moves a window.
    private func prepareTab(for id: CGWindowID, host: String?, maxWait: TimeInterval = 0.3) async {
        guard let tab = tab(of: id, host: host), model.isTrusted, let item = items.first(where: { $0.key == panelKey(of: tab) }),
              let panel = panels[item.key], shouldShow(item) else { return }
        tucker.untuckForPicture(tab.laneKey)
        if !panel.isVisible { orderIn(item, panel) }
        panel.orderFrontRegardless()
        if let group = item.group, let fan = fans[group], fan.isOpen { fan.order(.below, relativeTo: panel.windowNumber) }
        let deadline = Date().addingTimeInterval(maxWait)
        while Date() < deadline, let goal = targets[item.key], !Self.isNear(panel.frame, goal) {
            try? await Task.sleep(for: .milliseconds(16))
        }
    }

    /// A window's tab in the lane its picture uses: the mirror on `host`, else its own.
    func tab(of id: CGWindowID, host: String?) -> SideTab? {
        lastTabs.first(where: { $0.window == id && (host == nil ? !$0.isMirror : $0.host == host) }) ?? lastTabs.first(where: { $0.window == id })
    }

    /// Whether something here follows the mouse right now (`ShelfMouse` listens to mouse moves only
    /// then): an open fan, a lane called back, a tab that waits for the mouse to leave it.
    var needsMouseMoves: Bool {
        tucker.needsMouseMoves || fans.values.contains(where: \.isOpen) || panels.values.contains(where: \.waitsForExit)
    }

    /// The mouse, from `ShelfMouse`'s one global monitor: auto-hide and open fans follow it.
    func mouseMoved(to point: ScreenPoint) {
        if !fans.isEmpty { watchFans(mouse: point) }
        let mouse = NSEvent.mouseLocation
        for panel in panels.values where panel.waitsForExit && !panel.frame.contains(mouse) { panel.mouseIsAway() }
        tucker.mouseMoved(to: point)
    }
}
