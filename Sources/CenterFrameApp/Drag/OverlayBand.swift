import AppKit
import CenterFrameCore

/// One tab band of the drag overlay (SPEC §6): a rounded frosted-glass surface like macOS'
/// tiling preview, with a tab-shaped placeholder at the lane. Calm it is faint and inset; with
/// the cursor in it, it brightens and opens up. Animates only when the hot state changes.
final class OverlayBandView: NSView {
    /// macOS 27 window corners (MACOS.md fact 164), same as the zone lines.
    private static let cornerRadius: CGFloat = 20
    /// How far the glass sits inside the band while calm.
    private static let calmInset: CGFloat = 4

    private let glass = TabSurface(content: NSView(), radius: OverlayBandView.cornerRadius)
    private let edge = NSView()
    private let placeholder = NSView()
    private var isHot = false
    /// False until the first placement after being hidden: that one never animates.
    private var isPlaced = false
    private var laneInBand = CGRect.zero

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        for view in [edge, placeholder] { view.wantsLayer = true }
        edge.layer?.cornerRadius = Self.cornerRadius
        edge.layer?.cornerCurve = .continuous
        placeholder.layer?.cornerRadius = TabLook.cornerRadius
        placeholder.layer?.cornerCurve = .continuous
        addSubview(glass)
        addSubview(edge)
        addSubview(placeholder)
        NotificationCenter.default.addObserver(self, selector: #selector(restyle),
                                               name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        restyle()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        restyle()
    }

    /// Puts the band at `frame` (the overlay view's bottom-left space) with its lane's x range
    /// and heat. Moving never animates; only a change of `hot` on an already shown band does.
    func place(frame newFrame: CGRect, laneX: CGFloat, laneWidth: CGFloat, hot: Bool) {
        let animate = isPlaced && hot != isHot && !isHidden
        isHidden = false
        isPlaced = true
        isHot = hot
        if frame != newFrame { frame = newFrame }
        let height = min(CGFloat(TabLane.maxTab), newFrame.height)
        laneInBand = CGRect(x: laneX, y: (newFrame.height - height) / 2, width: laneWidth, height: height)
        placeholder.frame = laneInBand
        apply(animated: animate)
    }

    func clear() {
        isHidden = true
        isPlaced = false
    }

    private func apply(animated: Bool) {
        let inset = isHot ? 0 : Self.calmInset
        let rect = bounds.insetBy(dx: inset, dy: inset)
        let alpha: CGFloat = isHot ? 1 : 0.5
        restyle()
        guard animated else {
            glass.frame = rect
            edge.frame = rect
            glass.alphaValue = alpha
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            if Motion.reduceMotion {
                // No movement, only a crossfade.
                glass.frame = rect
                edge.frame = rect
                context.duration = Motion.fade
            } else {
                context.duration = 0.18
                glass.animator().frame = rect
                edge.animator().frame = rect
            }
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            glass.animator().alphaValue = alpha
        }
    }

    /// Colours for the current appearance and Increase Contrast; resolved fresh every time
    /// (MACOS.md fact 126).
    @objc private func restyle() {
        let strong = TabLook.increaseContrast
        effectiveAppearance.performAsCurrentDrawingAppearance {
            edge.layer?.borderWidth = TabLook.drawsEdge ? TabLook.edgeWidth : 0
            edge.layer?.borderColor = TabLook.edgeColor.cgColor
            let color = isHot ? NSColor.controlAccentColor
                : NSColor.labelColor.withAlphaComponent(strong ? 0.35 : 0.2)
            placeholder.layer?.backgroundColor = color.cgColor
        }
    }
}
