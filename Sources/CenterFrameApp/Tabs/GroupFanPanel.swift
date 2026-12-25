import AppKit
import CenterFrameCore

/// A group's open fan (SPEC §7 "Groups"): its member tabs slide out of the group tab, upward (or
/// downward), each a normal-looking tab, on a soft spring with a tiny stagger; Reduce Motion fades.
/// ONE panel holds every member: the panel is placed once, and the motion is Core Animation on
/// the members' layers inside it (additive position animations; the views stay at their final
/// frames, so hit-testing per member is right at once). No window moves per frame: the old fan
/// moved one panel per tab on every frame and lagged. The panel sits directly below its group
/// tab, so the members come out from behind it.
final class GroupFanPanel: NSPanel {
    struct Member {
        let tab: SideTab
        let face: SideTabPanel.Face
        /// Its own tab in the fan (AppKit screen coordinates).
        let frame: CGRect
    }

    /// The hover dwell on a member passed: its window comes out.
    var onReveal: ((SideTab) -> Void)?
    var onClick: ((SideTab) -> Void)?
    var menuProvider: ((SideTab) -> NSMenu?)?
    var actionsProvider: ((SideTab) -> [NSAccessibilityCustomAction])?
    /// Dragging a member: it is lifted out (the lane makes and owns a stand-in tab that follows
    /// the mouse, from this frame), moved (the stand-in's new origin), then let go.
    var onLift: ((SideTab, CGRect) -> Bool)?
    var onDragTo: ((SideTab, NSPoint) -> Void)?
    var onDrop: ((SideTab, _ tornOut: Bool) -> Void)?
    /// The member lifted out by a drag, if any: the fan stays open meanwhile.
    private(set) var liftedWindow: CGWindowID?

    private(set) var isOpen = false
    private var views: [MemberView] = []
    private var groupFrame: CGRect = .zero
    private var side: ShelfSide = .left
    private var closing = 0

    /// `allSpaces`: like its group tab, on every desktop with a second display; only the MacBook
    /// on the desktop it is opened on (where its group tab stands), so it slides with that desktop.
    init(allSpaces: Bool) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: TabLane.laneWidth, height: TabLane.minTab),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = Motion.tabLevel
        becomesKeyOnlyIfNeeded = true
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        animationBehavior = .none
        collectionBehavior = allSpaces ? [.canJoinAllSpaces, .transient, .ignoresCycle, .fullScreenAuxiliary]
                                       : [.transient, .ignoresCycle, .fullScreenAuxiliary]
        let content = NSView()
        content.wantsLayer = true
        contentView = content
        bracket.autoresizingMask = [.width, .height]
        content.addSubview(bracket)
    }

    /// The faint outline that holds the members and their group tab together while the fan is open.
    private let bracket = FanBracketView()
    /// The outline's distance around group tab and members.
    private static let bracketOutset: CGFloat = 3

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// Whether the mouse rests on a member of `window`.
    func isHovered(_ window: CGWindowID) -> Bool { views.contains { $0.member.tab.window == window && $0.dwell.hovering } }

    /// Opens over `group` (its tab, AppKit coordinates), right below `tab` in the window order.
    func open(group: CGRect, members: [Member], side: ShelfSide, upward: Bool, below tab: NSWindow) {
        closing += 1
        let animate = !isOpen || !isVisible
        upwardFan = upward
        layoutMembers(group: group, members: members, side: side)
        isOpen = true
        ignoresMouseEvents = false
        alphaValue = 1
        // The animations first, in the same transaction, so no frame shows the members unmoved.
        if animate { slideOut(upward: upward) }
        tab.orderFrontRegardless()
        order(.below, relativeTo: tab.windowNumber)
        if !isVisible { orderFrontRegardless() }
    }

    private func slideOut(upward: Bool) {
        let now = CACurrentMediaTime()
        bracket.grow(from: bracketHome, reduceMotion: Motion.reduceMotion)
        for (index, view) in views.enumerated() {
            guard let layer = view.layer else { continue }
            layer.removeAllAnimations()
            let begin = now + TabGroupFan.delay(of: index, count: views.count, upward: upward)
            if Motion.reduceMotion {
                layer.add(Self.fade(from: 0, to: 1, duration: Motion.fade, begin: begin, holds: false), forKey: "fade")
                continue
            }
            let slide = Spring.soft.animation(keyPath: "position", from: NSValue(point: offset(of: view)), to: NSValue(point: .zero))
            slide.isAdditive = true
            slide.beginTime = begin
            slide.fillMode = .backwards
            layer.add(slide, forKey: "slide")
            layer.add(Self.fade(from: 0, to: 1, duration: 0.12, begin: begin, holds: false), forKey: "fade")
        }
    }

    /// The fan is open and the lane changed (a member left, a title changed, the group moved):
    /// the members stand where they now belong, without a new slide.
    func update(group: CGRect, members: [Member], side: ShelfSide) {
        guard isOpen else { return }
        layoutMembers(group: group, members: members, side: side)
    }

    /// Slides the members back into the group tab (or fades), then orders out.
    func collapse(animated: Bool = true) {
        guard isOpen else { return }
        isOpen = false
        ignoresMouseEvents = true
        for view in views { view.dwell.cancel() }
        closing += 1
        let mine = closing
        let finish = { [weak self] in
            guard let self, self.closing == mine else { return }
            self.orderOut(nil)
            for view in self.views { view.layer?.removeAllAnimations() }
            self.bracket.rest()
        }
        guard animated, isVisible else {
            finish()
            return
        }
        let duration = Motion.reduceMotion ? Motion.fade : 0.2
        CATransaction.begin()
        CATransaction.setCompletionBlock { MainActor.assumeIsolated { finish() } }
        let now = CACurrentMediaTime()
        bracket.shrink(to: bracketHome, duration: duration, reduceMotion: Motion.reduceMotion)
        for (index, view) in views.enumerated() {
            guard let layer = view.layer else { continue }
            layer.removeAllAnimations()
            // The farthest member goes first, the one next to the group tab last.
            let begin = now + reverseDelay(index)
            layer.add(Self.fade(from: 1, to: 0, duration: duration, begin: begin, holds: true), forKey: "fade")
            guard !Motion.reduceMotion else { continue }
            let slide = CABasicAnimation(keyPath: "position")
            slide.fromValue = NSValue(point: .zero)
            slide.toValue = NSValue(point: offset(of: view))
            slide.isAdditive = true
            slide.duration = duration
            slide.beginTime = begin
            slide.timingFunction = CAMediaTimingFunction(name: .easeIn)
            slide.fillMode = .both
            slide.isRemovedOnCompletion = false
            layer.add(slide, forKey: "slide")
        }
        CATransaction.commit()
    }

    /// "No room" for a member's window (SPEC §7 "Pinned"): the member shakes briefly sideways
    /// inside the fan (within the outline's margin). Reduce Motion: nothing moves.
    func wobble(_ window: CGWindowID) {
        guard !Motion.reduceMotion else { return }
        for view in views where view.member.tab.window == window {
            let shake = CAKeyframeAnimation(keyPath: "transform.translation.x")
            shake.values = Wobble.offsets.map { $0 * 0.4 }
            shake.duration = Wobble.duration
            shake.isAdditive = true
            view.layer?.add(shake, forKey: "wobble")
        }
    }

    /// A member lifted out by a drag goes invisible in the fan; back when the drag ends.
    func setLifted(_ window: CGWindowID, _ lifted: Bool) {
        if lifted { liftedWindow = window } else if liftedWindow == window { liftedWindow = nil }
        for view in views where view.member.tab.window == window { view.alphaValue = lifted ? 0 : 1 }
    }

    // MARK: Inside

    private var upwardFan = true
    private func reverseDelay(_ index: Int) -> Double {
        TabGroupFan.stagger * Double(views.count - 1) - TabGroupFan.delay(of: index, count: views.count, upward: upwardFan)
    }

    /// Where a member starts (and ends when closing), relative to where it stands: the middle of
    /// the group tab.
    private func offset(of view: NSView) -> NSPoint {
        let inPanel = groupFrame.offsetBy(dx: -frame.minX, dy: -frame.minY)
        return NSPoint(x: 0, y: inPanel.midY - view.frame.midY)
    }

    /// The outline around the group tab alone (where it grows from and shrinks back to), in the
    /// panel's coordinates.
    private var bracketHome: CGRect = .zero

    private func layoutMembers(group: CGRect, members: [Member], side: ShelfSide) {
        self.side = side
        groupFrame = group
        let all = members.map(\.frame).reduce(group) { $0.union($1) }
        // A little larger than group tab and members: room for the outline around them.
        let outset = Self.bracketOutset + 1
        let panelFrame = all.insetBy(dx: -outset, dy: -outset)
        if frame != panelFrame { setFrame(panelFrame, display: false) }
        func local(_ rect: CGRect) -> CGRect { rect.offsetBy(dx: -panelFrame.minX, dy: -panelFrame.minY) }
        bracket.frame = contentView?.bounds ?? .zero
        bracket.shape = local(all).insetBy(dx: -Self.bracketOutset, dy: -Self.bracketOutset)
        bracketHome = local(group).insetBy(dx: -Self.bracketOutset, dy: -Self.bracketOutset)
        // Views are kept per window, so a hover in progress survives an update.
        var kept: [CGWindowID: MemberView] = [:]
        for view in views { kept[view.member.tab.window] = view }
        var next: [MemberView] = []
        for member in members {
            let view = kept.removeValue(forKey: member.tab.window) ?? makeView(member)
            view.update(member, side: side)
            view.frame = local(member.frame)
            if view.superview == nil { contentView?.addSubview(view) }
            next.append(view)
        }
        for view in kept.values { view.removeFromSuperview() }
        views = next
    }

    private func makeView(_ member: Member) -> MemberView {
        let view = MemberView(member: member)
        view.wantsLayer = true
        view.onReveal = { [weak self] tab in self?.onReveal?(tab) }
        view.onClick = { [weak self] tab in self?.onClick?(tab) }
        view.menuProvider = { [weak self] tab in self?.menuProvider?(tab) }
        view.actionsProvider = { [weak self] tab in self?.actionsProvider?(tab) ?? [] }
        view.onLift = { [weak self] tab, frame in
            guard let self, self.onLift?(tab, frame) == true else { return false }
            self.setLifted(tab.window, true)
            return true
        }
        view.onDragTo = { [weak self] tab, origin in self?.onDragTo?(tab, origin) }
        view.onDrop = { [weak self] tab, torn in self?.onDrop?(tab, torn) }
        return view
    }

    private static func fade(from: CGFloat, to: CGFloat, duration: Double, begin: CFTimeInterval, holds: Bool) -> CABasicAnimation {
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = from
        fade.toValue = to
        fade.duration = duration
        fade.beginTime = begin
        fade.fillMode = holds ? .both : .backwards
        fade.isRemovedOnCompletion = !holds
        return fade
    }
}

/// One member tab inside the fan: the same look as a window's tab in the lane (material, icon,
/// title along it), hover with the usual dwell, click, right-click, VoiceOver, and a drag that
/// lifts it out (tear out, or out of the group).
private final class MemberView: NSView {
    private(set) var member: GroupFanPanel.Member
    var onReveal: ((SideTab) -> Void)?
    var onClick: ((SideTab) -> Void)?
    var menuProvider: ((SideTab) -> NSMenu?)?
    var actionsProvider: ((SideTab) -> [NSAccessibilityCustomAction])?
    var onLift: ((SideTab, CGRect) -> Bool)?
    var onDragTo: ((SideTab, NSPoint) -> Void)?
    var onDrop: ((SideTab, Bool) -> Void)?
    let dwell = HoverDwell()
    private let face = TabFace()
    private lazy var surface = TabSurface(content: face)
    private var side: ShelfSide = .left
    private var dragStart: (mouse: NSPoint, frame: CGRect)?
    /// Lifted out by the drag in progress (the stand-in is the lane's).
    private var lifted = false
    private var tearFelt = false

    init(member: GroupFanPanel.Member) {
        self.member = member
        super.init(frame: .zero)
        surface.frame = bounds
        surface.autoresizingMask = [.width, .height]
        addSubview(surface)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityHelp("Shows the window")
        dwell.onDwell = { [weak self] in
            guard let self else { return }
            self.onReveal?(self.member.tab)
        }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func update(_ member: GroupFanPanel.Member, side: ShelfSide) {
        self.member = member
        self.side = side
        face.icon = member.face.icon
        face.text = member.face.label.name
        face.short = member.face.label.short
        face.side = side
        face.isMirror = member.tab.isMirror
        face.isOut = member.tab.isOut
        face.isPinned = member.tab.isPinned
        face.needsDisplay = true
        setAccessibilityLabel(member.face.spoken)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) {
        dwell.entered()
        face.isHovered = true
    }

    override func mouseExited(with event: NSEvent) {
        dwell.exited()
        face.isHovered = false
    }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityPerformPress() -> Bool {
        onClick?(member.tab)
        return true
    }
    override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? { actionsProvider?(member.tab) }
    override func accessibilityPerformShowMenu() -> Bool {
        guard let menu = menuProvider?(member.tab) else { return false }
        menu.popUp(positioning: nil, at: NSPoint(x: side.outerEdgeIsLeft ? bounds.maxX : bounds.minX, y: bounds.maxY), in: self)
        return true
    }

    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func rightMouseDown(with event: NSEvent) {
        guard let menu = menuProvider?(member.tab) else { return }
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }

    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        dragStart = (NSEvent.mouseLocation, window.convertToScreen(convert(bounds, to: nil)))
        tearFelt = false
    }

    /// Pulled more than 4 pt: a stand-in tab is lifted out and follows the mouse up and down;
    /// away from the edge it leans, and past the tear-out distance it follows freely.
    override func mouseDragged(with event: NSEvent) {
        guard let start = dragStart else { return }
        let dx = NSEvent.mouseLocation.x - start.mouse.x, dy = NSEvent.mouseLocation.y - start.mouse.y
        if !lifted {
            guard abs(dx) > 4 || abs(dy) > 4 else { return }
            dwell.cancel()
            lifted = onLift?(member.tab, start.frame) == true
        }
        guard lifted else { return }
        let away = side.outerEdgeIsLeft ? dx : -dx
        let torn = away > TabDrag.tearOutDistance
        if torn != tearFelt {
            tearFelt = torn
            if torn { Motion.haptic() }
        }
        let lean = min(abs(dx) * SideTabView.resist, TabDrag.tearOutDistance * SideTabView.resist) * (dx < 0 ? -1 : 1)
        let x = torn ? start.frame.minX + dx : start.frame.minX + (away > 0 ? lean : 0)
        onDragTo?(member.tab, NSPoint(x: x, y: start.frame.minY + dy))
    }

    override func mouseUp(with event: NSEvent) {
        defer {
            dragStart = nil
            lifted = false
        }
        if lifted, let start = dragStart {
            let torn = TabDrag.isTearOut(startX: start.mouse.x, currentX: NSEvent.mouseLocation.x, side: side)
            onDrop?(member.tab, torn)
            return
        }
        if bounds.contains(convert(event.locationInWindow, from: nil)) { onClick?(member.tab) }
    }
}
