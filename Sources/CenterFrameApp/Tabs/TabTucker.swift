import AppKit
import CenterFrameCore

/// Auto-hide like the Dock (SPEC §7): while an ordinary window covers a lane's tabs (≥ 24 × 40 pt)
/// and no window of that lane is out (or a group's fan open) or being dragged, the lane tucks away. Resting the mouse
/// 0.15 s in the band at the edge calls it back; away for 0.3 s sends it out again. A lane called
/// back only for a picture to flow into it tucks again afterwards. Event-driven (app activation,
/// Space change, mouse rest) with a slow timer as safety net while a tab shows. On a display that
/// shows a full-screen app's Space the lanes stay tucked and the edge does not call them back
/// (`FullScreenSpaces`, MACOS.md fact 180).
/// The tab lanes move the panels when `onChange` fires.
@MainActor
final class TabTucker {
    private let model: AppModel
    /// The tabs as of the last refresh.
    var tabs: () -> [SideTab] = { [] }
    var isShelved: (CGWindowID) -> Bool = { _ in false }
    /// Whether a tab of the lane is being dragged (a lane never tucks then).
    var isDragging: (ShelfKey) -> Bool = { _ in false }
    /// Whether a group's fan is open in the lane: it holds the lane out like a window out.
    var holdsOut: (ShelfKey) -> Bool = { _ in false }
    /// Only the MacBook: macOS itself says a full-screen Space shows (at once, a game too).
    var showsFullScreen: () -> Bool = { false }
    /// Only the MacBook: a window out on another desktop does not hold the lane out here.
    var isOnOtherDesktop: (CGWindowID) -> Bool = { _ in false }
    /// Lanes tucked or called back: the panels slide.
    var onChange: (() -> Void)?

    /// Lanes whose tabs are tucked away, and those the mouse has called back at the edge.
    private var autoHidden: Set<ShelfKey> = []
    /// Lanes on a display that shows a full-screen app's Space: tucked, and the edge does not call
    /// them back (no public API brings their windows there; `FullScreenSpaces`, fact 180).
    private var fullScreenLanes: Set<ShelfKey> = []
    let fullScreen = FullScreenSpaces()
    private var calledBack: Set<ShelfKey> = []
    private var edgeDwell: [ShelfKey: Task<Void, Never>] = [:]
    private var leaveDwell: [ShelfKey: Task<Void, Never>] = [:]
    private var retuck: [ShelfKey: Task<Void, Never>] = [:]
    /// Safety net for the cover check (slow, slower still while nobody uses the Mac, `SafetyPace`);
    /// the real triggers are events.
    private var checkTimer: Timer?
    /// The edges the mouse calls tucked lanes back at (no mouse-move events needed for it).
    private let sensors = EdgeSensors()
    private var coverCheckTask: Task<Void, Never>?
    /// How long the activity must have been quiet before the waiting cover check runs.
    private var checkDelay: TimeInterval = 0
    private var lastActivity = Date.distantPast
    private let ownPID = ProcessInfo.processInfo.processIdentifier

    init(model: AppModel) {
        self.model = model
        fullScreen.onAnswer = { [weak self] in self?.checkCover() }
        sensors.onCrossing = { [weak self] in
            guard let self else { return }
            self.mouseMoved(to: self.mouse)
        }
    }

    /// A window is being moved (`DragController`): every lane steps aside, so nothing the drag
    /// aims at (the MacBook's drop box, a shelf, the frame) is hidden behind a tab (maintainer,
    /// 2026-11-05: "when I move a window the tabs have to go away").
    private(set) var windowMoving = false

    /// Tucked away: a window is being moved, the lane's display shows a full-screen Space, or
    /// covered, not called back, and no window of the lane is out.
    func isTucked(_ key: ShelfKey) -> Bool {
        windowMoving || fullScreenLanes.contains(key) || (autoHidden.contains(key) && !calledBack.contains(key) && !hasWindowOut(key))
    }

    /// Lanes tucked, came back or were called back: the panels slide, and the edges watched follow.
    private func changed() {
        syncSensors()
        onChange?()
    }

    /// The edge of every lane the mouse could call back now has a sensor.
    private func syncSensors() {
        var edges: [ShelfKey: ScreenRect] = [:]
        if !windowMoving {
            for key in autoHidden where !fullScreenLanes.contains(key) && !calledBack.contains(key) {
                guard let info = lane(of: key) else { continue }
                edges[key] = TabAutoHide.edgeTrigger(display: info.display, visible: info.visible, side: info.side)
            }
        }
        sensors.show(edges, primaryHeight: model.primaryHeight)
    }

    /// Whether a lane the mouse called back must be told when the mouse leaves it.
    var needsMouseMoves: Bool { !calledBack.isEmpty }

    /// A window move started or ended: the lanes slide away or come back. The edge does not call
    /// them back meanwhile; after the drop the cover check runs again.
    func setWindowMoving(_ moving: Bool) {
        guard moving != windowMoving else { return }
        windowMoving = moving
        for task in edgeDwell.values { task.cancel() }
        edgeDwell.removeAll()
        Log.tabs.notice("tabs \(moving ? "step aside for a window move" : "back after a window move", privacy: .public)")
        changed()
        // A missed mouse-up is found by the timer, at its short pace.
        if moving, checkTimer != nil { scheduleCheck() }
        if !moving { requestCheck(after: 0.3) }
    }

    func reset() {
        if windowMoving {
            windowMoving = false
            changed()
        }
        stopWatching()
        for task in edgeDwell.values { task.cancel() }
        for task in leaveDwell.values { task.cancel() }
        for task in retuck.values { task.cancel() }
        edgeDwell.removeAll()
        leaveDwell.removeAll()
        retuck.removeAll()
        autoHidden.removeAll()
        calledBack.removeAll()
        fullScreenLanes.removeAll()
        fullScreen.reset()
        syncSensors()
    }

    /// The slow safety timer runs only while at least one tab is on screen.
    func watch(_ anyTabVisible: Bool) {
        guard anyTabVisible else {
            stopWatching()
            // No tab here to call back.
            sensors.show([:], primaryHeight: model.primaryHeight)
            return
        }
        syncSensors()
        if checkTimer == nil { scheduleCheck() }
    }

    /// The next look of the safety net; each one sets the next by how long the Mac has been unused.
    private func scheduleCheck() {
        checkTimer?.invalidate()
        let wait = SafetyPace.coverCheck(idle: UserActivity.idleSeconds, windowMoving: windowMoving)
        let timer = Timer(timeInterval: wait, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.scheduleCheck()
                self.checkCover()
                // The mouse may rest at the edge since before its sensor was there.
                if !self.autoHidden.isEmpty { self.watchEdges(self.mouse) }
            }
        }
        timer.tolerance = wait / 4
        // Also while a menu is open or a window is dragged.
        RunLoop.main.add(timer, forMode: .common)
        checkTimer = timer
    }

    /// Someone uses the Mac again (a click, another app in front): back to the short pace.
    private func quickenTimer() {
        guard let timer = checkTimer, timer.fireDate.timeIntervalSinceNow > 3 else { return }
        scheduleCheck()
    }

    private func stopWatching() {
        checkTimer?.invalidate()
        checkTimer = nil
        coverCheckTask?.cancel()
        coverCheckTask = nil
    }

    /// One cover check soon, and not before the mouse or activity has been quiet for `delay`. A
    /// shorter delay asked while one waits counts (mouse moves ask 0.3 s all the time).
    func requestCheck(after delay: TimeInterval) {
        guard !tabs().isEmpty else { return }
        quickenTimer()
        lastActivity = Date()
        guard coverCheckTask == nil else {
            checkDelay = min(checkDelay, delay)
            return
        }
        checkDelay = delay
        coverCheckTask = Task { [weak self] in
            while let self, !Task.isCancelled {
                let quiet = Date().timeIntervalSince(self.lastActivity)
                if quiet >= self.checkDelay { break }
                try? await Task.sleep(for: .milliseconds(Int((self.checkDelay - quiet) * 1000) + 20))
            }
            guard let self, !Task.isCancelled else { return }
            self.coverCheckTask = nil
            self.checkCover()
        }
    }

    /// The cover check now, whatever the mouse does: the desktop changed (its windows are told by
    /// now, fact 32). Waiting for the mouse to rest kept tabs tucked for up to 2.5 s after a switch
    /// (device log 2026-11-05: the mouse keeps moving, only the 2 s timer looked).
    func checkNow() {
        coverCheckTask?.cancel()
        coverCheckTask = nil
        Log.tabs.debug("cover check now (desktop changed)")
        checkCover()
    }

    /// A picture is about to flow into or out of a tab of `key`: a tucked lane comes out for it,
    /// and tucks again after the picture has flowed (one spring and one genie, with room to
    /// spare), unless the mouse is at the lane. One timer per lane, only while a window is being
    /// parked; none when idle.
    func untuckForPicture(_ key: ShelfKey) {
        if autoHidden.contains(key), !calledBack.contains(key) {
            calledBack.insert(key)
            leaveDwell[key]?.cancel()
            leaveDwell[key] = nil
            changed()
        }
        retuck[key]?.cancel()
        retuck[key] = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(1400))
            guard let self, !Task.isCancelled else { return }
            self.retuck[key] = nil
            guard self.autoHidden.contains(key), self.calledBack.contains(key), let info = self.lane(of: key),
                  !TabAutoHide.stayArea(lane: info.lane).contains(self.mouse), !self.hasWindowOut(key) else { return }
            self.calledBack.remove(key)
            Log.tabs.notice("tabs tucked again after parking on \(String(describing: key.side), privacy: .public)")
            self.changed()
        }
    }

    /// The mouse, from the edge's sensor or (while a lane is called back) `ShelfMouse`'s monitor: at
    /// the edge calls tucked tabs back (after resting 150 ms); far from the lane sends them away
    /// again (after 300 ms).
    func mouseMoved(to point: ScreenPoint) {
        requestCheck(after: 0.3)
        watchEdges(point)
    }

    private func watchEdges(_ point: ScreenPoint) {
        // During a window move the lanes stay away, wherever the mouse is.
        guard !windowMoving else { return }
        for key in autoHidden where !fullScreenLanes.contains(key) {
            guard let info = lane(of: key) else { continue }
            let trigger = TabAutoHide.edgeTrigger(display: info.display, visible: info.visible, side: info.side)
            if calledBack.contains(key) {
                // The lane stays out while the mouse is on it, or still rests at the edge anywhere along it.
                if TabAutoHide.stayArea(lane: info.lane).contains(point) || trigger.insetBy(dx: -6, dy: 0).contains(point) || hasWindowOut(key) {
                    leaveDwell[key]?.cancel()
                    leaveDwell[key] = nil
                } else if leaveDwell[key] == nil {
                    leaveDwell[key] = Task { [weak self] in
                        try? await Task.sleep(for: .milliseconds(Int(TabAutoHide.awayDelay * 1000)))
                        guard let self, !Task.isCancelled else { return }
                        self.leaveDwell[key] = nil
                        guard let now = self.lane(of: key),
                              !TabAutoHide.stayArea(lane: now.lane).contains(self.mouse),
                              !TabAutoHide.edgeTrigger(display: now.display, visible: now.visible, side: now.side).insetBy(dx: -6, dy: 0).contains(self.mouse) else { return }
                        self.calledBack.remove(key)
                        Log.tabs.notice("tabs tucked again on \(String(describing: key.side), privacy: .public)")
                        self.changed()
                    }
                }
                continue
            }
            // Like the Dock: the lane comes out from ANY point along the edge, not only beside the
            // tabs. Hysteresis: a pending call-back starts in the band but survives a small wobble.
            let wobble = trigger.insetBy(dx: -6, dy: -6)
            if trigger.contains(point) || (edgeDwell[key] != nil && wobble.contains(point)) {
                guard edgeDwell[key] == nil else { continue }
                edgeDwell[key] = Task { [weak self] in
                    try? await Task.sleep(for: .milliseconds(Int(TabAutoHide.edgeRest * 1000)))
                    guard let self, !Task.isCancelled else { return }
                    self.edgeDwell[key] = nil
                    guard self.autoHidden.contains(key), let now = self.lane(of: key) else { return }
                    guard TabAutoHide.edgeTrigger(display: now.display, visible: now.visible, side: now.side).insetBy(dx: -6, dy: -6).contains(self.mouse) else { return }
                    self.calledBack.insert(key)
                    Log.tabs.notice("tabs called back at the edge on \(String(describing: key.side), privacy: .public)")
                    self.changed()
                }
            } else {
                edgeDwell[key]?.cancel()
                edgeDwell[key] = nil
            }
        }
    }

    /// Which lanes have a normal window over their tabs?
    private func checkCover() {
        // A mouse-up the drag never saw (an event tap timed out): no button down, so no move.
        if windowMoving, NSEvent.pressedMouseButtons & 1 == 0 { setWindowMoving(false) }
        let tabs = tabs()
        guard model.isTrusted, !tabs.isEmpty else { return }
        let look = WindowServer.snapshot()
        let all = WindowServer.normalWindows(excludingPID: ownPID, in: look)
        let unshelved = all.filter { !isShelved($0.id) }
        let windows = unshelved.map(\.frame)
        let fullScreenDisplays = showsFullScreen() ? Set(model.displays.map(\.frame))
            : fullScreen.update(windows: all, displays: model.displays.map(\.frame), in: look)
        let keys = Set(tabs.map(\.laneKey))
        var differs = false
        fullScreenLanes.formIntersection(keys)
        for key in keys {
            guard let info = lane(of: key) else { continue }
            if fullScreenDisplays.contains(info.display) != fullScreenLanes.contains(key) {
                differs = true
                if fullScreenLanes.insert(key).inserted {
                    edgeDwell.removeValue(forKey: key)?.cancel()
                    leaveDwell.removeValue(forKey: key)?.cancel()
                    calledBack.remove(key)
                    Log.tabs.notice("tabs tucked away on \(String(describing: key.side), privacy: .public): full screen")
                } else {
                    fullScreenLanes.remove(key)
                    Log.tabs.notice("tabs back on \(String(describing: key.side), privacy: .public): full screen left")
                }
            }
            if TabAutoHide.isCovered(lane: info.lane, by: windows) {
                // Never hide while a window is out or a tab is being dragged.
                if !autoHidden.contains(key), !isDragging(key), !hasWindowOut(key) {
                    autoHidden.insert(key)
                    // Which window covers the lane: tells a quick tuck-and-back apart in the log.
                    let cover = unshelved.first { TabAutoHide.isCovered(lane: info.lane, by: [$0.frame]) }
                    Log.tabs.notice("tabs tucked away on \(String(describing: key.side), privacy: .public), covered by window \(cover?.id ?? 0, privacy: .public) (app \(cover?.pid ?? 0, privacy: .public)) at \(String(describing: cover?.frame), privacy: .public)")
                    differs = true
                }
            } else if autoHidden.remove(key) != nil {
                calledBack.remove(key)
                Log.tabs.notice("tabs back out on \(String(describing: key.side), privacy: .public)")
                differs = true
            }
        }
        if differs { changed() }
    }

    private func hasWindowOut(_ key: ShelfKey) -> Bool {
        holdsOut(key) || tabs().contains { $0.laneKey == key && $0.isOut && !isOnOtherDesktop($0.window) }
    }

    /// The tabs of a lane together: where the lane is, on which display.
    private func lane(of key: ShelfKey) -> (lane: ScreenRect, side: ShelfSide, display: ScreenRect, visible: ScreenRect)? {
        let mine = tabs().filter { $0.laneKey == key }
        guard let first = mine.first, let union = ScreenRect.union(of: mine.map(\.tab)),
              let display = model.displays.first(where: { $0.frame.contains(first.tab.center) }) else { return nil }
        return (union, first.side, display.frame, display.visibleFrame)
    }

    private var mouse: ScreenPoint { MouseLocation.topLeft }
}
