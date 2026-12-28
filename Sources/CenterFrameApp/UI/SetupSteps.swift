import AppKit
import CenterFrameCore

/// What one page of the setup assistant shows, as plain values, so a page can be built (and
/// drawn for a check) from them alone. `SetupController` fills it in.
struct SetupPage {
    var step: SetupStep
    var access: AccessState
    var screenCaptureAllowed: Bool
    /// The Displays step lists the connected displays.
    var displays: [SettingsController.DisplayRow]
    var canSwitchDisplays: Bool
    /// "Allow…" turns into "Open System Settings…" once macOS has asked.
    var allowTitle: String

    /// Whether the page needs building again. A switch flipped on the Displays step changes
    /// nothing here (the switch shows it), so the page is not rebuilt under the mouse.
    func looksDifferent(from other: SetupPage?) -> Bool {
        guard let other else { return true }
        let keys = { (page: SetupPage) in page.displays.map { [$0.display.identity.key, $0.name] } }
        return step != other.step || access != other.access || screenCaptureAllowed != other.screenCaptureAllowed
            || keys(self) != keys(other) || canSwitchDisplays != other.canSwitchDisplays || allowTitle != other.allowTitle
    }
}

/// What the buttons and switches on a page do.
@MainActor
protocol SetupActions: AnyObject {
    func openAccessibilitySettings()
    func showAppInFinder()
    func quit()
    func requestScreenCapture()
    func setOn(_ on: Bool, for display: DisplayInfo)
}

extension SetupController: SetupActions {}

/// The pages of the setup assistant (SPEC §2). One grid on every page: the step's symbol and
/// every row symbol stand in the same 28 pt column, the text of the title and of every row starts
/// 36 pt in (paragraphs span the full width), every sentence wraps. Spacing: 20 pt under the title and before a footnote, 12 pt between paragraphs and rows,
/// 4–10 pt inside a row.
@MainActor
enum SetupSteps {
    static let afterTitle: CGFloat = 20
    static let between: CGFloat = 12
    static let beforeNote: CGFloat = 20

    /// Welcome and Done stand in the middle; the steps at the top.
    static func isCentred(_ step: SetupStep) -> Bool { step == .welcome || step == .done }

    static func view(for page: SetupPage, actions: SetupActions) -> NSView {
        switch page.step {
        case .welcome: return welcome()
        case .access: return access(page.access, actions: actions)
        case .displays: return displays(page, actions: actions)
        case .basics: return basics()
        case .tabs: return tabs()
        case .animations: return animations(page, actions: actions)
        case .done: return done()
        }
    }

    /// A step: its title, then the views with the step rhythm (`notes` get the larger gap).
    private static func step(_ title: String, symbol: String, _ views: [NSView], spacingAfter: [NSView: CGFloat] = [:]) -> Column {
        let header = UI.stepTitle(title, symbol: symbol)
        let column = UI.column([header] + views, spacing: between)
        header.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        column.setCustomSpacing(afterTitle, after: header)
        for (view, gap) in spacingAfter { column.setCustomSpacing(gap, after: view) }
        return column
    }

    /// A step's paragraph spans the full width; rows indent their text to the symbol column's edge.
    private static func paragraph(_ text: String) -> WrappingLabel { UI.label(text) }

    private static func footnote(_ text: String) -> WrappingLabel { UI.note(text) }

    // MARK: Welcome and Done

    private static func welcome() -> NSView {
        let column = UI.column([
            SetupWindow.appIcon(size: 72),
            UI.label("Welcome to CenterFrame", font: UI.font(.title1, weight: .semibold), alignment: .center),
            UI.note("Every window in reach: a frame, shelves and tabs.", alignment: .center),
            UI.label("This assistant sets up the one permission CenterFrame needs, picks the displays it works on and shows the basics. It takes about a minute.",
                     alignment: .center),
            centredLine("Stays on this Mac: no network code, no analytics.", symbol: "lock.shield"),
        ], spacing: between, alignment: .centerX)
        if let icon = column.arrangedSubviews.first { column.setCustomSpacing(16, after: icon) }
        if let note = column.arrangedSubviews.dropFirst(2).first { column.setCustomSpacing(16, after: note) }
        if let text = column.arrangedSubviews.dropFirst(3).first { column.setCustomSpacing(beforeNote, after: text) }
        return column
    }

    /// A centred grey line with its symbol in front, inside the text so it wraps with it.
    private static func centredLine(_ text: String, symbol: String) -> WrappingLabel {
        let font = UI.font(.callout)
        let line = NSMutableAttributedString()
        if let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: font.pointSize, weight: .regular)) {
            let attachment = NSTextAttachment()
            attachment.image = image
            line.append(NSAttributedString(attachment: attachment))
            line.append(NSAttributedString(string: " "))
        }
        line.append(NSAttributedString(string: text))
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.hyphenationFactor = 0
        paragraph.usesDefaultHyphenation = false
        line.addAttributes([.font: font, .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: paragraph],
                           range: NSRange(location: 0, length: line.length))
        let label = UI.note("", alignment: .center)
        label.attributedStringValue = line
        return label
    }

    private static func done() -> NSView {
        let column = UI.column([
            UI.image("checkmark.circle.fill", size: 44, color: .systemGreen),
            UI.label("All set", font: UI.font(.title2, weight: .semibold), alignment: .center),
            UI.label("CenterFrame lives in the menu bar. You can open this assistant again from there: Setup Assistant…", alignment: .center),
        ], spacing: between, alignment: .centerX)
        if let icon = column.arrangedSubviews.first { column.setCustomSpacing(16, after: icon) }
        return column
    }

    // MARK: Accessibility

    private static func access(_ state: AccessState, actions: SetupActions) -> NSView {
        let settingsButton = { [weak actions] (isDefault: Bool) -> NSButton in
            let button = UI.button("Open System Settings", symbol: "gearshape") { actions?.openAccessibilitySettings() }
            if isDefault {
                // While access is missing, Return opens System Settings.
                button.keyEquivalent = "\r"
                button.controlSize = .large
            }
            return button
        }
        let headline = UI.font(.headline)
        var views: [NSView] = [
            paragraph("CenterFrame moves windows through Accessibility. It's the only permission CenterFrame needs; one more, later on, is optional."),
        ]
        switch state {
        case .working:
            views.append(InfoRow(symbol: "checkmark.circle.fill", tint: .systemGreen, text: "Access works.", font: headline,
                                 detail: "Windows still don't move? Switch CenterFrame off and on again in the list.",
                                 below: [settingsButton(false)]))
        case .trustedUntested:
            views.append(InfoRow(symbol: "checkmark.circle.fill", tint: .systemGreen, text: "Access granted.", font: headline,
                                 detail: "Open any window so CenterFrame can test it, or simply continue. Windows still don't move? Switch CenterFrame off and on again in the list.",
                                 below: [settingsButton(false)]))
        case .notTrusted:
            views.append(InfoRow(symbol: "exclamationmark.circle.fill", tint: .systemOrange, text: "Access is missing.", font: headline,
                                 detail: "Turn on CenterFrame in the list. If it is already on, switch it off and on again.",
                                 below: [settingsButton(true)]))
        case .trustedButBroken:
            views.append(InfoRow(symbol: "exclamationmark.triangle.fill", tint: .systemOrange, text: "Access is stuck.", font: headline,
                                 detail: "macOS lists CenterFrame as allowed, but gives it no windows. Switch CenterFrame off and on again in the list.",
                                 below: [settingsButton(true)]))
            views.append(brokenHelp(actions))
        }
        if !state.isUsable {
            let spinner = NSProgressIndicator()
            spinner.style = .spinning
            spinner.controlSize = .small
            spinner.startAnimation(nil)
            views.append(InfoRow(lead: spinner, text: "Checking every second. This step continues by itself.",
                                 font: UI.font(.callout), color: .secondaryLabelColor))
        }
        let column = step("Accessibility", symbol: "hand.raised", views)
        if views.count > 2 { column.setCustomSpacing(beforeNote, after: views[views.count - 2]) }
        return column
    }

    /// Granted but broken: remove and add again, else quit and reopen (CenterFrame never
    /// relaunches itself, MACOS.md fact 101).
    private static func brokenHelp(_ actions: SetupActions) -> NSView {
        let path = UI.label(Bundle.main.bundlePath, font: .monospacedSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular),
                            color: .secondaryLabelColor)
        path.isSelectable = true
        let help = UI.column([
            InfoRow(symbol: "minus.circle", text: "Still nothing? Select CenterFrame in the list and remove it with −. Then drag CenterFrame from the Finder window into the list, or add it with +.",
                    font: UI.font(.callout),
                    below: [UI.button("Show CenterFrame in Finder", symbol: "folder") { [weak actions] in actions?.showAppInFinder() }, path]),
            InfoRow(symbol: "power", text: "If that doesn't help either, quit CenterFrame here and open it again.", font: UI.font(.callout),
                    below: [UI.button("Quit CenterFrame") { [weak actions] in actions?.quit() }]),
        ], spacing: between)
        return Panel(help, inset: NSEdgeInsets(top: 12, left: 10, bottom: 12, right: 12), radius: 10)
    }

    // MARK: Displays

    /// A switch per connected display (external monitors switched on by default), their lines
    /// shown on them while the step is open; the MacBook's row explains its drop box.
    private static func displays(_ page: SetupPage, actions: SetupActions) -> NSView {
        let monitors = page.displays.filter { !$0.isBuiltIn }
        var rows: [NSView] = page.displays.map { row in
            let detail = row.isBuiltIn
                ? "Tabs on the left. Whenever you move a window, a box appears at the left edge: drop the window on it to put it behind a tab."
                : SharedUI.size(row.size) + " · frame and shelves"
            let view = DisplayRowView(row, detail: detail) { [weak actions] on in actions?.setOn(on, for: row.display) }
            view.isEditable = page.canSwitchDisplays
            return view
        }
        if monitors.isEmpty {
            rows.append(DisplayRowView(placeholder: "No monitor connected", symbol: "display",
                                       detail: "Connect one any time and switch it on in Settings › Displays."))
        }
        let list = UI.column(Array(rows.flatMap { [$0, UI.separator()] }.dropLast()), spacing: 10)
        let intro = paragraph(monitors.isEmpty
            ? "CenterFrame puts a frame the size of your MacBook screen in the middle of a big monitor, with shelves beside it."
            : "Switch CenterFrame on for each monitor that should get a frame in its middle and shelves beside it. Lines on the monitor show where they go.")
        let panel = Panel(list, inset: NSEdgeInsets(top: 10, left: 10, bottom: 10, right: 12), radius: 10)
        return step("Displays", symbol: "display.2", [intro, panel, footnote("You can change this any time in Settings › Displays.")],
                    spacingAfter: [panel: beforeNote])
    }

    // MARK: Basics

    private static func key(_ action: HotKeyAction) -> String { action.shortcut.label }

    /// Frame and shelves: the drawing, then one row per thing to know. Key caps only for real keys.
    private static func basics() -> NSView {
        step("Frame and shelves", symbol: "rectangle.split.3x1", [
            SetupPicture(.frameAndShelves),
            InfoRow(symbol: "hand.draw", text: "Drag a window: lines show the frame and the shelves. Drop it beside the frame to put it on a shelf."),
            InfoRow(symbol: "rectangle.center.inset.filled", text: "Into the frame. Again: back to the MacBook.", keys: [key(.frameToggle)]),
            InfoRow(symbol: "sidebar.squares.right", text: "Onto a shelf.", keys: [key(.toShelf)]),
            InfoRow(symbol: "rectangle.split.2x1", text: "Left or right half of the frame.", keys: [key(.leftHalf), key(.rightHalf)]),
            InfoRow(symbol: "rectangle.split.1x2", text: "Upper or lower half, same width.", keys: [key(.topHalf), key(.bottomHalf)]),
            InfoRow(symbol: "macwindow", text: "Almost full size, on any display.", keys: [key(.almostMaximize)]),
            InfoRow(symbol: "arrow.up.and.down.and.arrow.left.and.right", text: "Hold while dragging to move a window freely.", keys: ["⌘"]),
            InfoRow(symbol: "xmark.circle", text: "While dragging: no snapping for this drag.", keys: ["Esc"]),
        ])
    }

    /// Tabs: the drawing, pointing and clicking, focus mode, the drop box, the menu bar.
    private static func tabs() -> NSView {
        let footer = footnote("F3 works whether the top row of keys is set to F-keys or to media keys.")
        let menuBar = InfoRow(image: StatusIcon.image(.normal),
                              text: "The CenterFrame icon in the menu bar: your displays, Settings and this assistant.")
        return step("Tabs", symbol: "sidebar.left", [
            SetupPicture(.tabs),
            paragraph("A window can wait behind a tab at the screen edge. Point at a tab to see its window; click it to work in it."),
            InfoRow(symbol: "eye.slash", text: "Focus mode: every shelf goes behind tabs, and back.", keys: [key(.focusMode)]),
            InfoRow(symbol: "sidebar.squares.left", text: "Move any window and drop it on the box that appears at the edge: left on the MacBook, both sides on a monitor."),
            menuBar,
            footer,
        ], spacingAfter: [menuBar: beforeNote])
    }

    // MARK: Smooth animations

    /// One button: macOS asks only once ever, after that the button opens its pane (its title says which).
    private static func animations(_ page: SetupPage, actions: SetupActions) -> NSView {
        let status: InfoRow
        if page.screenCaptureAllowed {
            status = InfoRow(symbol: "checkmark.circle.fill", tint: .systemGreen, text: "Allowed", font: UI.font(.headline))
        } else {
            status = InfoRow(symbol: "circle.dashed", text: "Not allowed", font: UI.font(.headline),
                             detail: "When you switch it on, macOS asks to quit and reopen CenterFrame; the animations start after that. This step is optional: you can continue without it.",
                             below: [UI.button(page.allowTitle) { [weak actions] in actions?.requestScreenCapture() }])
        }
        return step("Smooth animations", symbol: "sparkles", [paragraph(ScreenRecording.explanation), status])
    }
}
