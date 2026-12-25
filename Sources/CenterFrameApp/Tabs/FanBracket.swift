import AppKit

/// The faint outline that holds an open fan's members and their group tab together (SPEC §7
/// "Groups"): a hairline round rect with the faintest fill, in the label colour, so it reads in
/// light and dark mode; stronger with Increase Contrast. It grows out of the group tab with the
/// members on the same spring and shrinks back with them. Its own layer, resolved again whenever
/// the appearance or the display options change (fact 126); it never takes the mouse.
final class FanBracketView: NSView {
    private let outline = CALayer()
    /// The outline's frame in this view.
    var shape: CGRect = .zero {
        didSet {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            outline.frame = shape
            CATransaction.commit()
        }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.addSublayer(outline)
        outline.cornerRadius = TabLook.cornerRadius + 3
        outline.opacity = 0
        NotificationCenter.default.addObserver(self, selector: #selector(colorsChanged),
                                               name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(colorsChanged),
                                               name: NSColor.systemColorsDidChangeNotification, object: nil)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var wantsUpdateLayer: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func isAccessibilityElement() -> Bool { false }

    @objc private func colorsChanged() { needsDisplay = true }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func updateLayer() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            outline.borderColor = TabLook.bracketEdge.cgColor
            outline.backgroundColor = TabLook.bracketFill.cgColor
        }
        outline.borderWidth = TabLook.increaseContrast ? 1 : 0.75
    }

    /// Grows out of `home` (the group tab) to its shape on the members' spring; a fade with
    /// Reduce Motion.
    func grow(from home: CGRect, reduceMotion: Bool) {
        needsDisplay = true
        outline.removeAllAnimations()
        outline.opacity = 1
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        fade.duration = reduceMotion ? Motion.fade : 0.18
        outline.add(fade, forKey: "fade")
        guard !reduceMotion else { return }
        let changes: [(String, NSValue, NSValue)] = [
            ("bounds", NSValue(rect: CGRect(origin: .zero, size: home.size)), NSValue(rect: outline.bounds)),
            ("position", NSValue(point: NSPoint(x: home.midX, y: home.midY)), NSValue(point: outline.position)),
        ]
        for (key, from, to) in changes {
            let spring = Spring.soft.animation(keyPath: key, from: from, to: to)
            spring.fillMode = .backwards
            outline.add(spring, forKey: key)
        }
    }

    /// Shrinks back into `home` and fades, in `duration` (with the members).
    func shrink(to home: CGRect, duration: Double, reduceMotion: Bool) {
        outline.removeAllAnimations()
        var changes: [(String, Any, Any)] = [("opacity", 1, 0)]
        if !reduceMotion {
            changes.append(("bounds", NSValue(rect: outline.bounds), NSValue(rect: CGRect(origin: .zero, size: home.size))))
            changes.append(("position", NSValue(point: outline.position), NSValue(point: NSPoint(x: home.midX, y: home.midY))))
        }
        for (key, from, to) in changes {
            let animation = CABasicAnimation(keyPath: key)
            animation.fromValue = from
            animation.toValue = to
            animation.duration = duration
            animation.timingFunction = CAMediaTimingFunction(name: .easeIn)
            animation.fillMode = .both
            animation.isRemovedOnCompletion = false
            outline.add(animation, forKey: key)
        }
    }

    /// Closed: nothing shows until the next grow.
    func rest() {
        outline.removeAllAnimations()
        outline.opacity = 0
    }
}
