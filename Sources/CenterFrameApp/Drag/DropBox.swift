import AppKit
import QuartzCore
import CenterFrameCore

/// A drop box (SPEC §4, §11): while a window is dragged, a small rounded box with a sidebar symbol
/// and "Put in Tab" appears at the display's outer edge, vertically centred: on the left on the
/// MacBook ("tabs only", or not switched on), on each side with a shelf on a monitor. One
/// controller per side.
/// With the cursor inside it lights up in the accent colour and grows a little (a soft spring, one gentle pulse): release
/// now and the window becomes a tab. Click-through, above windows, on every Space; it fades away
/// when the drag ends. The geometry (where it is, what counts as inside) is `TabsOnly`.
@MainActor
final class DropBoxController {
    private let side: ShelfSide
    private var panel: DropBoxPanel?
    private var highlighted = false
    /// Whether the box is meant to be on screen (shown and not hidden since). Not read from the
    /// panel's alpha: during the fade-in that is below 1, and treating that as "not shown yet"
    /// restarted the fade on every mouse move, which made the box appear in jumps.
    private var shown = false
    private var displayKey: String?
    /// Bumped on every show, so a fade-out that finishes late never hides a box shown again.
    private var generation = 0
    /// The box's current scale (1 at rest, `dropBoxHighlightScale` when armed) and where it sits.
    private var scale = 1.0
    private var display: DisplayInfo?
    private var primaryHeight = 0.0
    private let driver = SpringDriver()

    private static let fadeIn: TimeInterval = 0.2
    private static let fadeOut: TimeInterval = 0.16
    private static let pulsePeak = 0.06

    init(side: ShelfSide) { self.side = side }

    /// The panel frame (AppKit) for a scale: grown around the centre, never past the display's edge.
    private func frame(scale: Double) -> CGRect {
        guard let display else { return .zero }
        let box = TabsOnly.dropBox(display: display, side: side)
        let grown = ScreenRect(x: box.midX - box.width * scale / 2, y: box.midY - box.height * scale / 2,
                               width: box.width * scale, height: box.height * scale)
        return Coordinates.flipped(grown.movedInside(display.frame), primaryHeight: primaryHeight).cgRect
    }

    func show(on display: DisplayInfo, primaryHeight: Double, highlighted hot: Bool) {
        generation += 1
        let panel = self.panel ?? Self.makePanel(side: side)
        self.panel = panel
        self.display = display
        self.primaryHeight = primaryHeight
        let restScale = hot ? TabsOnly.dropBoxHighlightScale : 1

        let appearing = !shown || !panel.isVisible || displayKey != display.identity.key
        if appearing {
            shown = true
            displayKey = display.identity.key
            driver.cancel()
            let armedNow = hot && !highlighted
            highlighted = hot
            scale = restScale
            panel.setFrame(frame(scale: scale), display: false)
            panel.surface.setHighlighted(hot, animated: false)
            if !panel.isVisible { panel.alphaValue = 0 }
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { context in
                context.duration = Self.fadeIn
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().alphaValue = 1
            }
            if armedNow { Motion.haptic() }
            return
        }
        if hot != highlighted {
            highlighted = hot
            panel.surface.setHighlighted(hot, animated: true)
            if hot { Motion.haptic() }
            grow(panel, to: restScale, pulse: hot)
        } else if !driver.isRunning, panel.frame != frame(scale: scale) {
            // The display changed under it: just follow.
            panel.setFrame(frame(scale: scale), display: true)
        }
    }

    /// Soft spring to the new size; arming adds one gentle pulse on top (1.0 → 1.06 → back).
    private func grow(_ panel: DropBoxPanel, to target: Double, pulse: Bool) {
        let from = scale
        driver.cancel()
        guard !Motion.reduceMotion else {
            scale = target
            panel.setFrame(frame(scale: target), display: true)
            return
        }
        let spring = Spring.soft
        let duration = spring.settlingDuration
        driver.run(on: panel, duration: duration, step: { [weak self, weak panel] t in
            guard let self, let panel else { return }
            let done = t >= duration
            let base = done ? target : from + (target - from) * spring.progress(t)
            self.scale = base
            let bump = pulse && !done ? spring.bump(t, peak: Self.pulsePeak) : 0
            panel.setFrame(self.frame(scale: base + bump), display: true)
        })
    }

    func hide() {
        // Called on every drag step: a fade already under way is not started again.
        guard shown else { return }
        shown = false
        guard let panel, panel.isVisible else { return }
        let current = generation
        highlighted = false
        displayKey = nil
        driver.cancel()
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = Self.fadeOut
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.generation == current else { return }
                panel.orderOut(nil)
            }
        })
    }
}

extension DropBoxController {
    /// One panel for the app's lifetime, drawn once while still off screen (its backing store and
    /// vibrancy ready), so the first fade-in is one smooth motion, not a shape and then its blur.
    fileprivate static func makePanel(side: ShelfSide) -> DropBoxPanel {
        let panel = DropBoxPanel()
        panel.surface.setSide(side)
        panel.alphaValue = 0
        panel.contentView?.layoutSubtreeIfNeeded()
        panel.displayIfNeeded()
        return panel
    }
}

fileprivate final class DropBoxPanel: NSPanel {
    let surface = DropBoxView()

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: TabsOnly.dropBoxSize.width, height: TabsOnly.dropBoxSize.height),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = TabSurface.needsWindowShadow
        level = .floating
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        contentView = surface
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// The tabs' glass, an accent fill when lit, the symbol and the caption "Put in
/// Tab". Its layer colours are set again on every appearance change and when the accent colour
/// changes (MACOS.md fact 126); the box lives as long as the app.
private final class DropBoxView: NSView {
    private let face = FaceView()
    private let fill = NSView()
    private let symbol = NSImageView()
    private let caption = NSTextField(labelWithString: "Put in Tab")
    private var lit = false
    private static let radius: CGFloat = 20

    /// The sidebar symbol shows the edge the tab will stand at.
    func setSide(_ side: ShelfSide) {
        let configuration = NSImage.SymbolConfiguration(pointSize: 24, weight: .medium)
        symbol.image = (NSImage(systemSymbolName: side.outerEdgeIsLeft ? "sidebar.left" : "sidebar.right", accessibilityDescription: nil)
            ?? NSImage(systemSymbolName: "rectangle.stack", accessibilityDescription: nil))?
            .withSymbolConfiguration(configuration)
        setAccessibilityHelp("Release the window here and it waits behind a tab at the \(side.outerEdgeIsLeft ? "left" : "right") edge.")
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        // Shaped like a macOS 27 window (20 pt corners, MACOS.md fact 164).
        let surface = TabSurface(content: face, radius: Self.radius)
        surface.frame = bounds
        surface.autoresizingMask = [.width, .height]
        addSubview(surface)
        face.frame = bounds

        fill.wantsLayer = true
        fill.alphaValue = 0
        face.addSubview(fill)

        setSide(.left)
        symbol.imageScaling = .scaleProportionallyUpOrDown
        face.addSubview(symbol)

        caption.font = .systemFont(ofSize: NSFont.preferredFont(forTextStyle: .caption1).pointSize, weight: .medium)
        caption.alignment = .center
        caption.maximumNumberOfLines = 2
        caption.lineBreakMode = .byWordWrapping
        face.addSubview(caption)

        // The glass sizes its content itself, from nothing: laid out by hand at every size, not by springs.
        face.onLayout = { [weak self] bounds in
            guard let self else { return }
            self.fill.frame = bounds
            self.symbol.frame = NSRect(x: bounds.midX - 16, y: bounds.midY - 4, width: 32, height: 32)
            self.caption.frame = NSRect(x: 4, y: bounds.midY - 40, width: max(bounds.width - 8, 0), height: 30)
        }
        for part in [fill, symbol, caption] { part.setAccessibilityElement(false) }
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Put in Tab")
        NotificationCenter.default.addObserver(self, selector: #selector(colorsChanged),
                                               name: NSColor.systemColorsDidChangeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(colorsChanged),
                                               name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        restyle()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        restyle()
    }

    @objc private func colorsChanged() { restyle() }

    private func restyle() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            face.layer?.borderWidth = TabLook.drawsEdge ? TabLook.edgeWidth : 0
            face.layer?.borderColor = TabLook.edgeColor.cgColor
            fill.layer?.backgroundColor = NSColor.controlAccentColor.cgColor
        }
        let ink: NSColor = lit ? .white : .labelColor
        symbol.contentTintColor = ink
        caption.textColor = ink
    }

    /// Strong enough for white text on any wallpaper, with the glass still showing through.
    private static let litFill: CGFloat = 0.8

    func setHighlighted(_ on: Bool, animated: Bool) {
        lit = on
        restyle()
        guard animated else {
            fill.alphaValue = on ? Self.litFill : 0
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.15
            fill.animator().alphaValue = on ? Self.litFill : 0
        }
    }
}

private final class FaceView: NSView {
    var onLayout: ((CGRect) -> Void)?
    override func layout() {
        super.layout()
        onLayout?(bounds)
    }
}
