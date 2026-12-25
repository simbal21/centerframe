import AppKit

/// The warning at the top of each Settings pane while the settings file can't be read (SPEC §1):
/// a plain sentence, where the file is, the parser's line if it gave one, **Show in Finder** and
/// **Reset Settings File…**; the decoder's full words stay folded away under "Details".
@MainActor
final class ConfigBanner: NSView, FillsWidth {
    private let settings: SettingsController
    private var heading: InfoRow!
    private let location = UI.label("", font: UI.font(.callout), color: .secondaryLabelColor)
    private let plain = UI.label("", font: UI.font(.callout))
    private let raw = UI.label("", font: .monospacedSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular),
                               color: .secondaryLabelColor)
    private let disclosure = NSButton(title: "", target: nil, action: nil)
    private var showInFinder: NSButton!

    init(settings: SettingsController) {
        self.settings = settings
        super.init(frame: .zero)
        raw.isSelectable = true
        raw.isHidden = true
        location.isSelectable = true
        disclosure.bezelStyle = .disclosure
        disclosure.setButtonType(.pushOnPushOff)
        disclosure.setAccessibilityLabel("Details")
        disclosure.onAction { [weak self] in
            guard let self else { return }
            self.raw.isHidden = self.disclosure.state == .off
            self.settings.onChange?()
        }
        let details = UI.row([disclosure, NSTextField(labelWithString: "Details")], spacing: 4)
        showInFinder = UI.button("Show in Finder") { [weak self] in self?.settings.showConfigFileInFinder() }
        // The sentence and everything under it in the text column beside the warning symbol.
        heading = InfoRow(symbol: "exclamationmark.triangle.fill", tint: .systemOrange, text: "", font: UI.font(.headline), below: [
            location, plain,
            UI.row([showInFinder, UI.button("Reset Settings File…") { [weak self] in self?.settings.confirmResetBrokenConfig() }]),
            details, raw,
        ])
        let column = UI.column([heading], spacing: 8)
        UI.pin(Panel(column, inset: UI.insets(12), radius: 10, fill: NSColor.systemOrange.withAlphaComponent(0.12)),
               in: self, insets: NSEdgeInsets())
        refresh()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func refresh() {
        guard let problem = settings.configProblem else {
            isHidden = true
            return
        }
        isHidden = false
        heading.set(problem.message, symbol: "exclamationmark.triangle.fill", tint: .systemOrange)
        location.stringValue = settings.configFilePath.map { "File: \($0)" } ?? ""
        location.isHidden = settings.configFilePath == nil
        showInFinder.isHidden = settings.configFilePath == nil
        plain.stringValue = problem.plainDetail ?? ""
        plain.isHidden = problem.plainDetail == nil
        raw.stringValue = problem.detail
    }
}
