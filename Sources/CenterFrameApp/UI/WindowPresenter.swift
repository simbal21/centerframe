import AppKit
import CenterFrameCore

/// Opens CenterFrame's own windows: Settings (`SettingsWindow`) and the setup assistant
/// (`SetupWindow`). It starts and ends the assistant's session (CenterFrame is paused while it is
/// open) and hides the Settings preview lines when Settings closes.
@MainActor
final class WindowPresenter: NSObject, NSWindowDelegate {
    private let model: AppModel
    let settings: SettingsController
    private var settingsWindow: SettingsWindow?
    private var setupWindow: SetupWindow?
    private(set) var setup: SetupController?

    /// The setup assistant is over (closed, finished or not): CenterFrame may move windows again.
    var onSetupEnded: (() -> Void)?

    init(model: AppModel, overlay: OverlayController) {
        self.model = model
        self.settings = SettingsController(model: model, overlay: overlay)
        super.init()
    }

    func showSettings() {
        let window = settingsWindow ?? SettingsWindow(settings: settings)
        window.delegate = self
        settingsWindow = window
        window.present()
        window.refresh()
    }

    /// The setup assistant (SPEC §2). `startAt` nil: where `SetupFlow.firstStep` says.
    func showSetup(startAt: SetupStep? = nil) {
        if setup == nil {
            let access = SetupController.currentAccess(model: model)
            let step = startAt ?? SetupFlow.firstStep(completed: model.config.setupCompleted, access: access)
            let controller = SetupController(model: model, settings: settings, startAt: step)
            controller.onFinish = { [weak self] in self?.setupWindow?.close() }
            controller.onEnded = { [weak self] in self?.onSetupEnded?() }
            setup = controller
            let window = SetupWindow(controller: controller)
            window.delegate = self
            setupWindow = window
        }
        setup?.begin()
        setupWindow?.present()
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        if window === settingsWindow {
            settings.hidePreview()
        } else if window === setupWindow {
            // Closed with Done, the close button, Esc or ⌘W: `end()` decides whether that
            // counts as done (SPEC §2) and lets CenterFrame move windows again.
            setup?.end()
            setup = nil
            setupWindow = nil
        }
    }
}
