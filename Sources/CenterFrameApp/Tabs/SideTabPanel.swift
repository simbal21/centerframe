import AppKit
import CenterFrameCore

/// One tab in a lane: a rounded pill of system material, either a window's tab (the app icon and
/// the title running down it) or a group tab (its members' colours and its name, no icon; SPEC §7
/// "Groups"). Above windows, never key, takes clicks without activating CenterFrame. What it does
/// on hover, click, drag and right-click is the lane's (`TabActions`, `TabMenus`).
final class SideTabPanel: NSPanel {
    /// The hover dwell passed (the window comes out; a group's fan opens).
    var onEnter: (() -> Void)?
    var onClick: (() -> Void)?
    var onDoubleClick: (() -> Void)?
    /// Dragged up or down and let go: the lane keeps the new order (or makes a group).
    var onMoved: (() -> Void)?
    /// The mouse went down on a pinned tab: its window's picture is taken before the drag begins.
    var onPress: (() -> Void)? { didSet { surface.onPress = onPress } }
    /// While it is dragged: its frame at each step (AppKit coordinates), so the neighbours can make room.
    var onDragMoved: ((CGRect) -> Void)?
    /// Dragged away from the edge by more than `TabDrag.tearOutDistance` and let go: the drop
    /// point (top-left global coordinates). The window becomes a normal window again (SPEC §7).
    var onTornOut: ((ScreenPoint) -> Void)?
    /// Its right-click menu and VoiceOver's actions, made when asked for.
    var menuProvider: (() -> NSMenu?)?
    var actionsProvider: (() -> [NSAccessibilityCustomAction])?
    /// Whether it may be moved up and down (not a mirror) and torn out (not a group).
    var reorderable = true { didSet { surface.reorderable = reorderable } }
    var tearable = true { didSet { surface.tearable = tearable } }
    /// A pinned tab carries its window: how far its origin may go up and down (AppKit `y`); past
    /// that it gives a little like a rubber band and stays at the limit when let go. nil: free.
    var travel: ClosedRange<Double>? { didSet { surface.travel = travel } }

    private let dwell = HoverDwell()
    var isHovered: Bool { dwell.hovering }
    var waitsForExit: Bool { dwell.waitsForExit }

    /// What a window's tab shows and says: the app's icon and its label written down it (the
    /// app's name, told apart from the app's other tabs in the lane, `TabNames`); VoiceOver and
    /// the menus keep the window's full title.
    struct Face {
        let icon: NSImage
        let label: TabNames.Label
        let spoken: String
        /// The menu's name for it: the window's title (when it says something), else the app.
        let name: String
    }

    /// `label`: the tab's label among its lane's tabs; nil: the app's name.
    static func face(of tab: SideTab, label: TabNames.Label?) -> Face {
        let app = NSRunningApplication(processIdentifier: tab.pid)
        let icon = app?.icon ?? NSImage(systemSymbolName: "macwindow", accessibilityDescription: nil) ?? NSImage()
        let appName = appName(of: tab)
        let windowTitle = (tab.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        // VoiceOver: "<app name>: <window title>".
        let spoken = [appName, windowTitle].filter { !$0.isEmpty }.joined(separator: ": ")
        // A title of a character or two ("-", a bare symbol) says nothing: the app's name then.
        return Face(icon: icon, label: label ?? TabNames.Label(name: appName), spoken: spoken.isEmpty ? appName : spoken,
                    name: windowTitle.count >= 3 ? windowTitle : appName)
    }

    static func appName(of tab: SideTab) -> String {
        NSRunningApplication(processIdentifier: tab.pid)?.localizedName ?? tab.title ?? ""
    }

    private let motion = FrameMotion()
    let surface = SideTabView()

    /// Glides to a new frame on a soft spring (a jump with Reduce Motion).
    func glide(to frame: CGRect) { motion.move(self, to: frame) }
    func cancelMotion() { motion.cancel() }

    private var fadedOut = false

    /// Tucked like the Dock, with nothing left on screen. `fade`: the tab stays where it is (another
    /// display lies past its edge) and goes to alpha 0, taking no clicks. False: back to normal.
    func setTuck(fade: Bool, animated: Bool) {
        ignoresMouseEvents = fade
        // No exit event comes once it ignores the mouse: forget the hover now.
        if fade, dwell.hovering {
            dwell.exited()
            surface.face.isHovered = false
        }
        guard fade != fadedOut else { return }
        fadedOut = fade
        let alpha: CGFloat = fade ? 0 : 1
        if animated, isVisible {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = Motion.fade
                animator().alphaValue = alpha
            }
        } else {
            alphaValue = alpha
        }
    }

    init(allSpaces: Bool) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: TabLane.laneWidth, height: TabLane.minTab),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        // Fully transparent: no window background, no system shadow (it follows the window's
        // rectangle and is recomputed at every frame step). The rounded shape is drawn in
        // `SideTabView` by a layer that masks itself.
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        // Above the pictures that flow into the tabs (`Motion.pictureLevel`), so a picture goes
        // under its tab (fact 86).
        level = Motion.tabLevel
        becomesKeyOnlyIfNeeded = true
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        animationBehavior = .none
        // On every desktop by default, so a hidden window is reachable from anywhere; the
        // right-click menu limits it (`TabDesktops`). `fullScreenAuxiliary` lets the tabs exist on
        // full-screen Spaces too, where they tuck away like the Dock (a full-screen
        // window covers the lane) and the mouse at the edge brings them out.
        // Only the MacBook: a tab has no `.canJoinAllSpaces`, so it stays on the desktop it is
        // ordered in on (a window's tab: its window's own; a group tab: its members'), and slides
        // with it; with a second display it joins all of them (facts 54, 56, 57, 141).
        collectionBehavior = allSpaces ? [.canJoinAllSpaces, .transient, .ignoresCycle, .fullScreenAuxiliary]
                                       : [.transient, .ignoresCycle, .fullScreenAuxiliary]
        surface.onEnter = { [weak self] in self?.entered() }
        surface.onExit = { [weak self] in self?.exited() }
        surface.onClick = { [weak self] in self?.onClick?() }
        surface.onDoubleClick = { [weak self] in self?.onDoubleClick?() }
        surface.menuProvider = { [weak self] in self?.menuProvider?() }
        surface.actionsProvider = { [weak self] in self?.actionsProvider?() ?? [] }
        surface.onDragged = { [weak self] in self?.onMoved?() }
        surface.onDragMoved = { [weak self] frame in self?.onDragMoved?(frame) }
        surface.onTornOut = { [weak self] drop in self?.onTornOut?(drop) }
        dwell.onDwell = { [weak self] in self?.onEnter?() }
        contentView = surface
        alphaValue = 1
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    var isDragging: Bool { surface.isDragging }

    /// A window's tab.
    func showTab(_ face: Face, side: ShelfSide, isMirror: Bool) {
        surface.configure(icon: face.icon, text: face.label.name, short: face.label.short, side: side, isMirror: isMirror)
        surface.setAccessibilityLabel(face.spoken)
        surface.setAccessibilityHelp(isMirror ? "Shows the window here, from another display" : "Shows the window")
    }

    /// A group tab: its name along the tab over its members' colours.
    func showGroup(name: String, colors: [NSColor], count: Int, side: ShelfSide, isMirror: Bool) {
        surface.configure(icon: nil, text: name, short: nil, side: side, isMirror: isMirror, tint: colors)
        surface.setAccessibilityLabel(TabGroupLook.spoken(name: name, count: count))
        surface.setAccessibilityHelp("Shows the windows of the group")
    }

    func setOut(_ out: Bool) { surface.face.isOut = out }

    /// "No room" to pin its window out (SPEC §7 "Pinned"): a short sideways shake, like a
    /// refused password; it ends where it began. Reduce Motion: nothing moves.
    func wobble() {
        guard !Motion.reduceMotion, isVisible, !isDragging else { return }
        cancelMotion()
        let base = frame.origin
        let began = CACurrentMediaTime()
        Task { @MainActor [weak self] in
            while let self, !self.isDragging {
                let t = (CACurrentMediaTime() - began) / Wobble.duration
                guard t < 1 else { break }
                self.setFrameOrigin(NSPoint(x: base.x + Wobble.offset(at: t), y: self.frame.origin.y))
                try? await Task.sleep(for: .milliseconds(16))
            }
            guard let self, !self.isDragging else { return }
            self.setFrameOrigin(NSPoint(x: base.x, y: self.frame.origin.y))
        }
    }

    /// Pinned by a click: its window stays out, or its group's fan stays open, until the next click.
    func setPinned(_ pinned: Bool) { surface.face.isPinned = pinned }

    /// Another tab is held over this one: let go, they make a group.
    func setArmed(_ armed: Bool) { surface.face.isArmed = armed }

    /// The tab arrived (appeared, or was moved by a layout) under the resting mouse: it opens only
    /// once the mouse has left it and come back (SPEC §7 "Putting a window into a tab"), so a
    /// window just put into a tab never comes straight out again.
    func waitForExit() { dwell.waitForExit() }

    /// The mouse is off the tab (the lane checks on every mouse move, in case AppKit sends no
    /// exit for a panel that appeared under it).
    func mouseIsAway() { dwell.mouseIsAway() }

    private func entered() {
        // A tab that appeared under a resting mouse opens only once the mouse has left it and
        // come back (MACOS.md fact 124).
        guard dwell.entered() else { return }
        surface.face.isHovered = true
    }

    private func exited() {
        dwell.exited()
        surface.face.isHovered = false
    }
}

/// Like the Dock: the mouse rests on a tab for `RevealHold.hoverDwell` before it acts; a pass over
/// it does nothing. A brief slip over the edge keeps the pending dwell instead of restarting it.
@MainActor
final class HoverDwell {
    var onDwell: (() -> Void)?
    private var timer: Timer?
    private(set) var hovering = false
    private var exitedAt = Date.distantPast
    /// Appeared under a resting mouse: nothing happens until the mouse has left and come back.
    private(set) var waitsForExit = false

    /// The mouse came on; false while it waits for an exit first.
    @discardableResult
    func entered() -> Bool {
        hovering = true
        guard !waitsForExit else { return false }
        if let timer, timer.isValid, Date().timeIntervalSince(exitedAt) < 0.1 { return true }
        timer?.invalidate()
        let next = Timer.scheduledTimer(withTimeInterval: RevealHold.hoverDwell, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.hovering, !self.waitsForExit else { return }
                self.onDwell?()
            }
        }
        next.tolerance = 0.03
        timer = next
        return true
    }

    /// The pending dwell is not cancelled here: when it fires it checks that the mouse is still
    /// on, and a quick re-entry keeps it.
    func exited() {
        hovering = false
        waitsForExit = false
        exitedAt = Date()
    }

    func waitForExit() {
        waitsForExit = true
        timer?.invalidate()
    }

    func mouseIsAway() { waitsForExit = false }

    func cancel() {
        timer?.invalidate()
        hovering = false
    }
}

/// The "no room" shake (SPEC §7 "Pinned"): a few quick swings left and right, dying out, in
/// 0.4 s, like a password field that refuses.
enum Wobble {
    static let duration: Double = 0.4
    /// The swings, in points, evenly spaced over `duration` (keyframes).
    static let offsets: [Double] = [0, -9, 8, -6, 5, -3, 2, 0]

    /// The offset at `t` (0…1), straight between the keyframes.
    static func offset(at t: Double) -> Double {
        let position = min(max(t, 0), 1) * Double(offsets.count - 1)
        let index = min(Int(position), offsets.count - 2)
        let f = position - Double(index)
        return offsets[index] + (offsets[index + 1] - offsets[index]) * f
    }
}
