import AppKit

/// The drawings of the setup assistant's basics (SPEC §2), drawn like little product shots:
/// - Frame and shelves: a monitor on its stand, menu bar and wallpaper, the frame in the middle as
///   a soft highlighted outline with a window in it, shelf windows beside it.
/// - Tabs: a MacBook screen with tabs at its left edge (the tabs' material, an app glyph and the
///   title line along each tab), one tab's window out beside it with a faint Genie trail.
/// Everything is drawn in `draw(_:)` from colours resolved for the view's appearance at draw time,
/// so it follows light and dark mode and the accent colour (MACOS.md fact 126), and stays sharp at
/// any scale. Decoration only: VoiceOver skips it (the text beside it says it all).
final class SetupPicture: NSView, FillsWidth {
    enum Kind { case frameAndShelves, tabs }
    private let kind: Kind

    init(_ kind: Kind) {
        self.kind = kind
        super.init(frame: .zero)
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: 158) }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        switch kind {
        case .frameAndShelves: drawFrameAndShelves()
        case .tabs: drawTabs()
        }
    }

    private var isDark: Bool { effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua }

    // MARK: Frame and shelves

    private func drawFrameAndShelves() {
        let outer = NSRect(x: bounds.midX - 132, y: 26, width: 264, height: 130)
        // The stand: neck and foot in aluminium, behind the display.
        let neck = NSBezierPath()
        neck.move(to: NSPoint(x: bounds.midX - 17, y: outer.minY + 2))
        neck.line(to: NSPoint(x: bounds.midX + 17, y: outer.minY + 2))
        neck.line(to: NSPoint(x: bounds.midX + 13, y: 8))
        neck.line(to: NSPoint(x: bounds.midX - 13, y: 8))
        neck.close()
        aluminium.draw(in: neck, angle: 0)
        let foot = NSBezierPath(roundedRect: NSRect(x: bounds.midX - 38, y: 3, width: 76, height: 5), xRadius: 2.5, yRadius: 2.5)
        aluminium.draw(in: foot, angle: 90)

        let screen = display(outer, radius: 8, bezel: 4)
        withClip(screen, radius: 4) {
            wallpaper(screen)
            let desk = menuBar(screen)
            // The frame: MacBook-sized, in the middle; a window fills it.
            let frame = NSRect(x: desk.midX - desk.width * 0.21, y: desk.minY + 6, width: desk.width * 0.42, height: desk.height - 12)
            let shelfLeft = NSRect(x: desk.minX + 9, y: frame.minY, width: frame.minX - desk.minX - 15, height: frame.height)
            let shelfRight = NSRect(x: frame.maxX + 6, y: frame.minY, width: desk.maxX - frame.maxX - 15, height: frame.height)
            for strip in [shelfLeft, shelfRight] { zone(strip) }
            // Tabs in the middle of the outer edges; the shelves stand beside them.
            NSColor.white.withAlphaComponent(isDark ? 0.45 : 0.8).setFill()
            for x in [desk.minX + 2, desk.maxX - 6] {
                NSBezierPath(roundedRect: NSRect(x: x, y: desk.midY - 7, width: 4, height: 14), xRadius: 1.5, yRadius: 1.5).fill()
            }
            // Shelf windows: 4:3, the shelf's width, stacked from the top.
            let w = shelfLeft.width - 4, h = w * 0.75
            miniWindow(NSRect(x: shelfLeft.minX + 2, y: shelfLeft.maxY - 2 - h, width: w, height: h), accent: .systemOrange)
            miniWindow(NSRect(x: shelfLeft.minX + 2, y: shelfLeft.maxY - 6 - 2 * h, width: w, height: h), accent: .systemGreen)
            miniWindow(NSRect(x: shelfRight.maxX - 2 - w, y: shelfRight.maxY - 2 - h, width: w, height: h), accent: .systemPink)
            highlight(frame)
            miniWindow(frame.insetBy(dx: 3, dy: 3), accent: .controlAccentColor, sidebar: true)
        }
    }

    /// The frame's outline: the accent colour, softly glowing, a light wash inside.
    private func highlight(_ rect: NSRect) {
        let path = NSBezierPath(roundedRect: rect, xRadius: 4, yRadius: 4)
        NSGraphicsContext.saveGraphicsState()
        let glow = NSShadow()
        glow.shadowColor = NSColor.controlAccentColor.withAlphaComponent(0.85)
        glow.shadowBlurRadius = 6
        glow.set()
        NSColor.controlAccentColor.withAlphaComponent(0.18).setFill()
        path.fill()
        NSGraphicsContext.restoreGraphicsState()
        NSColor.controlAccentColor.setStroke()
        path.lineWidth = 1.25
        path.stroke()
    }

    /// A shelf's zone: a faint rounded outline on the wallpaper.
    private func zone(_ rect: NSRect) {
        let path = NSBezierPath(roundedRect: rect, xRadius: 3, yRadius: 3)
        NSColor.white.withAlphaComponent(isDark ? 0.06 : 0.16).setFill()
        path.fill()
        path.setLineDash([2.5, 2], count: 2, phase: 0)
        NSColor.white.withAlphaComponent(isDark ? 0.35 : 0.7).setStroke()
        path.lineWidth = 0.75
        path.stroke()
    }

    // MARK: Tabs

    private func drawTabs() {
        let outer = NSRect(x: bounds.midX - 140, y: 12, width: 280, height: 144)
        // The MacBook's base under the screen, a little wider, with the thumb notch.
        let base = NSBezierPath(roundedRect: NSRect(x: outer.minX - 14, y: 4, width: outer.width + 28, height: 8), xRadius: 3, yRadius: 3)
        aluminium.draw(in: base, angle: 90)
        color(light: .black.withAlphaComponent(0.18), dark: .black.withAlphaComponent(0.4)).setFill()
        NSBezierPath(roundedRect: NSRect(x: bounds.midX - 18, y: 9.5, width: 36, height: 2.5), xRadius: 1.25, yRadius: 1.25).fill()

        let screen = display(outer, radius: 8, bezel: 5)
        withClip(screen, radius: 4) {
            wallpaper(screen)
            let desk = menuBar(screen)
            // A window someone works in, further right.
            miniWindow(NSRect(x: desk.maxX - 108, y: desk.minY + 12, width: 100, height: 72), accent: .systemTeal, sidebar: true)

            // The tabs at the left edge, centred on the usable height; the middle one is out.
            let tab = NSSize(width: 17, height: 36), gap: CGFloat = 4
            let total = 3 * tab.height + 2 * gap
            var y = desk.midY + total / 2
            var tabs: [NSRect] = []
            for _ in 0..<3 {
                y -= tab.height
                tabs.append(NSRect(x: desk.minX + 3, y: y, width: tab.width, height: tab.height))
                y -= gap
            }
            let out = tabs[1]
            let window = NSRect(x: out.maxX + 26, y: out.midY - 33, width: 104, height: 70)
            genieTrail(from: out, to: window)
            let glyphs: [(NSColor, NSColor)] = [(.systemBlue, .systemCyan), (.systemOrange, .systemYellow), (.systemGreen, .systemMint)]
            for (index, rect) in tabs.enumerated() { tabPill(rect, glyph: glyphs[index], isOut: index == 1) }
            miniWindow(window, accent: .systemOrange)
        }
        // The camera notch, over the screen's top edge.
        NSColor.black.setFill()
        let notch = NSRect(x: outer.midX - 14, y: screen.maxY - 4, width: 28, height: 4.5)
        NSBezierPath(roundedRect: notch, xRadius: 2, yRadius: 2).fill()
    }

    /// One tab as CenterFrame draws it: the material pill with a hairline, an app glyph at the
    /// top and the title running along the tab; a tab whose window is out gets the accent wash
    /// and the accent bar on its inner side.
    private func tabPill(_ rect: NSRect, glyph: (NSColor, NSColor), isOut: Bool) {
        let path = NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6)
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = .black.withAlphaComponent(isDark ? 0.5 : 0.18)
        shadow.shadowBlurRadius = 3
        shadow.shadowOffset = NSSize(width: 0, height: -1)
        shadow.set()
        color(light: NSColor(white: 0.98, alpha: 0.86), dark: NSColor(white: 0.22, alpha: 0.88)).setFill()
        path.fill()
        NSGraphicsContext.restoreGraphicsState()
        if isOut {
            NSColor.controlAccentColor.withAlphaComponent(0.18).setFill()
            path.fill()
            NSColor.controlAccentColor.setFill()
            NSBezierPath(roundedRect: NSRect(x: rect.maxX - 3, y: rect.minY + 8, width: 1.5, height: rect.height - 16),
                         xRadius: 0.75, yRadius: 0.75).fill()
        }
        color(light: .black.withAlphaComponent(0.12), dark: .white.withAlphaComponent(0.16)).setStroke()
        let edge = NSBezierPath(roundedRect: rect.insetBy(dx: 0.25, dy: 0.25), xRadius: 5.75, yRadius: 5.75)
        edge.lineWidth = 0.5
        edge.stroke()
        // The app glyph: a tiny rounded square in the app's colours, with a white mark.
        let icon = NSRect(x: rect.midX - 5, y: rect.maxY - 13, width: 10, height: 10)
        let iconPath = NSBezierPath(roundedRect: icon, xRadius: 2.4, yRadius: 2.4)
        NSGradient(starting: glyph.1, ending: glyph.0)?.draw(in: iconPath, angle: -90)
        NSColor.white.withAlphaComponent(0.9).setFill()
        NSBezierPath(ovalIn: icon.insetBy(dx: 3, dy: 3)).fill()
        // The title along the tab.
        NSColor.labelColor.withAlphaComponent(0.38).setFill()
        NSBezierPath(roundedRect: NSRect(x: rect.midX - 0.9, y: rect.minY + 6, width: 1.8, height: icon.minY - rect.minY - 10),
                     xRadius: 0.9, yRadius: 0.9).fill()
    }

    /// The hint of the Genie effect: a soft funnel from the tab to its window, fading out.
    private func genieTrail(from tab: NSRect, to window: NSRect) {
        let path = NSBezierPath()
        let start = tab.maxX - 1, end = window.minX + 1, mid = (start + end) / 2
        path.move(to: NSPoint(x: start, y: tab.maxY - 6))
        path.curve(to: NSPoint(x: end, y: window.maxY - 2), controlPoint1: NSPoint(x: mid, y: tab.maxY - 6),
                   controlPoint2: NSPoint(x: mid, y: window.maxY - 2))
        path.line(to: NSPoint(x: end, y: window.minY + 2))
        path.curve(to: NSPoint(x: start, y: tab.minY + 6), controlPoint1: NSPoint(x: mid, y: window.minY + 2),
                   controlPoint2: NSPoint(x: mid, y: tab.minY + 6))
        path.close()
        let wash = NSColor.white.withAlphaComponent(isDark ? 0.16 : 0.42)
        NSGradient(starting: wash, ending: wash.withAlphaComponent(0.04))?.draw(in: path, angle: 0)
    }

    // MARK: Shared pieces

    /// A display's black bezel with a hairline edge (seen in dark mode too); returns the screen.
    private func display(_ outer: NSRect, radius: CGFloat, bezel: CGFloat) -> NSRect {
        let body = NSBezierPath(roundedRect: outer, xRadius: radius, yRadius: radius)
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = .black.withAlphaComponent(isDark ? 0.6 : 0.22)
        shadow.shadowBlurRadius = 6
        shadow.shadowOffset = NSSize(width: 0, height: -2)
        shadow.set()
        NSColor(white: 0.07, alpha: 1).setFill()
        body.fill()
        NSGraphicsContext.restoreGraphicsState()
        color(light: .black.withAlphaComponent(0.25), dark: .white.withAlphaComponent(0.22)).setStroke()
        let edge = NSBezierPath(roundedRect: outer.insetBy(dx: 0.25, dy: 0.25), xRadius: radius - 0.25, yRadius: radius - 0.25)
        edge.lineWidth = 0.5
        edge.stroke()
        return outer.insetBy(dx: bezel, dy: bezel)
    }

    private func withClip(_ rect: NSRect, radius: CGFloat, _ body: () -> Void) {
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).addClip()
        body()
        NSGraphicsContext.restoreGraphicsState()
    }

    /// A soft macOS-like wallpaper: a diagonal gradient with a light bloom; deeper in dark mode.
    private func wallpaper(_ rect: NSRect) {
        let colors = isDark
            ? [NSColor(srgbRed: 0.10, green: 0.16, blue: 0.36, alpha: 1), NSColor(srgbRed: 0.25, green: 0.15, blue: 0.40, alpha: 1),
               NSColor(srgbRed: 0.42, green: 0.20, blue: 0.36, alpha: 1)]
            : [NSColor(srgbRed: 0.53, green: 0.72, blue: 0.97, alpha: 1), NSColor(srgbRed: 0.72, green: 0.70, blue: 0.97, alpha: 1),
               NSColor(srgbRed: 0.97, green: 0.78, blue: 0.86, alpha: 1)]
        NSGradient(colors: colors)?.draw(in: rect, angle: -30)
        let bloom = NSGradient(starting: NSColor.white.withAlphaComponent(isDark ? 0.10 : 0.35), ending: NSColor.white.withAlphaComponent(0))
        bloom?.draw(fromCenter: NSPoint(x: rect.minX + rect.width * 0.3, y: rect.maxY - rect.height * 0.25), radius: 0,
                    toCenter: NSPoint(x: rect.minX + rect.width * 0.3, y: rect.maxY - rect.height * 0.25), radius: rect.width * 0.55,
                    options: [])
    }

    /// The menu bar: a translucent strip with the Apple mark, a few menus and the clock.
    /// Returns the desktop below it.
    private func menuBar(_ screen: NSRect) -> NSRect {
        let height: CGFloat = 7
        let bar = NSRect(x: screen.minX, y: screen.maxY - height, width: screen.width, height: height)
        color(light: .white.withAlphaComponent(0.55), dark: .black.withAlphaComponent(0.35)).setFill()
        bar.fill()
        let ink = color(light: .black.withAlphaComponent(0.65), dark: .white.withAlphaComponent(0.75))
        ink.setFill()
        NSBezierPath(ovalIn: NSRect(x: bar.minX + 6, y: bar.midY - 1.75, width: 3.5, height: 3.5)).fill()
        var x = bar.minX + 14
        for (index, width) in [CGFloat(9), 7, 6, 8, 6].enumerated() {
            (index == 0 ? ink : ink.withAlphaComponent(0.45)).setFill()
            NSBezierPath(roundedRect: NSRect(x: x, y: bar.midY - 1, width: width, height: 2), xRadius: 1, yRadius: 1).fill()
            x += width + 4
        }
        ink.withAlphaComponent(0.45).setFill()
        var right = bar.maxX - 6
        for width in [CGFloat(14), 4, 4, 4] {
            right -= width
            NSBezierPath(roundedRect: NSRect(x: right, y: bar.midY - 1, width: width, height: 2), xRadius: 1, yRadius: 1).fill()
            right -= 3
        }
        return NSRect(x: screen.minX, y: screen.minY, width: screen.width, height: screen.height - height)
    }

    /// A small window as macOS draws one: shadow, title bar with traffic lights, a sidebar if
    /// asked, a coloured header and lines of text.
    private func miniWindow(_ rect: NSRect, accent: NSColor, sidebar: Bool = false) {
        let radius = min(4, rect.height * 0.08)
        let body = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = .black.withAlphaComponent(isDark ? 0.55 : 0.25)
        shadow.shadowBlurRadius = max(2, rect.height * 0.06)
        shadow.shadowOffset = NSSize(width: 0, height: -1)
        shadow.set()
        color(light: .white, dark: NSColor(white: 0.17, alpha: 1)).setFill()
        body.fill()
        NSGraphicsContext.restoreGraphicsState()

        NSGraphicsContext.saveGraphicsState()
        body.addClip()
        let titleHeight = max(5, min(9, rect.height * 0.13))
        let title = NSRect(x: rect.minX, y: rect.maxY - titleHeight, width: rect.width, height: titleHeight)
        color(light: NSColor(white: 0.95, alpha: 1), dark: NSColor(white: 0.23, alpha: 1)).setFill()
        title.fill()
        let dot = max(1.6, titleHeight * 0.42)
        for (index, light) in [NSColor(srgbRed: 1, green: 0.37, blue: 0.34, alpha: 1), NSColor(srgbRed: 1, green: 0.74, blue: 0.18, alpha: 1),
                               NSColor(srgbRed: 0.16, green: 0.78, blue: 0.25, alpha: 1)].enumerated() {
            light.setFill()
            NSBezierPath(ovalIn: NSRect(x: rect.minX + titleHeight * 0.55 + CGFloat(index) * dot * 1.6, y: title.midY - dot / 2,
                                        width: dot, height: dot)).fill()
        }
        var content = NSRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height - titleHeight)
        if sidebar {
            let side = NSRect(x: content.minX, y: content.minY, width: content.width * 0.26, height: content.height)
            color(light: NSColor(white: 0.93, alpha: 1), dark: NSColor(white: 0.21, alpha: 1)).setFill()
            side.fill()
            textLines(in: side.insetBy(dx: side.width * 0.18, dy: 4), count: 4, ink: 0.18)
            content = NSRect(x: side.maxX, y: content.minY, width: content.width - side.width, height: content.height)
        }
        let inset = max(2.5, content.width * 0.08)
        let inner = content.insetBy(dx: inset, dy: max(2.5, content.height * 0.1))
        let header = NSRect(x: inner.minX, y: inner.maxY - inner.height * 0.34, width: inner.width, height: inner.height * 0.34)
        accent.withAlphaComponent(isDark ? 0.75 : 0.85).setFill()
        NSBezierPath(roundedRect: header, xRadius: 1.5, yRadius: 1.5).fill()
        textLines(in: NSRect(x: inner.minX, y: inner.minY, width: inner.width, height: inner.height * 0.56), count: 3, ink: 0.22)
        NSGraphicsContext.restoreGraphicsState()

        color(light: .black.withAlphaComponent(0.14), dark: .white.withAlphaComponent(0.14)).setStroke()
        let edge = NSBezierPath(roundedRect: rect.insetBy(dx: 0.25, dy: 0.25), xRadius: radius, yRadius: radius)
        edge.lineWidth = 0.5
        edge.stroke()
    }

    /// Grey bars standing for text, the last one shorter.
    private func textLines(in rect: NSRect, count: Int, ink: CGFloat) {
        guard rect.height > 2, rect.width > 2 else { return }
        let step = rect.height / CGFloat(count)
        let thickness = min(1.6, step * 0.5)
        NSColor.labelColor.withAlphaComponent(ink).setFill()
        for index in 0..<count {
            let width = index == count - 1 ? rect.width * 0.6 : rect.width
            let y = rect.maxY - step * CGFloat(index) - step / 2 - thickness / 2
            NSBezierPath(roundedRect: NSRect(x: rect.minX, y: y, width: width, height: thickness),
                         xRadius: thickness / 2, yRadius: thickness / 2).fill()
        }
    }

    private var aluminium: NSGradient {
        isDark
            ? NSGradient(starting: NSColor(white: 0.55, alpha: 1), ending: NSColor(white: 0.36, alpha: 1))!
            : NSGradient(starting: NSColor(white: 0.86, alpha: 1), ending: NSColor(white: 0.70, alpha: 1))!
    }

    /// A colour for light and one for dark mode, chosen by the view's appearance at draw time.
    private func color(light: NSColor, dark: NSColor) -> NSColor { isDark ? dark : light }
}
