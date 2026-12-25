import AppKit

// Building blocks shared by CenterFrame's own windows (setup assistant, Settings): system fonts,
// standard controls, closures instead of selectors, Auto Layout. Light and dark mode come from
// the dynamic system colours; nothing here caches a resolved colour.

/// CenterFrame's own windows. An accessory app has no main menu, so Esc, ⌘W and ⌘C are handled
/// here. The owner keeps the window (it is not released when closed).
class AppWindow: NSWindow {
    /// Esc closes the setup assistant (like a sheet); Settings windows stay open on Esc, as in
    /// Apple's apps (⌘W closes them).
    var closesOnEscape = true

    init(title: String, size: NSSize, resizable: Bool) {
        let style: NSWindow.StyleMask = resizable ? [.titled, .closable, .resizable] : [.titled, .closable]
        super.init(contentRect: NSRect(origin: .zero, size: size), styleMask: style, backing: .buffered, defer: false)
        self.title = title
        isReleasedWhenClosed = false
        autorecalculatesKeyViewLoop = true
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if super.performKeyEquivalent(with: event) { return true }
        guard event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command else { return false }
        switch event.charactersIgnoringModifiers {
        case "w":
            performClose(nil)
            return true
        case "c":
            return NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: self)
        default:
            return false
        }
    }

    override func cancelOperation(_ sender: Any?) {
        if closesOnEscape { performClose(sender) }
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {   // Esc
            if closesOnEscape { performClose(nil) }
        } else {
            super.keyDown(with: event)
        }
    }

    /// Puts the window in front, also when macOS declines to activate an accessory app
    /// (no click; MACOS.md fact 122).
    func present() {
        NSApp.activate()
        makeKeyAndOrderFront(nil)
        orderFrontRegardless()
    }
}

// MARK: Actions as closures

@MainActor private var actionTargetKey: UInt8 = 0

/// Holds a control's closure; kept alive by the control itself (associated object).
@MainActor
private final class ActionTarget: NSObject {
    let handler: @MainActor () -> Void
    init(_ handler: @escaping @MainActor () -> Void) { self.handler = handler }
    @objc func fire(_ sender: Any?) { handler() }
}

extension NSControl {
    /// Runs `handler` when the control fires (click, switch, slider move). Capture the control
    /// and its owner weakly in it.
    func onAction(_ handler: @escaping @MainActor () -> Void) {
        let target = ActionTarget(handler)
        objc_setAssociatedObject(self, &actionTargetKey, target, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        self.target = target
        action = #selector(ActionTarget.fire(_:))
    }
}

// MARK: Views

/// Views a column stretches to its full width (text that wraps, separators, panels, rows that
/// lay out their own content). Everything else keeps its natural width.
protocol FillsWidth: NSView {}

/// A label that wraps at the width Auto Layout gives it: after each layout it takes its width as
/// its wrapping width, so its height follows.
final class WrappingLabel: NSTextField, FillsWidth {
    /// The height the cell really needs at that width: the default came out a line short when
    /// the text only just did not fit (the last line of a Settings note was cut off).
    override var intrinsicContentSize: NSSize {
        let natural = super.intrinsicContentSize
        guard let cell, preferredMaxLayoutWidth > 0 else { return natural }
        let needed = cell.cellSize(forBounds: NSRect(x: 0, y: 0, width: preferredMaxLayoutWidth, height: .greatestFiniteMagnitude))
        return NSSize(width: natural.width, height: max(natural.height, ceil(needed.height)))
    }

    override var stringValue: String {
        get { super.stringValue }
        set {
            super.stringValue = newValue
            keepWordsWhole()
        }
    }

    /// Wraps between words only: macOS hyphenates wrapping labels by itself ("Mac-Book",
    /// "Center-Frame"), which reads badly in short lines. The text is set again with the label's
    /// font, colour and alignment and hyphenation off; call it again after changing those.
    func keepWordsWhole() {
        guard !stringValue.isEmpty else { return }
        let style = NSMutableParagraphStyle()
        style.alignment = alignment
        style.hyphenationFactor = 0
        style.usesDefaultHyphenation = false
        var attributes: [NSAttributedString.Key: Any] = [.paragraphStyle: style]
        if let font { attributes[.font] = font }
        if let textColor { attributes[.foregroundColor] = textColor }
        attributedStringValue = NSAttributedString(string: stringValue, attributes: attributes)
    }

    override func layout() {
        super.layout()
        if abs(preferredMaxLayoutWidth - bounds.width) > 0.5 {
            preferredMaxLayoutWidth = bounds.width
            invalidateIntrinsicContentSize()
        }
    }
}

/// A vertical stack whose wrapping text, separators and panels span its full width.
final class Column: NSStackView, FillsWidth {}

final class Separator: NSBox, FillsWidth {}

/// A rounded, lightly tinted area (the display list and the help box in the setup assistant). The colour is
/// re-resolved on every appearance change (MACOS.md fact 126).
final class Panel: NSView, FillsWidth {
    private let radius: CGFloat
    private let fill: NSColor

    init(_ content: NSView, inset: NSEdgeInsets, radius: CGFloat = 8, fill: NSColor = .quaternaryLabelColor) {
        self.radius = radius
        self.fill = fill
        super.init(frame: .zero)
        wantsLayer = true
        UI.pin(content, in: self, insets: inset)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        layer?.cornerRadius = radius
        layer?.cornerCurve = .continuous
        effectiveAppearance.performAsCurrentDrawingAppearance { layer?.backgroundColor = fill.cgColor }
    }
}

/// A settings line: a right-aligned caption, the control, and optionally a value on the right.
/// A slider stretches across the free width; a checkbox or switch keeps its size.
final class FormRow: NSView, FillsWidth {
    private static let captionWidth: CGFloat = 130

    init(_ caption: String, control: NSView, value: NSView? = nil, stretch: Bool = false) {
        super.init(frame: .zero)
        let captionLabel = NSTextField(labelWithString: caption.isEmpty ? "" : caption + ":")
        captionLabel.alignment = .right
        let views = [captionLabel, control] + (value.map { [$0] } ?? [])
        for view in views {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        let end = value?.leadingAnchor ?? trailingAnchor
        var constraints = [
            captionLabel.leadingAnchor.constraint(equalTo: leadingAnchor),
            captionLabel.widthAnchor.constraint(equalToConstant: Self.captionWidth),
            control.leadingAnchor.constraint(equalTo: captionLabel.trailingAnchor, constant: 8),
            stretch ? control.trailingAnchor.constraint(equalTo: end, constant: -8)
                : control.trailingAnchor.constraint(lessThanOrEqualTo: end, constant: -8),
            control.topAnchor.constraint(equalTo: topAnchor),
            control.bottomAnchor.constraint(equalTo: bottomAnchor),
            captionLabel.centerYAnchor.constraint(equalTo: control.centerYAnchor),
        ]
        if let value {
            constraints += [
                value.trailingAnchor.constraint(equalTo: trailingAnchor),
                value.widthAnchor.constraint(equalToConstant: 70),
                value.centerYAnchor.constraint(equalTo: control.centerYAnchor),
            ]
        }
        NSLayoutConstraint.activate(constraints)
    }

    required init?(coder: NSCoder) { fatalError("not used") }
}

// MARK: Factories

@MainActor
enum UI {
    static func font(_ style: NSFont.TextStyle, weight: NSFont.Weight? = nil) -> NSFont {
        let base = NSFont.preferredFont(forTextStyle: style)
        guard let weight else { return base }
        return .systemFont(ofSize: base.pointSize, weight: weight)
    }

    /// Text that wraps; inside a `Column` it spans the column's width.
    static func label(_ text: String, font: NSFont = UI.font(.body), color: NSColor = .labelColor,
                      alignment: NSTextAlignment = .natural) -> WrappingLabel {
        let label = WrappingLabel(wrappingLabelWithString: text)
        label.font = font
        label.textColor = color
        label.alignment = alignment
        label.isSelectable = false
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.keepWordsWhole()
        return label
    }

    /// Smaller grey text for hints.
    static func note(_ text: String, alignment: NSTextAlignment = .natural) -> WrappingLabel {
        label(text, font: font(.callout), color: .secondaryLabelColor, alignment: alignment)
    }

    static func heading(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = font(.headline)
        return label
    }

    /// The title of a setup step: the step's symbol in the accent colour, in the same 28 pt column
    /// as the rows below it, and the title, so title and rows share one left edge for the text.
    static func stepTitle(_ text: String, symbol: String) -> NSView {
        let title = NSTextField(labelWithString: text)
        title.font = font(.title2, weight: .semibold)
        // The title's own size, so wide symbols (display.2) still fit the 28 pt column.
        let icon = image(symbol, size: title.font?.pointSize ?? 17, color: .controlAccentColor, weight: .semibold)
        let view = NSView()
        for item in [icon, title] {
            item.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(item)
        }
        NSLayoutConstraint.activate([
            icon.centerXAnchor.constraint(equalTo: view.leadingAnchor, constant: InfoRow.leadWidth / 2),
            icon.centerYAnchor.constraint(equalTo: title.centerYAnchor),
            title.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: InfoRow.leadWidth + InfoRow.leadGap),
            title.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor),
            title.topAnchor.constraint(equalTo: view.topAnchor),
            title.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        return view
    }

    static func image(_ symbol: String, size: CGFloat, color: NSColor, weight: NSFont.Weight = .medium) -> NSImageView {
        let view = NSImageView()
        view.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        view.symbolConfiguration = .init(pointSize: size, weight: weight)
        view.contentTintColor = color
        view.setAccessibilityElement(false)
        return view
    }

    /// A row symbol: one size and weight everywhere (`InfoRow`, `DisplayRowView`), tinted grey.
    static func rowSymbol(_ symbol: String?, tint: NSColor = .secondaryLabelColor) -> NSImageView {
        let view = image(symbol ?? "circle", size: InfoRow.symbolSize, color: tint, weight: InfoRow.symbolWeight)
        if symbol == nil { view.image = nil }
        view.setContentHuggingPriority(.required, for: .horizontal)
        view.setContentHuggingPriority(.required, for: .vertical)
        return view
    }

    static func button(_ title: String, symbol: String? = nil, action: @escaping @MainActor () -> Void) -> NSButton {
        let button = NSButton(title: title, target: nil, action: nil)
        if let symbol {
            button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            button.imagePosition = .imageLeading
        }
        button.onAction(action)
        return button
    }

    static func row(_ views: [NSView], spacing: CGFloat = 8) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = .horizontal
        stack.spacing = spacing
        return stack
    }

    /// A vertical stack; views marked `FillsWidth` span its width, the rest keep their size.
    static func column(_ views: [NSView], spacing: CGFloat = 12, alignment: NSLayoutConstraint.Attribute = .leading) -> Column {
        let stack = Column(views: views)
        stack.orientation = .vertical
        stack.alignment = alignment
        stack.spacing = spacing
        for view in views where view is FillsWidth {
            view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        return stack
    }

    static func separator() -> Separator {
        let box = Separator()
        box.boxType = .separator
        return box
    }

    /// Pins `view` to all four edges of `container`. `bottomFlexible`: content stays at the top
    /// and the container may be taller.
    static func pin(_ view: NSView, in container: NSView, insets: NSEdgeInsets, bottomFlexible: Bool = false) {
        view.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(view)
        NSLayoutConstraint.activate([
            view.topAnchor.constraint(equalTo: container.topAnchor, constant: insets.top),
            view.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: insets.left),
            view.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -insets.right),
            bottomFlexible
                ? view.bottomAnchor.constraint(lessThanOrEqualTo: container.bottomAnchor, constant: -insets.bottom)
                : view.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -insets.bottom),
        ])
    }

    /// Puts `view` into `container` inside a vertical scroll view: it spans the width, and it
    /// scrolls when it is taller than the space, so a small window never cuts anything off.
    static func pinScrolling(_ view: NSView, in container: NSView, insets: NSEdgeInsets) {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        let document = FlippedView()
        document.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = document
        pin(scroll, in: container, insets: NSEdgeInsets())
        pin(view, in: document, insets: insets, bottomFlexible: true)
        // As tall as the content, at least as tall as the visible area.
        let fill = document.heightAnchor.constraint(equalTo: scroll.contentView.heightAnchor)
        fill.priority = .defaultLow
        NSLayoutConstraint.activate([
            document.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            document.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            document.trailingAnchor.constraint(equalTo: scroll.contentView.trailingAnchor),
            document.heightAnchor.constraint(greaterThanOrEqualTo: scroll.contentView.heightAnchor),
            fill,
        ])
    }

    static func insets(_ all: CGFloat) -> NSEdgeInsets { NSEdgeInsets(top: all, left: all, bottom: all, right: all) }
}

/// Lays out from the top, so scrolled content starts at its top.
final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}
