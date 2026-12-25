import AppKit
import CenterFrameCore

/// Draws what a tab shows on top of its material: a group's colour gradient, a hover or "out"
/// wash, the accent edge of a window that is out, the ring of a tab armed for grouping, the
/// hairline, the icon and the label along the tab (`TabNames`). A group tab has no icon: its name
/// runs along the whole tab. Drawn in `draw(_:)`, so every colour is resolved for the current
/// appearance at draw time, and the text is laid out along the tab's full length (no rotated text
/// field, MACOS.md fact 88).
final class TabFace: NSView {
    var icon: NSImage?
    /// A window's tab: its label ("Safari", "Safari · GitHub"); a group tab: its name.
    var text = ""
    /// What tells a window's tab apart from its app's other tabs ("GitHub"): shown alone when the
    /// whole label does not fit.
    var short: String?
    var side: ShelfSide = .left
    var isMirror = false
    /// A group tab: the members' colours top to bottom, and its name (always shown, cut if need be).
    var tint: [NSColor] = [] { didSet { needsDisplay = true } }
    var isGroup = false
    /// Its window is out beside it.
    var isOut = false { didSet { if isOut != oldValue { needsDisplay = true } } }
    /// Pinned by a click: its window stays out (or a group's fan stays open) until the next click.
    var isPinned = false { didSet { if isPinned != oldValue { needsDisplay = true } } }
    /// The mouse is on it.
    var isHovered = false { didSet { if isHovered != oldValue { needsDisplay = true } } }
    /// Another tab is held over it: let go, the two make a group (SPEC §7 "Groups").
    var isArmed = false { didSet { if isArmed != oldValue { needsDisplay = true } } }

    private static let margin: CGFloat = 9
    private static let iconGap: CGFloat = 5

    override var isFlipped: Bool { false }
    override var allowsVibrancy: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        // Washes fill the whole face: the surface clips them to the glass' own corners.
        let shape = NSBezierPath(rect: bounds)
        if TabLook.increaseContrast {
            // Opaque under Increase Contrast: the wallpaper must not show through behind the text.
            NSColor.windowBackgroundColor.setFill()
            shape.fill()
        }
        drawTint(in: shape)
        if isPinned, !isArmed {
            TabLook.pinnedColor.withAlphaComponent(TabLook.pinnedWash(for: effectiveAppearance)).setFill()
            shape.fill()
        } else if isOut || isArmed {
            NSColor.controlAccentColor.withAlphaComponent(isArmed ? 0.24 : 0.16).setFill()
            shape.fill()
        } else if isHovered {
            NSColor.labelColor.withAlphaComponent(0.07).setFill()
            shape.fill()
        }
        if isArmed {
            NSColor.controlAccentColor.setStroke()
            let ring = NSBezierPath(roundedRect: bounds.insetBy(dx: 1.5, dy: 1.5), xRadius: TabLook.cornerRadius - 1.5,
                                    yRadius: TabLook.cornerRadius - 1.5)
            ring.lineWidth = 2
            ring.stroke()
        } else if TabLook.drawsEdge {
            TabLook.edgeColor.setStroke()
            let edge = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: TabLook.cornerRadius - 0.5,
                                    yRadius: TabLook.cornerRadius - 0.5)
            edge.lineWidth = TabLook.edgeWidth
            edge.stroke()
        }
        if isOut || isPinned { drawOutEdge() }

        let thickness = bounds.width - 12
        var top = bounds.maxY - Self.margin
        if let icon {
            let iconSize: CGFloat = bounds.height < 64 ? 26 : 30
            let iconRect = NSRect(x: bounds.midX - iconSize / 2, y: top - iconSize, width: iconSize, height: iconSize)
            icon.draw(in: iconRect, from: .zero, operation: .sourceOver, fraction: isMirror ? 0.75 : 1)
            top = iconRect.minY - Self.iconGap
        }
        let bottom = Self.margin - 1
        let length = top - bottom
        let fit = isGroup ? TabTitleFit.name(text, length: length, thickness: thickness)
            : TabTitleFit.choose(label: text, short: short, length: length, thickness: thickness)
        guard let fit else { return }
        drawAlong(fit, centre: NSPoint(x: bounds.midX, y: bottom + length / 2), length: length, thickness: thickness)
    }

    /// A group's colours as a soft vertical gradient under the text (first member on top),
    /// light enough that the label colour stays readable in light and dark mode.
    private func drawTint(in shape: NSBezierPath) {
        guard !tint.isEmpty else { return }
        let alpha = TabLook.tintAlpha(for: effectiveAppearance)
        let stops = TabGroupGradient.stops(tint.map { color in
            let c = color.usingColorSpace(.sRGB) ?? color
            return RGB(red: c.redComponent, green: c.greenComponent, blue: c.blueComponent)
        })
        let colors = stops.map { NSColor(srgbRed: $0.color.red, green: $0.color.green, blue: $0.color.blue, alpha: alpha) }
        var locations = stops.map { CGFloat($0.location) }
        guard let gradient = NSGradient(colors: colors, atLocations: &locations, colorSpace: .sRGB) else { return }
        // Angle -90: from the top edge down.
        gradient.draw(in: shape, angle: -90)
    }

    /// The edge a window came out on: a short accent mark at the middle of the tab's inner side, like
    /// the Dock's mark for a running app (in the pinned colour while pinned).
    private func drawOutEdge() {
        let width: CGFloat = 3
        let x = side.outerEdgeIsLeft ? bounds.maxX - width - 2 : bounds.minX + 2
        let height = min(max(bounds.height - 32, 8), 28)
        let bar = NSRect(x: x, y: bounds.midY - height / 2, width: width, height: height)
        (isPinned ? TabLook.pinnedColor : NSColor.controlAccentColor).setFill()
        NSBezierPath(roundedRect: bar, xRadius: width / 2, yRadius: width / 2).fill()
    }

    /// The text along the tab: bottom-up on the left side, top-down on the right, like a book spine.
    private func drawAlong(_ fit: TabTitleFit.Fit, centre: NSPoint, length: CGFloat, thickness: CGFloat) {
        guard let context = NSGraphicsContext.current else { return }
        context.saveGraphicsState()
        let transform = NSAffineTransform()
        transform.translateX(by: centre.x, yBy: centre.y)
        transform.rotate(byDegrees: side.outerEdgeIsLeft ? 90 : -90)
        transform.concat()
        let text = TabTitleFit.attributed(fit, color: isMirror ? .secondaryLabelColor : .labelColor)
        let height = min(TabTitleFit.height(of: text, length: length), thickness)
        text.draw(with: NSRect(x: -length / 2, y: -height / 2, width: length, height: height),
                  options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        context.restoreGraphicsState()
    }
}

/// Which text a tab shows (SPEC §7 "Look"): a window's label (`TabNames`) or a group's name, as it
/// fits. Up to two lines across the tab, 11 pt, 10 pt if needed.
@MainActor
enum TabTitleFit {
    struct Fit: Equatable {
        let text: String
        let size: CGFloat
    }

    static let sizes: [CGFloat] = [11, 10]

    static func font(_ size: CGFloat) -> NSFont { .systemFont(ofSize: size, weight: .medium) }

    static func attributed(_ fit: Fit, color: NSColor) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byWordWrapping
        paragraph.allowsDefaultTighteningForTruncation = true
        return NSAttributedString(string: fit.text, attributes: [.font: font(fit.size), .foregroundColor: color, .paragraphStyle: paragraph])
    }

    static func height(of text: NSAttributedString, length: CGFloat) -> CGFloat {
        ceil(text.boundingRect(with: NSSize(width: max(length, 1), height: .greatestFiniteMagnitude),
                               options: [.usesLineFragmentOrigin]).height)
    }

    /// The height text lays out per line at this size (as `height(of:)` measures it).
    private static func lineHeight(_ size: CGFloat) -> CGFloat {
        height(of: attributed(Fit(text: "Xg", size: size), color: .labelColor), length: 1000)
    }

    /// How many lines fit across the tab at this size (one or two).
    private static func lines(_ size: CGFloat, thickness: CGFloat) -> Int {
        thickness >= 2 * lineHeight(size) ? 2 : 1
    }

    /// Whether `text` fits whole across the tab: in one line, or two when it has two words or
    /// more (a single word is never broken in the middle: "Find / er").
    private static func fits(_ text: String, _ size: CGFloat, length: CGFloat, thickness: CGFloat) -> Bool {
        let words = text.split(whereSeparator: \.isWhitespace).count
        let allowed = min(lines(size, thickness: thickness), max(words, 1))
        let h = height(of: attributed(Fit(text: text, size: size), color: .labelColor), length: length)
        return h <= CGFloat(allowed) * lineHeight(size) + 0.5
    }

    /// A group's name (SPEC §7 "Groups"): whole at 11 or 10 pt when it fits, else cut with "…"
    /// (a group tab has no icon that could stand for it).
    static func name(_ name: String, length: CGFloat, thickness: CGFloat) -> Fit? {
        guard length >= 14, !name.isEmpty else { return nil }
        for size in sizes where fits(name, size, length: length, thickness: thickness) { return Fit(text: name, size: size) }
        return Fit(text: name, size: sizes[sizes.count - 1])
    }

    /// A window's tab: its whole label, else the part that tells it apart from its app's other
    /// tabs, each whole at 11 or 10 pt; else nothing (the icon alone says which app it is). Never
    /// cut: "Mu…" says less than the icon.
    static func choose(label: String, short: String?, length: CGFloat, thickness: CGFloat) -> Fit? {
        guard length >= 14 else { return nil }
        for text in [label, short].compactMap({ $0 }) where !text.isEmpty {
            for size in sizes where fits(text, size, length: length, thickness: thickness) { return Fit(text: text, size: size) }
        }
        return nil
    }
}
