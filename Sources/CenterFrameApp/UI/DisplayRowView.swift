import AppKit
import CenterFrameCore

/// One display as a row: its symbol (laptop or monitor) in the 28 pt column `InfoRow` uses, its
/// name, a grey line under it that wraps, and its on switch. Symbol and switch sit on the line
/// between name and detail, so they stay with the name when the detail runs to several lines.
/// Settings › Displays and the setup assistant's Displays step show the same rows; the setup
/// step also uses one without a switch for "No monitor connected".
@MainActor
final class DisplayRowView: NSView, FillsWidth {
    private let toggle: NSSwitch?

    var isEditable: Bool {
        get { toggle?.isEnabled ?? false }
        set { toggle?.isEnabled = newValue }
    }

    convenience init(_ row: SettingsController.DisplayRow, detail: String, onToggle: @escaping @MainActor (Bool) -> Void) {
        let toggle = NSSwitch()
        toggle.state = row.isOn ? .on : .off
        toggle.controlSize = .small
        toggle.setAccessibilityLabel("CenterFrame on \(row.name)")
        toggle.onAction { [weak toggle] in
            guard let toggle else { return }
            onToggle(toggle.state == .on)
        }
        self.init(symbol: row.isBuiltIn ? "laptopcomputer" : "display", name: row.name, nameColor: .labelColor,
                  detail: detail, toggle: toggle)
    }

    /// A row that stands for something missing ("No monitor connected"): grey, no switch.
    convenience init(placeholder name: String, symbol: String, detail: String) {
        self.init(symbol: symbol, name: name, nameColor: .secondaryLabelColor, detail: detail, toggle: nil)
    }

    private init(symbol: String, name text: String, nameColor: NSColor, detail: String, toggle: NSSwitch?) {
        self.toggle = toggle
        super.init(frame: .zero)
        let icon = UI.rowSymbol(symbol)
        let name = NSTextField(labelWithString: text)
        name.font = UI.font(.body, weight: .semibold)
        name.textColor = nameColor
        name.lineBreakMode = .byTruncatingTail
        name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let second = UI.label(detail, font: UI.font(.subheadline), color: .secondaryLabelColor)
        let text = UI.column([name, second], spacing: 2)
        let views: [NSView] = [icon, text] + (toggle.map { [$0] } ?? [])
        for view in views {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        // Centred in a taller cell (the Settings list), as short as its text elsewhere.
        let middle = text.centerYAnchor.constraint(equalTo: centerYAnchor)
        middle.priority = .defaultHigh
        let hug = heightAnchor.constraint(equalToConstant: 0)
        hug.priority = .defaultLow
        var constraints = [
            icon.centerXAnchor.constraint(equalTo: leadingAnchor, constant: InfoRow.leadWidth / 2),
            icon.centerYAnchor.constraint(equalTo: name.bottomAnchor, constant: 1),
            text.leadingAnchor.constraint(equalTo: leadingAnchor, constant: InfoRow.leadWidth + InfoRow.leadGap),
            text.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: 2),
            text.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -2),
            middle, hug,
        ]
        if let toggle {
            constraints += [
                text.trailingAnchor.constraint(equalTo: toggle.leadingAnchor, constant: -12),
                toggle.trailingAnchor.constraint(equalTo: trailingAnchor),
                toggle.centerYAnchor.constraint(equalTo: icon.centerYAnchor),
            ]
        } else {
            constraints.append(text.trailingAnchor.constraint(equalTo: trailingAnchor))
        }
        NSLayoutConstraint.activate(constraints)
    }

    required init?(coder: NSCoder) { fatalError("not used") }
}
