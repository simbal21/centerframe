import AppKit
import CenterFrameCore

/// Window sets (SPEC §12): saves where the windows of regular apps are (app, title, frame, and
/// for shelf and tab windows their shelf place) under a name, and puts them back with one click.
/// Windows behind tabs come from CenterFrame's own record, not from the screen (they wait in the
/// hiding corner, not where they come out). Never stores window contents. Restoring opens apps
/// that are not running through macOS, without activating them (the one process-level action D2
/// allows), and uses their windows as they appear. Costs nothing while unused.
@MainActor
final class WindowSetController: NSObject {
    private let model: AppModel
    private let worker: WindowWorker
    private let shelves: ShelfController
    private(set) var library = WindowSetLibrary()
    /// A file from a newer CenterFrame is read as far as possible and never overwritten.
    private var readOnly = false
    /// The file can't be read: it is reported in the menu and nothing is saved until it is
    /// fixed by hand or deleted (SPEC §1, the same rules as config.json).
    private var unreadable = false
    /// The file's modification date as last read or written: a hand edit is taken over, never
    /// written over.
    private var knownDate: Date?
    private var restoring = false
    private let ownPID = ProcessInfo.processInfo.processIdentifier

    init(model: AppModel, worker: WindowWorker, shelves: ShelfController) {
        self.model = model
        self.worker = worker
        self.shelves = shelves
        super.init()
        load()
    }

    private var fileURL: URL { model.supportDirectory.appendingPathComponent(WindowSetCodec.fileName) }

    // MARK: File

    private func modificationDate() -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: fileURL.path))?[.modificationDate] as? Date
    }

    private func load() {
        knownDate = modificationDate()
        readOnly = false
        unreadable = false
        guard let data = try? Data(contentsOf: fileURL) else {
            library = WindowSetLibrary()
            return
        }
        do {
            let reading = try WindowSetCodec.read(data)
            library = reading.library
            readOnly = reading.isNewer
            if readOnly { Log.windowSets.notice("file is from a newer version; read, never written") }
        } catch {
            library = WindowSetLibrary()
            unreadable = true
            Log.windowSets.notice("file unreadable; nothing is saved until it is fixed")
        }
    }

    /// Takes over a hand edit made since the file was last read or written. Called when the
    /// menu opens and before every change, so a change is made to what is on disk.
    private func reloadIfEdited() {
        guard modificationDate() != knownDate else { return }
        Log.windowSets.notice("file changed on disk; reloaded")
        load()
    }

    private func save() {
        guard !readOnly, !unreadable, modificationDate() == knownDate, let data = try? WindowSetCodec.encode(library) else { return }
        try? FileManager.default.createDirectory(at: model.supportDirectory, withIntermediateDirectories: true)
        try? data.write(to: fileURL, options: .atomic)
        knownDate = modificationDate()
    }

    /// Whether sets may be saved or deleted now.
    private var canChange: Bool { !readOnly && !unreadable }

    // MARK: Menu

    /// The "Window Sets" submenu item; the menu is rebuilt each time it opens.
    func menuItem() -> NSMenuItem {
        reloadIfEdited()
        let submenu = NSMenu()
        submenu.autoenablesItems = false

        if unreadable || readOnly {
            let text = unreadable ? "window-sets.json can't be read – fix or delete it" : "window-sets.json is from a newer CenterFrame – read only"
            let warning = NSMenuItem(title: text, action: nil, keyEquivalent: "")
            warning.showSymbol("exclamationmark.triangle")
            warning.isEnabled = false
            submenu.addItem(warning)
            submenu.addItem(.separator())
        }
        let save = NSMenuItem(title: "Save Current Arrangement…", action: #selector(saveClicked), keyEquivalent: "")
        save.target = self
        save.isEnabled = model.isTrusted && canChange
        submenu.addItem(save)

        if !library.sets.isEmpty {
            submenu.addItem(.separator())
            for set in library.sets {
                let entry = NSMenuItem(title: set.name, action: #selector(restoreClicked(_:)), keyEquivalent: "")
                entry.target = self
                entry.representedObject = set.id.uuidString
                entry.state = set.id == library.lastRestoredID ? .on : .off
                entry.isEnabled = model.isTrusted
                entry.toolTip = "\(set.entries.count) windows"
                submenu.addItem(entry)
            }
            submenu.addItem(.separator())
            let delete = NSMenu()
            for set in library.sets {
                let entry = NSMenuItem(title: set.name, action: #selector(deleteClicked(_:)), keyEquivalent: "")
                entry.target = self
                entry.representedObject = set.id.uuidString
                delete.addItem(entry)
            }
            let deleteItem = NSMenuItem(title: "Delete", action: nil, keyEquivalent: "")
            deleteItem.submenu = delete
            deleteItem.isEnabled = canChange
            submenu.addItem(deleteItem)
        }

        let parent = NSMenuItem(title: "Window Sets", action: nil, keyEquivalent: "")
        parent.submenu = submenu
        return parent
    }

    @objc private func saveClicked() {
        let alert = NSAlert()
        alert.messageText = "Save Current Arrangement"
        alert.informativeText = library.isFull
            ? "Up to \(WindowSetLibrary.maxSets) sets are kept. Saving under an existing name replaces that set."
            : "Name this arrangement. Only apps, window titles and positions are saved, never window contents."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.placeholderString = "e.g. Learning"
        alert.accessoryView = field
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate()
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let name = WindowSetLibrary.cleanName(field.stringValue)
        guard !name.isEmpty else { return }
        Task { await saveCurrent(named: name) }
    }

    @objc private func restoreClicked(_ sender: NSMenuItem) {
        guard let id = (sender.representedObject as? String).flatMap(UUID.init(uuidString:)),
              let set = library.set(withID: id) else { return }
        restore(set)
    }

    @objc private func deleteClicked(_ sender: NSMenuItem) {
        guard let id = (sender.representedObject as? String).flatMap(UUID.init(uuidString:)) else { return }
        reloadIfEdited()
        guard canChange else { return }
        library.delete(id)
        save()
    }

    // MARK: Save

    private func saveCurrent(named name: String) async {
        let entries = await captureEntries()
        reloadIfEdited()
        guard !entries.isEmpty, canChange else {
            NSSound.beep()
            return
        }
        guard library.save(WindowSet(name: name, entries: entries)) else {
            NSSound.beep()   // full, and the name is new
            return
        }
        save()
        Log.windowSets.notice("saved \(name, privacy: .private) with \(entries.count, privacy: .public) windows")
    }

    /// A window as a set sees it: who it belongs to and where it is.
    private struct Candidate {
        let id: CGWindowID
        let pid: pid_t
        let bundleID: String
        let title: String?
        /// Its frame now (for a window behind a tab: the hiding spot).
        let frame: ScreenRect

        var candidate: WindowCandidate { WindowCandidate(id: id, bundleID: bundleID, title: title) }
    }

    /// The windows of other regular apps, front to back: those on screen, plus the shelf windows
    /// waiting behind tabs (off screen, in their hiding spot).
    private func currentWindows() async -> [Candidate] {
        model.refreshDisplays()
        let onScreen = WindowServer.normalWindows(excludingPID: ownPID)
        let hidden = shelves.hiddenWindows.subtracting(onScreen.map(\.id)).compactMap { id -> WindowServer.Hit? in
            guard let pid = shelves.pid(of: id), let frame = WindowServer.bounds(of: id) else { return nil }
            return WindowServer.Hit(id: id, pid: pid, frame: frame, order: Int.max)
        }
        var titlesByPID: [pid_t: [CGWindowID: String]] = [:]
        var result: [Candidate] = []
        let all = onScreen + hidden
        for hit in all {
            guard let app = NSRunningApplication(processIdentifier: hit.pid), app.activationPolicy == .regular,
                  let bundle = app.bundleIdentifier else { continue }
            if titlesByPID[hit.pid] == nil {
                let mine = all.filter { $0.pid == hit.pid }.map { (id: $0.id, frame: $0.frame) }
                titlesByPID[hit.pid] = await worker.windowTitles(pid: hit.pid, windows: mine)
            }
            result.append(Candidate(id: hit.id, pid: hit.pid, bundleID: bundle, title: titlesByPID[hit.pid]?[hit.id], frame: hit.frame))
        }
        return result
    }

    private func captureEntries() async -> [WindowSetEntry] {
        let records = Dictionary(shelves.currentRecords().map { (CGWindowID($0.window), $0) }, uniquingKeysWith: { a, _ in a })
        return await currentWindows().map { window in
            // A shelf or tab window: where it shows (a tab window: the size it comes out at), its
            // side, display and top, from CenterFrame's own record.
            if let record = records[window.id] {
                return WindowSetEntry(bundleID: window.bundleID, title: window.title, frame: record.card, shelf: record.side,
                                      displayKey: record.display, shelfTop: record.top)
            }
            return WindowSetEntry(bundleID: window.bundleID, title: window.title, frame: window.frame)
        }
    }

    // MARK: Restore

    private func restore(_ set: WindowSet) {
        guard model.isTrusted, !model.isPausedForSetup, !restoring else { return }
        restoring = true
        Task {
            defer { restoring = false }
            var counts = (moved: 0, shelved: 0, failed: 0)
            // The apps that are not running are opened first (without activating them); the
            // running ones are placed meanwhile.
            let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
            let launched = WindowSetMatching.appsToLaunch(set.entries, running: running).filter(open(bundleID:))
            var current = await currentWindows()
            var assignment = WindowSetMatching.assign(set.entries, to: current.map(\.candidate))
            await place(set, assignment, among: current, counts: &counts)
            // Windows of the opened apps, as they appear (an app reopens only the windows its own
            // state restoration gives; nothing more can be made without driving the app).
            var waiting = Set(set.entries.indices.filter { assignment[$0] == nil && launched.contains(set.entries[$0].bundleID) })
            let deadline = Date().addingTimeInterval(WindowSetMatching.launchWait)
            while !waiting.isEmpty, Date() < deadline {
                try? await Task.sleep(for: .milliseconds(500))
                current = await currentWindows()
                let more = WindowSetMatching.assign(set.entries, to: current.map(\.candidate), among: waiting,
                                                    taken: Set(assignment.values))
                guard !more.isEmpty else { continue }
                await place(set, more, among: current, counts: &counts)
                assignment.merge(more) { a, _ in a }
                waiting.subtract(more.keys)
            }
            reloadIfEdited()
            if library.set(withID: set.id) != nil {
                library.lastRestoredID = set.id
                save()
            }
            let skipped = set.entries.count - counts.moved - counts.shelved - counts.failed
            Log.windowSets.notice("restored \(counts.moved, privacy: .public) moved, \(counts.shelved, privacy: .public) shelved, \(skipped, privacy: .public) skipped (no such window), \(counts.failed, privacy: .public) failed, \(launched.count, privacy: .public) app(s) opened")
        }
    }

    /// Opens an app that is not running, through macOS, without activating it. Returns whether
    /// macOS knows the app (its windows are then waited for).
    private func open(bundleID: String) -> Bool {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            Log.windowSets.notice("app \(bundleID, privacy: .public) is not installed; its windows are skipped")
            return false
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        configuration.addsToRecentItems = false
        Log.windowSets.notice("opening \(bundleID, privacy: .public)")
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, error in
            if let error { Log.windowSets.notice("opening an app failed: \(error.localizedDescription, privacy: .public)") }
        }
        return true
    }

    /// Puts the matched windows where their entries say: shelf entries onto their shelf at their
    /// saved top (when that display is connected and managed), the others to their frame (inside
    /// the main display if theirs is gone).
    private func place(_ set: WindowSet, _ assignment: [Int: UInt32], among current: [Candidate],
                       counts: inout (moved: Int, shelved: Int, failed: Int)) async {
        for (index, id) in assignment.sorted(by: { $0.key < $1.key }) {
            guard let window = current.first(where: { $0.id == CGWindowID(id) }) else { continue }
            let entry = set.entries[index]
            guard let ref = await worker.window(pid: window.pid, matching: window.frame, windowID: window.id) else {
                counts.failed += 1
                continue
            }
            if let side = entry.shelf, let (zone, display) = shelfZone(side: side, displayKey: entry.displayKey) {
                // Its size before the shelf is its size now (a shelved window keeps the one from
                // before its first shelf), not the entry's shelf card.
                shelves.park(ref, id: window.id, size: shelves.shelvedSize(of: window.id) ?? window.frame.size,
                             in: zone, on: display, top: entry.shelfTop, shown: window.frame.size)
                counts.shelved += 1
                continue
            }
            if shelves.isShelved(window.id) {
                shelves.release(window.id)
                // A hidden one is back on screen before it is put at its place.
                await shelves.finishReturns(for: window.id)
            }
            await worker.setFrame(ref, to: shelves.onRealScreen(onMainDisplayIfGone(entry.frame), id: window.id))
            counts.moved += 1
        }
    }

    /// The side zone to park on, when that display is connected and managed.
    private func shelfZone(side: ShelfSide, displayKey: String?) -> (Zone, DisplayInfo)? {
        guard let displayKey, let display = shelves.display(withKey: displayKey), model.isManaged(display),
              let zone = shelves.zone(for: ShelfKey(display: displayKey, side: side)) else { return nil }
        return (zone, display)
    }

    /// The saved frame, moved inside the main display when its display is gone (SPEC §12); the
    /// screen guard checks it after that, like every placement meant to be seen.
    private func onMainDisplayIfGone(_ frame: ScreenRect) -> ScreenRect {
        let displays = model.displays
        if displays.contains(where: { $0.frame.contains(frame.center) }) { return frame }
        guard let fallback = displays.first(where: { Displays.isMain($0) }) ?? displays.first else { return frame }
        return frame.movedInside(fallback.visibleFrame)
    }
}
