import AppKit
import CenterFrameCore

/// The tab's surface (SPEC §7 "Look"): glass like the Dock's with the face on top
/// (`TabFace`): the app icon and the window's title, or a group's colours and name. It takes the
/// mouse: a click, a double-click, a drag up or down (reordering), a pull away from the edge
/// (tearing out; a group tab only leans), the right-click menu and VoiceOver.
final class SideTabView: NSView {
    var onEnter: (() -> Void)?
    var onExit: (() -> Void)?
    var onClick: (() -> Void)?
    var onDoubleClick: (() -> Void)?
    var menuProvider: (() -> NSMenu?)?
    var onDragged: (() -> Void)?
    var onTornOut: ((ScreenPoint) -> Void)?
    var onDragMoved: ((CGRect) -> Void)?
    /// The mouse went down on it (a pinned tab: its window's picture is taken at once).
    var onPress: (() -> Void)?
    /// VoiceOver actions beyond "press", asked for when needed.
    var actionsProvider: (() -> [NSAccessibilityCustomAction])?
    /// Whether the tab may be dragged up and down (reordering); otherwise it only leans or tears out.
    var reorderable = true
    /// Whether pulling it away from the edge lets its window out (a group tab only leans).
    var tearable = true
    /// A pinned tab: the range its origin may travel up and down (AppKit `y`), with a rubber band past it.
    var travel: ClosedRange<Double>?
    private var side: ShelfSide = .left
    private var dragStart: (mouse: NSPoint, origin: NSPoint)?
    private var dragged = false
    /// Whether the tear-out tick was already given for this pull (once per crossing).
    private var tearFeltAt = false
    var isDragging: Bool { dragStart != nil && dragged }

    let face = TabFace()
    private lazy var surface = TabSurface(content: face)

    override init(frame: NSRect) {
        super.init(frame: frame)
        surface.frame = bounds
        surface.autoresizingMask = [.width, .height]
        addSubview(surface)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        // Increase Contrast can change while the tab stands.
        NotificationCenter.default.addObserver(self, selector: #selector(displayOptionsChanged),
                                               name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// What the tab shows: `icon` (nil for a group tab), `text` along it, and `short` when `text`
    /// does not fit. Redrawn only when something changed (the lane sets it at every refresh).
    func configure(icon: NSImage?, text: String, short: String?, side: ShelfSide, isMirror: Bool, tint: [NSColor] = []) {
        self.side = side
        guard face.icon !== icon || face.text != text || face.short != short || face.side != side || face.isMirror != isMirror
                || face.tint != tint else { return }
        face.icon = icon
        face.text = text
        face.short = short
        face.side = side
        face.isMirror = isMirror
        face.isGroup = icon == nil
        face.tint = tint
        face.needsDisplay = true
    }

    @objc private func displayOptionsChanged() { face.needsDisplay = true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil))
    }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityPerformPress() -> Bool {
        onClick?()
        return true
    }

    override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? { actionsProvider?() }

    /// VoiceOver's "show menu" (VO-Shift-M): the right-click menu, beside the tab.
    override func accessibilityPerformShowMenu() -> Bool {
        guard let menu = menuProvider?() else { return false }
        menu.popUp(positioning: nil, at: NSPoint(x: side.outerEdgeIsLeft ? bounds.maxX : bounds.minX, y: bounds.maxY), in: self)
        return true
    }

    /// The tab takes the mouse, never the glass or the face on it.
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseEntered(with event: NSEvent) { onEnter?() }
    override func mouseExited(with event: NSEvent) { onExit?() }

    override func rightMouseDown(with event: NSEvent) {
        guard let menu = menuProvider?() else { return }
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }

    /// A little give while pulling, so the tab seems to resist before it lets go.
    static let resist = 0.25

    // A click opens; a drag moves the tab up or down (it stays in its lane); pulled away from the
    // edge by more than `TabDrag.tearOutDistance` it comes loose and lets its window out (SPEC §7).
    override func mouseDown(with event: NSEvent) {
        onPress?()
        (window as? SideTabPanel)?.cancelMotion()
        dragStart = window.map { (NSEvent.mouseLocation, $0.frame.origin) }
        dragged = false
        tearFeltAt = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = dragStart, let window else { return }
        let dy = reorderable ? NSEvent.mouseLocation.y - start.mouse.y : 0
        let dx = NSEvent.mouseLocation.x - start.mouse.x
        if abs(dy) > 4 || abs(dx) > 4 { dragged = true }
        guard dragged else { return }
        // Past the tear-out distance the tab follows the mouse freely; before it, it only leans
        // toward it. Toward the edge it never moves sideways. A group tab never comes loose.
        let away = side.outerEdgeIsLeft ? dx : -dx
        let torn = tearable && away > TabDrag.tearOutDistance
        if torn != tearFeltAt {
            tearFeltAt = torn
            if torn { Motion.haptic() }
        }
        let lean = min(abs(dx) * Self.resist, TabDrag.tearOutDistance * Self.resist) * (dx < 0 ? -1 : 1)
        let x: CGFloat = torn ? start.origin.x + dx : start.origin.x + (away > 0 ? lean : 0)
        var y = start.origin.y + dy
        // A pinned tab carries its window: it stops where the window meets the edge, together with it.
        if let travel { y = min(max(y, travel.lowerBound), travel.upperBound) }
        // Inside the display it is on.
        if let screen = window.screen?.frame { y = min(max(y, screen.minY), screen.maxY - window.frame.height) }
        window.setFrameOrigin(NSPoint(x: x, y: y))
        if !torn, reorderable { onDragMoved?(window.frame) }
    }

    override func mouseUp(with event: NSEvent) {
        defer { dragStart = nil }
        if dragged, let window {
            if tearable, let start = dragStart,
               TabDrag.isTearOut(startX: start.mouse.x, currentX: NSEvent.mouseLocation.x, side: side) {
                let drop = MouseLocation.topLeft
                dragged = false
                onTornOut?(drop)
                return
            }
            // Back into its lane (it may have leaned toward the mouse): a spring, and one tick.
            if let start = dragStart {
                var lane = window.frame
                lane.origin.x = start.origin.x
                if abs(window.frame.origin.x - lane.origin.x) > 1 {
                    Motion.haptic()
                    (window as? SideTabPanel)?.glide(to: lane)
                } else {
                    window.setFrameOrigin(lane.origin)
                }
            }
            onDragged?()
            dragged = false
            return
        }
        guard bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        if event.clickCount == 2 { onDoubleClick?() } else { onClick?() }
    }
}
