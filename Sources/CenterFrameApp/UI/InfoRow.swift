import AppKit

/// The one row layout of the setup assistant and Settings: a symbol in a fixed column, the text
/// wrapping beside it, and optionally key caps or a control on the right. Every row of a step
/// therefore starts its text at the same x, the symbol sits on the middle of the first line
/// (not on the middle of a paragraph), and no sentence is ever cut off (MACOS.md fact 129).
///
///     [symbol]  text, wrapping …                [⌃⇧F3]
///               grey detail, wrapping …
///               [controls below, in the text column]
final class InfoRow: NSView, FillsWidth {
    /// The symbol column and the gap after it: text starts 36 pt in (DisplayRowView uses the same).
    static let leadWidth: CGFloat = 28
    static let leadGap: CGFloat = 8
    /// One size and weight for every row symbol, setup and Settings alike.
    static let symbolSize: CGFloat = 15
    static let symbolWeight: NSFont.Weight = .regular

    private let lead: NSView
    private let label: WrappingLabel
    private let font: NSFont

    /// - Parameters:
    ///   - symbol: an SF Symbol name; `image` instead takes any template image (the menu bar icon),
    ///     `lead` any view (a spinner). Nothing: the column stays empty, the text still aligns.
    ///   - keys: real keys only, drawn as key caps on the right.
    ///   - accessory: a control on the right (a button), on the first line's baseline.
    ///   - below: views in the text column under the text (buttons, more notes).
    init(symbol: String? = nil, image: NSImage? = nil, lead: NSView? = nil, tint: NSColor = .secondaryLabelColor,
         text: String, font: NSFont = UI.font(.body), color: NSColor = .labelColor, detail: String? = nil,
         keys: [String] = [], accessory: NSView? = nil, below: [NSView] = []) {
        self.font = font
        label = UI.label(text, font: font, color: color)
        if let lead {
            self.lead = lead
        } else {
            let view = UI.rowSymbol(symbol, tint: tint)
            if let image { view.image = image }
            self.lead = view
        }
        super.init(frame: .zero)

        var texts: [NSView] = [label]
        if let detail { texts.append(UI.note(detail)) }
        let column = UI.column(texts + below, spacing: 4)
        if !below.isEmpty, let last = texts.last { column.setCustomSpacing(10, after: last) }

        let trailing: NSView? = keys.isEmpty ? accessory : KeyCaps(keys)
        for view in [self.lead, column] + (trailing.map { [$0] } ?? []) {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        // The middle of the first line: its baseline less half the capital height.
        let lineMiddle = label.firstBaselineAnchor
        let topToText = column.topAnchor.constraint(equalTo: topAnchor)
        topToText.priority = .defaultHigh
        let hug = bottomAnchor.constraint(equalTo: column.bottomAnchor)
        hug.priority = .defaultLow
        var constraints = [
            self.lead.centerXAnchor.constraint(equalTo: leadingAnchor, constant: Self.leadWidth / 2),
            self.lead.centerYAnchor.constraint(equalTo: lineMiddle, constant: -font.capHeight / 2),
            self.lead.topAnchor.constraint(greaterThanOrEqualTo: topAnchor),
            self.lead.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor),
            self.lead.widthAnchor.constraint(lessThanOrEqualToConstant: Self.leadWidth),
            column.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.leadWidth + Self.leadGap),
            column.topAnchor.constraint(greaterThanOrEqualTo: topAnchor),
            topToText,
            column.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor),
            hug,
        ]
        if let trailing {
            trailing.setContentHuggingPriority(.required, for: .horizontal)
            trailing.setContentCompressionResistancePriority(.required, for: .horizontal)
            constraints += [
                column.trailingAnchor.constraint(equalTo: trailing.leadingAnchor, constant: -12),
                trailing.trailingAnchor.constraint(equalTo: trailingAnchor),
                trailing.topAnchor.constraint(greaterThanOrEqualTo: topAnchor),
                trailing.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor),
                trailing is KeyCaps
                    ? trailing.centerYAnchor.constraint(equalTo: lineMiddle, constant: -font.capHeight / 2)
                    : trailing.firstBaselineAnchor.constraint(equalTo: label.firstBaselineAnchor),
            ]
        } else {
            constraints.append(column.trailingAnchor.constraint(equalTo: trailingAnchor))
        }
        NSLayoutConstraint.activate(constraints)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// For rows whose words change (a status that follows a permission).
    func set(_ text: String, symbol: String, tint: NSColor) {
        label.stringValue = text
        if let image = lead as? NSImageView {
            image.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            image.contentTintColor = tint
        }
    }
}

/// Real keys as key caps, side by side: a light rounded key with a hairline and a slightly
/// heavier lower edge, like the keys on the keyboard. Drawn in `draw(_:)`, so it follows light
/// and dark mode (MACOS.md fact 126).
final class KeyCaps: NSView {
    private let keys: [String]
    private static let font = NSFont.systemFont(ofSize: 12, weight: .medium)
    private static let height: CGFloat = 20, padding: CGFloat = 6, minWidth: CGFloat = 22, gap: CGFloat = 4

    init(_ keys: [String]) {
        self.keys = keys
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityLabel(keys.joined(separator: " or "))
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private static func attributed(_ key: String) -> NSAttributedString {
        NSAttributedString(string: key, attributes: [.font: font, .foregroundColor: NSColor.labelColor])
    }

    private static func width(_ key: String) -> CGFloat {
        max(minWidth, ceil(attributed(key).size().width) + 2 * padding)
    }

    override var intrinsicContentSize: NSSize {
        let widths = keys.map(Self.width)
        return NSSize(width: widths.reduce(0, +) + CGFloat(max(keys.count - 1, 0)) * Self.gap, height: Self.height + 1)
    }

    override func draw(_ dirtyRect: NSRect) {
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        var x: CGFloat = 0
        for key in keys {
            let width = Self.width(key)
            let rect = NSRect(x: x, y: 1, width: width, height: Self.height)
            // The lower edge: the same shape 1 pt lower, a little darker.
            NSColor.black.withAlphaComponent(dark ? 0.45 : 0.16).setFill()
            NSBezierPath(roundedRect: rect.offsetBy(dx: 0, dy: -1), xRadius: 5, yRadius: 5).fill()
            let cap = NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5)
            (dark ? NSColor.white.withAlphaComponent(0.14) : NSColor.white).setFill()
            cap.fill()
            NSColor.labelColor.withAlphaComponent(dark ? 0.10 : 0.14).setStroke()
            let edge = NSBezierPath(roundedRect: rect.insetBy(dx: 0.25, dy: 0.25), xRadius: 4.75, yRadius: 4.75)
            edge.lineWidth = 0.5
            edge.stroke()
            let text = Self.attributed(key)
            let size = text.size()
            text.draw(at: NSPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2 + 0.5))
            x += width + Self.gap
        }
    }
}
