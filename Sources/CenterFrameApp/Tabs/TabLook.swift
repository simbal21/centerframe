import AppKit

/// The look the tabs and the MacBook's drop box share (SPEC §7, §11): Liquid Glass like the Dock's
/// (`TabSurface`; before macOS 26 a system material with a hairline edge), and system colours that
/// follow light and dark mode, Increase Contrast and Reduce Transparency (glass and material turn
/// opaque by themselves then). Nothing here caches a resolved colour (MACOS.md fact 126).
@MainActor
enum TabLook {
    /// Concentric with the app icon in it: the icon's own corners (about 7 pt) plus the 9 pt around it.
    static let cornerRadius: CGFloat = 16
    /// Glass draws its own edge; the hairline is for the older material and for Increase Contrast.
    static var drawsEdge: Bool {
        if #available(macOS 26.0, *) { return increaseContrast }
        return true
    }

    /// The material behind a tab or the drop box: translucent, light or dark with the system.
    static func material(_ view: NSVisualEffectView, radius: CGFloat = cornerRadius) {
        view.material = .popover
        view.blendingMode = .behindWindow
        // Its panel never becomes key: without `.active` the material would look inactive (flat).
        view.state = .active
        // A material view ignores a layer's corner radius (MACOS.md fact 87); a stretchable mask
        // image clips it and follows every frame the panel goes through.
        view.maskImage = roundedMask(radius: radius)
    }

    static func roundedMask(radius: CGFloat) -> NSImage {
        let side = radius * 2 + 1
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }

    static var increaseContrast: Bool { NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast }

    /// The edge around a tab or the box: a hairline, stronger with Increase Contrast.
    static var edgeColor: NSColor {
        increaseContrast ? NSColor.labelColor.withAlphaComponent(0.55) : .separatorColor
    }
    static var edgeWidth: CGFloat { increaseContrast ? 1 : 0.5 }

    /// Pinned by a click (SPEC §7 "Pinned"): purple-pink instead of the accent colour, half system
    /// purple and half system pink, so it follows light and dark mode and Increase Contrast like
    /// the system colours. Resolved when drawn (call it inside `draw(_:)`).
    static var pinnedColor: NSColor { NSColor.systemPurple.blended(withFraction: 0.5, of: .systemPink) ?? .systemPurple }

    /// The pinned wash over the tab: subtle, a little stronger in dark mode and with Increase Contrast.
    static func pinnedWash(for appearance: NSAppearance) -> CGFloat {
        if increaseContrast { return 0.3 }
        return appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? 0.26 : 0.2
    }

    /// The outline that holds an open fan's members and their group tab together: a hairline and
    /// the faintest fill, in the label colour (light and dark); stronger with Increase Contrast.
    static var bracketEdge: NSColor { NSColor.labelColor.withAlphaComponent(increaseContrast ? 0.45 : 0.14) }
    static var bracketFill: NSColor { NSColor.labelColor.withAlphaComponent(increaseContrast ? 0 : 0.035) }

    /// How strong a group's colours show under its name: soft enough that the label colour stays
    /// readable; a little more in dark mode (darker colours there), less on the opaque Increase
    /// Contrast backing.
    static func tintAlpha(for appearance: NSAppearance) -> CGFloat {
        if increaseContrast { return 0.2 }
        return appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? 0.36 : 0.3
    }
}

/// The surface a tab, the drop box, a tab band or the name field is made of, with `content` on it:
/// `NSGlassEffectView`, the glass of the Dock and Control Center, from macOS 26 on; before that the
/// popover material. It never takes the mouse; its owner does.
@MainActor
final class TabSurface: NSView {
    private let backing: NSView
    /// What lies on the glass, clipped to its shape (the glass' own continuous corners).
    let content: NSView

    init(content: NSView, radius: CGFloat = TabLook.cornerRadius) {
        self.content = content
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.cornerRadius = radius
            glass.style = .regular
            glass.contentView = content
            backing = glass
        } else {
            let material = NSVisualEffectView()
            TabLook.material(material, radius: radius)
            content.autoresizingMask = [.width, .height]
            material.addSubview(content)
            backing = material
        }
        super.init(frame: .zero)
        content.wantsLayer = true
        content.layer?.cornerRadius = radius
        content.layer?.cornerCurve = .continuous
        content.layer?.masksToBounds = true
        backing.autoresizingMask = [.width, .height]
        backing.frame = bounds
        addSubview(backing)
        for part in [self, backing, content] { part.setAccessibilityElement(false) }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// Glass draws its own soft shadow; the older material's panel needs the window's.
    static var needsWindowShadow: Bool {
        if #available(macOS 26.0, *) { return false }
        return true
    }
}
