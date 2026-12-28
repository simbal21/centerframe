import AppKit
import QuartzCore
import CenterFrameCore

/// Draws the zones as lines while a window is dragged: every zone faint, the zone under the
/// cursor a little stronger.
/// One click-through panel per display, shown above windows on every Space.
@MainActor
final class OverlayController {
    private var panels: [String: OverlayPanel] = [:]
    private let model: AppModel
    /// The zones as drawn: a side zone is outlined where its windows stand (`ShelfController.outlined`).
    var outlined: (([Zone], DisplayInfo) -> [Zone])?

    init(model: AppModel) {
        self.model = model
    }

    /// Fades are only on appear and disappear, never per drag event.
    /// Pure fades, so short ease curves; with Reduce Motion they are the 0.15 s crossfade.
    private static var fadeIn: TimeInterval { Motion.reduceMotion ? Motion.fade : 0.12 }
    private static var fadeOut: TimeInterval { Motion.reduceMotion ? Motion.fade : 0.16 }
    /// Bumped on every show, so a fade-out that finishes late never hides a panel shown again.
    private var generation = 0

    /// What one display shows: its zones and the one drawn stronger.
    struct Lines {
        let display: DisplayInfo
        let zones: [Zone]
        let highlighted: ZoneID?
    }

    /// Shows the zones of one display and hides the overlay on all others.
    func show(display: DisplayInfo, zones: [Zone], highlighted: ZoneID?) {
        show([Lines(display: display, zones: zones, highlighted: highlighted)])
    }

    /// Shows the zones of several displays at once (the setup assistant's preview) and hides the
    /// overlay on all others.
    func show(_ all: [Lines]) {
        generation += 1
        let keys = Set(all.map(\.display.identity.key))
        for (other, panel) in panels where !keys.contains(other) { panel.orderOut(nil) }
        for lines in all { present(lines) }
    }

    private func present(_ lines: Lines) {
        let display = lines.display
        let zones = outlined?(lines.zones, display) ?? lines.zones
        let key = display.identity.key
        let panel = panels[key] ?? OverlayPanel()
        panels[key] = panel
        let appKitFrame = Coordinates.flipped(display.frame, primaryHeight: model.primaryHeight).cgRect
        if panel.frame != appKitFrame { panel.setFrame(appKitFrame, display: false) }

        // Zone rects relative to the display's top-left corner; `update` turns them into the
        // layer's bottom-left space.
        func local(_ r: ScreenRect) -> CGRect {
            CGRect(x: r.minX - display.frame.minX, y: r.minY - display.frame.minY, width: r.width, height: r.height)
        }
        panel.overlayView.update(
            outlines: zones.map { local($0.rect) },
            highlight: lines.highlighted.flatMap { id in zones.first { $0.id == id } }.map { local($0.rect) }
        )
        if !panel.isVisible || panel.alphaValue < 1 {
            if !panel.isVisible { panel.alphaValue = 0 }
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { context in
                context.duration = Self.fadeIn
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().alphaValue = 1
            }
        }
    }

    func hide() {
        generation += 1
        let current = generation
        for panel in panels.values where panel.isVisible {
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = Self.fadeOut
                context.timingFunction = CAMediaTimingFunction(name: .easeIn)
                panel.animator().alphaValue = 0
            }, completionHandler: { [weak self, weak panel] in
                MainActor.assumeIsolated {
                    guard let self, let panel, self.generation == current else { return }
                    panel.orderOut(nil)
                    panel.overlayView.update(outlines: [], highlight: nil)
                }
            })
        }
    }

    /// Displays come and go; drop panels for displays that are gone.
    func prune(keeping keys: Set<String>) {
        for key in panels.keys where !keys.contains(key) {
            panels[key]?.orderOut(nil)
            panels[key] = nil
        }
    }
}

final class OverlayPanel: NSPanel {
    let overlayView = OverlayView()

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        contentView = overlayView
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Draws the zones as lines that read on any wallpaper: a light line with a thin dark hairline
/// on both sides of it, like the mouse pointer's outline; the zone under the cursor stronger. No
/// fills (SPEC §4).
/// Increase Contrast draws the lines at full strength; the widths and colours are set again whenever
/// the display options or the appearance change (MACOS.md fact 126). The lines never animate, so they never lag.
final class OverlayView: NSView {
    /// macOS 27 window corners (MACOS.md fact 164): a zone outlines where a window will sit.
    private static let cornerRadius: CGFloat = 20
    /// Holds all drawn zone layers.
    private let container = CALayer()
    /// Per zone: the dark hairline (a wider stroke under the line) and the light line on top.
    private var halos: [CAShapeLayer] = []
    private var lines: [CAShapeLayer] = []
    private var lastOutlines: [CGRect] = []
    private var lastHighlight: CGRect?

    // Not flipped, and no flipped layers: the zone rects are converted to the layer's
    // bottom-left space by hand in `update`. Relying on AppKit to flip hand-made layers drew
    // everything mirrored top to bottom on macOS 27.

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        container.isGeometryFlipped = false
        layer?.addSublayer(container)
        NotificationCenter.default.addObserver(self, selector: #selector(displayOptionsChanged),
                                               name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        container.frame = bounds
        CATransaction.commit()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        applyScale()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        restyle()
    }

    @objc private func displayOptionsChanged() { restyle() }

    private func applyScale() {
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        for shape in halos + lines { shape.contentsScale = scale }
    }

    private static func path(_ rect: CGRect) -> CGPath {
        CGPath(roundedRect: rect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)
    }

    /// From the display's top-left based rects to this view's bottom-left layer space.
    private func toLayer(_ r: CGRect) -> CGRect {
        CGRect(x: r.minX, y: bounds.height - r.maxY, width: r.width, height: r.height)
    }

    /// `highlight` is the zone under the cursor, drawn a little stronger. There is no landing
    /// outline: the window itself shows where it is (maintainer, 2026-10-25).
    func update(outlines: [CGRect], highlight: CGRect?) {
        guard outlines != lastOutlines || highlight != lastHighlight else { return }
        lastOutlines = outlines
        lastHighlight = highlight

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        while lines.count < outlines.count {
            let halo = CAShapeLayer(), line = CAShapeLayer()
            halo.fillColor = nil
            line.fillColor = nil
            container.addSublayer(halo)
            container.addSublayer(line)
            halos.append(halo)
            lines.append(line)
        }
        applyScale()
        for i in lines.indices {
            guard i < outlines.count else {
                halos[i].isHidden = true
                lines[i].isHidden = true
                continue
            }
            let path = Self.path(toLayer(outlines[i]).insetBy(dx: 1.5, dy: 1.5))
            for shape in [halos[i], lines[i]] {
                shape.isHidden = false
                shape.path = path
            }
        }
        CATransaction.commit()
        restyle()
    }

    /// Widths and colours of the zone lines for the current appearance and display options.
    private func restyle() {
        let strong = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // White and black on purpose, in light and dark mode alike: the lines lie on the
        // wallpaper and windows, not on CenterFrame's own surface, and the pair reads on any of them.
        for i in lines.indices where i < lastOutlines.count {
            let hot = lastOutlines[i] == lastHighlight
            let line = lines[i], halo = halos[i]
            line.lineWidth = hot ? 1.5 : 1
            line.strokeColor = NSColor.white.withAlphaComponent(strong ? 1 : (hot ? 0.95 : 0.6)).cgColor
            halo.lineWidth = line.lineWidth + 2
            halo.strokeColor = NSColor.black.withAlphaComponent(strong ? 0.85 : (hot ? 0.35 : 0.3)).cgColor
        }
        CATransaction.commit()
    }
}
