import AppKit
import CenterFrameCore

/// Settings › Displays: every connected display left to right, each with its on switch; below
/// the list, what can be set for the selected one. The selected monitor shows its frame and
/// shelves on itself while the window is open (the drag hairlines).
@MainActor
final class DisplaysPane: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    private(set) var view: Column!
    private let settings: SettingsController
    private let table = NSTableView()
    private var tableHeight: NSLayoutConstraint!
    private let detailHolder = NSView()
    private var rows: [SettingsController.DisplayRow] = []
    private var selectedKey: String?
    /// What the detail area shows; rebuilt only when this changes, updated in place otherwise,
    /// so a slider that is being dragged is never replaced.
    private var shownDetail: DetailKind?
    private var detail: DisplayDetail?
    /// Set while the list reloads: the table selects a row by itself then, which is not a choice.
    private var reloading = false

    private static let rowHeight: CGFloat = 44

    var firstResponder: NSView { table }

    init(settings: SettingsController) {
        self.settings = settings
        super.init()
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("display"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.headerView = nil
        table.style = .fullWidth
        table.rowHeight = Self.rowHeight
        table.allowsEmptySelection = false
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.dataSource = self
        table.delegate = self
        table.setAccessibilityLabel("Displays")

        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .bezelBorder
        tableHeight = scroll.heightAnchor.constraint(equalToConstant: Self.rowHeight + 4)

        let list = UI.column([
            UI.note("Every connected display, left to right. Switch CenterFrame on for a monitor to get a frame in its middle and shelves beside it."),
            scroll,
            UI.separator(),
            detailHolder,
        ], spacing: 12)
        NSLayoutConstraint.activate([
            tableHeight,
            scroll.widthAnchor.constraint(equalTo: list.widthAnchor),
            detailHolder.widthAnchor.constraint(equalTo: list.widthAnchor),
        ])
        view = list
    }

    private var selected: SettingsController.DisplayRow? {
        rows.first { $0.display.identity.key == selectedKey }
    }

    /// Reads everything again; keeps the selection (else: the first monitor that is on, else the
    /// first monitor, else the MacBook) and shows its lines.
    func refresh() {
        let now = settings.displays
        if now != rows {
            rows = now
            reloading = true
            table.reloadData()
            reloading = false
            tableHeight.constant = CGFloat(min(max(rows.count, 1), 4)) * (Self.rowHeight + table.intercellSpacing.height) + 4
        }
        let index = rows.firstIndex { $0.display.identity.key == selectedKey }
            ?? rows.firstIndex { !$0.isBuiltIn && $0.isOn }
            ?? rows.firstIndex { !$0.isBuiltIn }
            ?? (rows.isEmpty ? nil : 0)
        selectedKey = index.map { rows[$0].display.identity.key }
        if let index, table.selectedRow != index {
            table.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
        }
        for row in rows.indices {
            (table.view(atColumn: 0, row: row, makeIfNecessary: false) as? DisplayCell)?.isEditable = settings.configProblem == nil
        }
        showDetail()
        settings.showPreview(for: selected?.display)
    }

    private func showDetail() {
        let kind = DetailKind(selected)
        if kind != shownDetail {
            shownDetail = kind
            let made = makeDetail(kind)
            detailHolder.subviews.forEach { $0.removeFromSuperview() }
            UI.pin(made, in: detailHolder, insets: NSEdgeInsets())
            detail = made
        }
        detail?.update(editable: settings.configProblem == nil)
    }

    private func makeDetail(_ kind: DetailKind) -> DisplayDetail {
        guard let row = selected else { return TextDetail(heading: nil, text: "No display found.") }
        switch kind {
        case .none:
            return TextDetail(heading: nil, text: "No display found.")
        case .monitorOff:
            return TextDetail(heading: Self.heading(row),
                              text: "CenterFrame leaves this monitor alone. Switch it on in the list to put a frame in its middle and shelves beside it.")
        case .monitorOn:
            return MonitorDetail(settings: settings, row: row)
        case .macBook:
            return MacBookDetail(settings: settings, row: row)
        }
    }

    static func heading(_ row: SettingsController.DisplayRow) -> String {
        "\(row.name) — \(SharedUI.size(row.size))"
    }

    // MARK: Table

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let item = rows[row]
        let cell = DisplayCell(row: item) { [weak self] on in self?.settings.setOn(on, for: item.display) }
        cell.isEditable = settings.configProblem == nil
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !reloading, rows.indices.contains(table.selectedRow) else { return }
        let key = rows[table.selectedRow].display.identity.key
        guard key != selectedKey else { return }
        selectedKey = key
        showDetail()
        settings.showPreview(for: selected?.display)
    }
}

/// One display in the list: the shared `DisplayRowView`.
@MainActor
private final class DisplayCell: NSTableCellView {
    private let row: DisplayRowView

    var isEditable: Bool {
        get { row.isEditable }
        set { row.isEditable = newValue }
    }

    init(row item: SettingsController.DisplayRow, onToggle: @escaping @MainActor (Bool) -> Void) {
        row = DisplayRowView(item, detail: SharedUI.size(item.size) + (item.isBuiltIn ? " · tabs on the left" : ""), onToggle: onToggle)
        super.init(frame: .zero)
        UI.pin(row, in: self, insets: NSEdgeInsets(top: 0, left: 8, bottom: 0, right: 10))
    }

    required init?(coder: NSCoder) { fatalError("not used") }
}

// MARK: Detail

/// Which detail view the selection needs.
private enum DetailKind: Equatable {
    case none
    case monitorOff(String)
    case monitorOn(String)
    case macBook(String, isOn: Bool)

    init(_ row: SettingsController.DisplayRow?) {
        guard let row else {
            self = .none
            return
        }
        let key = row.display.identity.key
        if row.isBuiltIn { self = .macBook(key, isOn: row.isOn) } else { self = row.isOn ? .monitorOn(key) : .monitorOff(key) }
    }
}

@MainActor
private class DisplayDetail: NSView {
    /// Reads the current values into the controls (never rebuilds them).
    func update(editable: Bool) {}
}

private final class TextDetail: DisplayDetail {
    init(heading: String?, text: String) {
        super.init(frame: .zero)
        let views: [NSView] = (heading.map { [UI.heading($0)] } ?? []) + [UI.note(text)]
        UI.pin(UI.column(views, spacing: 8), in: self, insets: NSEdgeInsets())
    }

    required init?(coder: NSCoder) { fatalError("not used") }
}

/// A monitor that is on: where the frame sits and how tall it is, shown live on the monitor.
private final class MonitorDetail: DisplayDetail {
    private let settings: SettingsController
    private let display: DisplayInfo
    private let position = NSSlider(value: 0.5, minValue: 0, maxValue: 1, target: nil, action: nil)
    private let positionValue = NSTextField(labelWithString: "")
    private let height = NSSlider(value: 900, minValue: 300, maxValue: 1000, target: nil, action: nil)
    private let heightValue = NSTextField(labelWithString: "")
    private let useMacBookHeight = NSButton(checkboxWithTitle: "Use MacBook height", target: nil, action: nil)
    private let problem = InfoRow(symbol: "exclamationmark.triangle.fill", tint: .systemOrange, text: "", font: UI.font(.callout))
    private var modelPicker: NSView!
    private var modelButtons: [NSButton] = []

    init(settings: SettingsController, row: SettingsController.DisplayRow) {
        self.settings = settings
        self.display = row.display
        super.init(frame: .zero)
        position.numberOfTickMarks = 3
        position.setAccessibilityLabel("Vertical position")
        height.setAccessibilityLabel("Height")
        for slider in [position, height] {
            slider.isContinuous = true
            // Mouse-up must send the action too: that is when the value is applied.
            slider.sendAction(on: [.leftMouseDown, .leftMouseDragged, .leftMouseUp])
        }
        for value in [positionValue, heightValue] {
            value.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
            value.textColor = .secondaryLabelColor
        }
        // While a slider is dragged only the lines on the monitor follow; the profile changes (and
        // the shelves are laid out again) once, on mouse-up.
        position.onAction { [weak self] in
            guard let self else { return }
            let value = self.position.doubleValue
            self.positionValue.stringValue = Self.describe(position: value)
            if Self.isDraggingSlider {
                self.settings.previewVerticalPosition(value, for: self.display)
            } else {
                self.settings.setVerticalPosition(value, for: self.display)
            }
        }
        height.onAction { [weak self] in
            guard let self else { return }
            let value = self.height.doubleValue.rounded()
            self.heightValue.stringValue = "\(Int(value))"
            // Moving the slider is choosing a height of one's own: "Use MacBook height" goes off.
            self.useMacBookHeight.state = .off
            if Self.isDraggingSlider {
                self.settings.previewHeightOverride(value, for: self.display)
            } else {
                self.settings.setHeightOverride(value, for: self.display)
            }
        }
        useMacBookHeight.onAction { [weak self] in
            guard let self else { return }
            let override = self.useMacBookHeight.state == .on ? nil : self.shownHeight.rounded()
            self.settings.setHeightOverride(override, for: self.display)
        }
        modelButtons = [("14-inch MacBook Pro", BuiltInPreset.macBookPro14), ("16-inch MacBook Pro", .macBookPro16)].map { title, preset in
            UI.button(title) { settings.useMacBookModel(preset) }
        }
        modelPicker = UI.column([
            UI.note("The MacBook's screen was never measured, so the frame size is unknown. Open the lid once, or pick your MacBook:"),
            UI.row(modelButtons),
        ], spacing: 6)

        let column = UI.column([
            UI.heading(DisplaysPane.heading(row)),
            FormRow("Vertical position", control: Self.withEnds(position, "Top", "Bottom"), value: positionValue, stretch: true),
            FormRow("Height", control: height, value: heightValue, stretch: true),
            FormRow("", control: useMacBookHeight),
            problem,
            modelPicker,
            UI.note("While this window is open, lines on the monitor show the frame and the shelves."),
        ], spacing: 10)
        UI.pin(column, in: self, insets: NSEdgeInsets())
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// Whether the slider action comes from a mouse drag still in progress (mouse-up, a click and
    /// the arrow keys apply at once).
    private static var isDraggingSlider: Bool {
        guard let type = NSApp.currentEvent?.type else { return false }
        return type == .leftMouseDown || type == .leftMouseDragged
    }

    /// The frame height shown now: the override, else the frame's real height, else the MacBook's.
    private var shownHeight: Double {
        let range = settings.heightRange(of: display)
        let value = settings.heightOverride(of: display) ?? settings.frameHeight(of: display) ?? settings.macBookFrameHeight(on: display) ?? range.lowerBound
        return min(max(value, range.lowerBound), range.upperBound)
    }

    override func update(editable: Bool) {
        // A slider being dragged keeps the value under the mouse until it is let go.
        let dragging = Self.isDraggingSlider
        let vertical = settings.verticalPosition(of: display)
        if !dragging, abs(position.doubleValue - vertical) > 0.001 { position.doubleValue = vertical }
        positionValue.stringValue = Self.describe(position: vertical)

        let range = settings.heightRange(of: display)
        height.minValue = range.lowerBound
        height.maxValue = range.upperBound
        let override = settings.heightOverride(of: display)
        let shown = shownHeight
        if !dragging, abs(height.doubleValue - shown) > 0.5 { height.doubleValue = shown }
        if !dragging {
            heightValue.stringValue = "\(Int(shown.rounded()))"
            useMacBookHeight.state = override == nil ? .on : .off
        }
        useMacBookHeight.title = settings.macBookFrameHeight(on: display).map { "Use MacBook height (\(Int($0.rounded())))" } ?? "Use MacBook height"

        if let text = settings.problem(of: display) {
            problem.set(text, symbol: "exclamationmark.triangle.fill", tint: .systemOrange)
            problem.isHidden = false
        } else {
            problem.isHidden = true
        }
        modelPicker.isHidden = !settings.needsMacBookModel

        position.isEnabled = editable
        height.isEnabled = editable
        useMacBookHeight.isEnabled = editable
        modelButtons.forEach { $0.isEnabled = editable }
    }

    /// A slider with small labels under its two ends.
    private static func withEnds(_ slider: NSSlider, _ start: String, _ end: String) -> NSView {
        let labels = [start, end].map { text -> NSTextField in
            let label = NSTextField(labelWithString: text)
            label.font = UI.font(.caption1)
            label.textColor = .secondaryLabelColor
            return label
        }
        let ends = NSStackView(views: labels)
        ends.distribution = .equalSpacing
        let stack = NSStackView(views: [slider, ends])
        stack.orientation = .vertical
        stack.spacing = 0
        for view in [slider, ends] { view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
        return stack
    }

    static func describe(position: Double) -> String {
        if position < 0.01 { return "Top" }
        if position > 0.99 { return "Bottom" }
        if abs(position - 0.5) < 0.01 { return "Middle" }
        return "\(Int((position * 100).rounded())) %"
    }
}

/// The MacBook: tabs on the left, or its own frame.
private final class MacBookDetail: DisplayDetail {
    private let settings: SettingsController
    private let isOn: Bool
    private let frameSwitch = NSSwitch()
    private let offNote = UI.note("CenterFrame is off for the MacBook. Switch it on in the list first.")

    init(settings: SettingsController, row: SettingsController.DisplayRow) {
        self.settings = settings
        self.isOn = row.isOn
        super.init(frame: .zero)
        frameSwitch.setAccessibilityLabel("Frame on the MacBook")
        frameSwitch.onAction { [weak self] in
            guard let self else { return }
            self.settings.setFrameOnMacBook(self.frameSwitch.state == .on)
        }
        let column = UI.column([
            UI.heading(DisplaysPane.heading(row)),
            UI.row([frameSwitch, NSTextField(labelWithString: "Frame on the MacBook")]),
            UI.note("Off: the MacBook keeps tabs on the left. Whenever you move a window, a box appears at the left edge: drop the window on it to put it behind a tab. On: the MacBook gets a frame and shelves, like a monitor."),
            offNote,
        ], spacing: 10)
        UI.pin(column, in: self, insets: NSEdgeInsets())
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func update(editable: Bool) {
        frameSwitch.state = settings.frameOnMacBook ? .on : .off
        frameSwitch.isEnabled = editable && isOn
        offNote.isHidden = isOn
    }
}
