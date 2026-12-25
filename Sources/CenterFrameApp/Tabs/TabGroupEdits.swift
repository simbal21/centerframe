import AppKit
import CenterFrameCore

/// Tab groups the user makes (SPEC §7 "Groups"): a tab dropped onto another, "New Group With",
/// "Add to Group", a member dragged out of the fan, "Ungroup", "Rename Group…". The membership
/// rules are the Core's `TabGroupBook`; this keeps the shelves laid out after each edit and the
/// groups in their own file (`tab-groups.json`, same boot only), never in the shelf record.
extension ShelfController {
    private var tabGroupsURL: URL { model.supportDirectory.appendingPathComponent(TabGroupFile.fileName) }

    /// At launch, before the record brings the shelves back: the groups of this boot, with
    /// windows the window server no longer knows dropped.
    func loadTabGroups() {
        defer { tabGroupsLoaded = true }
        guard let boot = BootCheck.bootTime, let data = try? Data(contentsOf: tabGroupsURL) else { return }
        tabGroups = TabGroupFile.decode(data, bootTime: boot) { WindowServer.exists($0) }
        Log.tabs.notice("\(self.tabGroups.groups.count, privacy: .public) tab group(s) read")
    }

    func saveTabGroups() {
        guard tabGroupsLoaded, let boot = BootCheck.bootTime else { return }
        if tabGroups.groups.isEmpty {
            try? FileManager.default.removeItem(at: tabGroupsURL)
            return
        }
        guard let data = try? TabGroupFile.encode(tabGroups, bootTime: boot) else { return }
        try? FileManager.default.createDirectory(at: model.supportDirectory, withIntermediateDirectories: true)
        try? data.write(to: tabGroupsURL, options: .atomic)
    }

    /// After every pass over the records and every carry back: members on another shelf than
    /// their group leave; a member on no shelf leaves only once nothing waits for it (no record
    /// owed a way back, and its window gone). A member waiting on another desktop, or while
    /// Accessibility does not answer yet (fact 136), keeps its group.
    func settleTabGroups() {
        guard tabGroupsLoaded else { return }
        let before = tabGroups
        tabGroups.prune(shelf: { book.shelf(of: $0) },
                        waiting: { ledger.owed.contains(window: $0) || WindowServer.exists($0) })
        if tabGroups != before { saveTabGroups() }
    }

    /// The window leaves its group (it left its shelf, was carried away, or was dragged out of
    /// the fan); a group left with one member dissolves.
    func leaveTabGroup(_ id: CGWindowID) {
        guard let ref = tabGroups.ref(of: id), let group = tabGroups.group(withID: ref.id) else { return }
        tabGroups.remove(id)
        saveTabGroups()
        relayout(group.members)
    }

    /// A tab dropped onto another tab of its lane (or "New Group With"): it joins that tab's
    /// group, or the two make a new one. Returns whether it did.
    @discardableResult
    func joinTabGroup(_ id: CGWindowID, onto target: CGWindowID) -> Bool {
        guard let key = book.shelf(of: id), book.shelf(of: target) == key else { return false }
        let before = tabGroups.group(of: id)?.members ?? []
        guard tabGroups.join(id, onto: target) != nil else { return false }
        Log.tabs.notice("window \(id, privacy: .public) joins the tab group of \(target, privacy: .public)")
        saveTabGroups()
        relayout(before + [id, target])
        return true
    }

    /// "Add to Group ▸ <name>".
    func addToTabGroup(_ id: CGWindowID, group: Int) {
        guard let first = tabGroups.group(withID: group)?.members.first, book.shelf(of: first) == book.shelf(of: id) else { return }
        let before = tabGroups.group(of: id)?.members ?? []
        guard tabGroups.add(id, toGroup: group) else { return }
        saveTabGroups()
        relayout(before + [id, first])
    }

    /// A member dragged out of the open fan and let go in its lane: a tab of its own again,
    /// standing where it was let go (`top`, its tab order).
    func dragOutOfTabGroup(_ id: CGWindowID, top: Double) {
        shelved[id]?.tabTop = top
        // Out of an automatic app group (not a user group): it is not grouped by app again.
        if tabGroups.group(of: id) == nil {
            shelved[id]?.ownTab = true
            relayout([id])
        }
        leaveTabGroup(id)
    }

    /// "Ungroup": every member is a tab of its own again, where the group stood.
    func ungroupTabs(_ group: Int) {
        let members = tabGroups.ungroup(group)
        guard !members.isEmpty else { return }
        Log.tabs.notice("tab group \(group, privacy: .public) taken apart")
        saveTabGroups()
        relayout(members)
    }

    /// "Rename Group…" (or a double-click on the group tab). An empty name goes back to the
    /// suggested one.
    func renameTabGroup(_ group: Int, to name: String) {
        tabGroups.rename(group, to: name)
        saveTabGroups()
        onChange?()
    }

    /// The groups the user made whose members stand on `key`'s shelf (for "Add to Group ▸").
    func tabGroups(on key: ShelfKey) -> [TabGroup] {
        tabGroups.groups.filter { group in group.members.contains { book.shelf(of: $0) == key } }
    }

    private func relayout(_ windows: [CGWindowID]) {
        for key in Set(windows.compactMap { book.shelf(of: $0) }) { scheduleLayout(key) }
    }
}
