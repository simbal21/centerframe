import AppKit
import CenterFrameCore

/// The tabs' right-click menus and VoiceOver actions (SPEC §7 "Right-click", "Groups", "VoiceOver").
/// - A window's tab: New Group With ▸, Add to Group ▸, Desktops ▸, Put Window Back.
/// - A group tab: its members, Rename Group…, Ungroup (a group the user made).
/// - A member in an open fan: Remove from Group, Desktops ▸, Put Window Back.
extension TabLaneController {
    func tabMenu(_ tab: SideTab) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        if !tab.isMirror {
            let partners = units(inLane: tab.laneKey).filter { $0.group == nil && $0.first.window != tab.window }
            if !partners.isEmpty {
                let item = NSMenuItem(title: "New Group With", action: nil, keyEquivalent: "")
                item.submenu = submenu(partners.map { partner in
                    let look = face(of: partner.first)
                    return ActionMenuItem(look.name, image: Self.small(look.icon)) { [weak self] in
                        self?.shelves.joinTabGroup(partner.first.window, onto: tab.window)
                    }
                })
                menu.addItem(item)
            }
            let groups = units(inLane: tab.laneKey).filter { if case .user = $0.group?.id { return true } else { return false } }
            if !groups.isEmpty {
                let item = NSMenuItem(title: "Add to Group", action: nil, keyEquivalent: "")
                item.submenu = submenu(groups.compactMap { group in
                    guard case let .user(id)? = group.group?.id else { return nil }
                    return ActionMenuItem(groupName(group)) { [weak self] in self?.shelves.addToTabGroup(tab.window, group: id) }
                })
                menu.addItem(item)
            }
            if menu.numberOfItems > 0 { menu.addItem(.separator()) }
        }
        menu.addItem(desktopsItem(for: tab.window))
        menu.addItem(.separator())
        menu.addItem(putBackItem(tab))
        return menu
    }

    func tabActions(_ tab: SideTab) -> [NSAccessibilityCustomAction] {
        [NSAccessibilityCustomAction(name: "Put Window Back") { [weak self] in
            self?.shelves.putBack(tab)
            return true
        }]
    }

    func groupMenu(_ group: GroupKey) -> NSMenu? {
        guard let item = items.first(where: { $0.key == .group(group) }) else { return nil }
        let menu = NSMenu()
        menu.autoenablesItems = false
        for member in item.tabs {
            let look = face(of: member)
            menu.addItem(ActionMenuItem(look.name, image: Self.small(look.icon)) { [weak self] in self?.tabClicked(member) })
        }
        if case let .user(id) = group.id, !group.mirror {
            menu.addItem(.separator())
            menu.addItem(ActionMenuItem("Rename Group…") { [weak self] in self?.beginRename(group) })
            menu.addItem(ActionMenuItem("Ungroup") { [weak self] in self?.shelves.ungroupTabs(id) })
        }
        return menu
    }

    /// VoiceOver: a group tab is a button "<name>, group of N windows"; press pins the fan open
    /// (or closes it), "Open" pins it open.
    func groupActions(_ group: GroupKey) -> [NSAccessibilityCustomAction] {
        var actions = [NSAccessibilityCustomAction(name: "Open") { [weak self] in
            if self?.isFanPinned(group) == false { self?.toggleFanPin(group) }
            return true
        }]
        if case let .user(id) = group.id, !group.mirror {
            actions.append(NSAccessibilityCustomAction(name: "Rename") { [weak self] in
                self?.beginRename(group)
                return true
            })
            actions.append(NSAccessibilityCustomAction(name: "Ungroup") { [weak self] in
                self?.shelves.ungroupTabs(id)
                return true
            })
        }
        return actions
    }

    func memberMenu(_ tab: SideTab) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        if case .user? = tab.group?.id, !tab.isMirror {
            menu.addItem(ActionMenuItem("Remove from Group") { [weak self] in self?.shelves.leaveTabGroup(tab.window) })
            menu.addItem(.separator())
        }
        menu.addItem(desktopsItem(for: tab.window))
        menu.addItem(.separator())
        menu.addItem(putBackItem(tab))
        return menu
    }

    func memberActions(_ tab: SideTab) -> [NSAccessibilityCustomAction] {
        var actions = tabActions(tab)
        if case .user? = tab.group?.id, !tab.isMirror {
            actions.append(NSAccessibilityCustomAction(name: "Remove from Group") { [weak self] in
                self?.shelves.leaveTabGroup(tab.window)
                return true
            })
        }
        return actions
    }

    /// "Put Window Back": the window becomes a normal window where it would come out of its tab:
    /// beside it, on the tab's own display, inside its usable area.
    private func putBackItem(_ tab: SideTab) -> NSMenuItem {
        ActionMenuItem("Put Window Back", image: NSImage(systemSymbolName: "macwindow", accessibilityDescription: nil)) { [weak self] in
            self?.shelves.putBack(tab)
        }
    }

    /// "Desktops ▸", like the Dock's Options menu: where the window's tab shows. "Not on this
    /// desktop" is offered only while the tab would still show on another known desktop, and
    /// "only on this desktop" only when this desktop is known: a tab hidden on every desktop would
    /// leave its window with nothing on screen to find it by (the hard rule). With the MacBook
    /// alone none can be chosen: a tab shows on its window's own desktop there.
    private func desktopsItem(for id: CGWindowID) -> NSMenuItem {
        let current = desktops.mode(of: id)
        var allowed = (everywhere: false, limit: false, hide: false)
        if shelves.tabMode == .everywhere {
            desktops.noteSpace(force: true)
            allowed = (true, desktops.canLimitToHere, desktops.canHideHere(id))
        }
        let entries: [(title: String, mode: TabDesktopMode, enabled: Bool)] = [
            ("All Desktops", .all, allowed.everywhere),
            ("This Desktop Only", .onlyHere, allowed.limit),
            ("Not on This Desktop", .hiddenHere, allowed.hide),
        ]
        let choices = entries.map { entry in
            let item = ActionMenuItem(entry.title) { [weak self] in
                if self?.desktops.set(entry.mode, for: id) == false { NSSound.beep() }
                self?.applyDesktopVisibility()
            }
            item.state = entry.mode == current ? .on : .off
            item.isEnabled = entry.enabled
            if !entry.enabled {
                item.toolTip = allowed.everywhere ? "Visit another desktop first, so CenterFrame knows where else the tab can show."
                    : "With the MacBook alone, a tab shows on its window's own desktop."
            }
            return item
        }
        let item = NSMenuItem(title: "Desktops", action: nil, keyEquivalent: "")
        item.submenu = submenu(choices)
        return item
    }

    private func submenu(_ items: [NSMenuItem]) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        for item in items { menu.addItem(item) }
        return menu
    }

    private static func small(_ icon: NSImage) -> NSImage? {
        let copy = icon.copy() as? NSImage
        copy?.size = NSSize(width: 16, height: 16)
        return copy
    }
}

/// A menu item that runs a closure (it keeps the closure itself; a menu item's target is weak).
@MainActor
final class ActionMenuItem: NSMenuItem {
    private let handler: @MainActor () -> Void

    init(_ title: String, image: NSImage? = nil, handler: @escaping @MainActor () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
        // An app's icon tells which window an item means (MACOS.md fact 163): shown on macOS 27 too.
        self.image = image
        if image != nil { keepImageVisible() }
    }

    required init(coder: NSCoder) { fatalError("not used") }

    @objc private func fire() { handler() }
}
