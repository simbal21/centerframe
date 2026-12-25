import AppKit
import CenterFrameCore

/// The display edges where the mouse calls tucked tabs back, watched without a single mouse-move
/// event (MACOS.md fact 184): an entirely clear, 2 pt wide panel with a tracking area. The window
/// server tells only when the mouse crosses it, so moving the mouse anywhere else costs CenterFrame
/// nothing; clicks fall through its clear pixels to the window below.
@MainActor
final class EdgeSensors {
    /// The mouse came onto an edge or left it.
    var onCrossing: (() -> Void)?
    private var panels: [ShelfKey: NSPanel] = [:]

    /// Exactly these edges are watched (top-left coordinates); the others' sensors go.
    func show(_ edges: [ShelfKey: ScreenRect], primaryHeight: Double) {
        for (key, panel) in panels where edges[key] == nil {
            panel.orderOut(nil)
            panels[key] = nil
        }
        for (key, edge) in edges {
            let frame = Coordinates.flipped(edge, primaryHeight: primaryHeight).cgRect
            let panel = panels[key] ?? makePanel()
            panels[key] = panel
            if panel.frame != frame { panel.setFrame(frame, display: false) }
            if !panel.isVisible { panel.orderFrontRegardless() }
        }
    }

    private func makePanel() -> NSPanel {
        // Not moved below the menu bar by AppKit (fact 182).
        let panel = PicturePanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        // `ignoresMouseEvents` is never set, not even to false: that would make the clear pixels
        // take clicks.
        panel.level = Motion.tabLevel
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        let view = SensorView()
        view.onCrossing = { [weak self] in self?.onCrossing?() }
        panel.contentView = view
        return panel
    }
}

private final class SensorView: NSView {
    var onCrossing: (() -> Void)?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) { onCrossing?() }
    override func mouseExited(with event: NSEvent) { onCrossing?() }
    override func isAccessibilityElement() -> Bool { false }
}
