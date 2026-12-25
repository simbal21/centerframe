import AppKit
import CenterFrameCore

/// The setup assistant's window (SPEC §2): one page at a time (`SetupSteps`), page dots and
/// Back / Continue below. The window takes each page's height, its top edge staying put, with a
/// short resize animation, so a short page has no empty band under it. Everything it shows comes
/// from `SetupController`, the logic (steps, the live Accessibility check, pausing CenterFrame);
/// it redraws on the controller's `onChange`.
@MainActor
final class SetupWindow: AppWindow {
    private let controller: SetupController
    private let content = SetupContent()
    private var shown: SetupPage?

    init(controller: SetupController) {
        self.controller = controller
        super.init(title: "CenterFrame Setup", size: NSSize(width: SetupContent.width, height: 400), resizable: false)
        content.backButton.onAction { [weak self] in self?.controller.back() }
        content.continueButton.onAction { [weak self] in
            guard let self else { return }
            if self.controller.flow.isLast { self.controller.finish() } else { self.controller.next() }
        }
        contentView = content
        controller.onChange = { [weak self] in self?.render() }
        render()
        center()
    }

    private var page: SetupPage {
        SetupPage(step: controller.flow.step, access: controller.access, screenCaptureAllowed: controller.screenCaptureAllowed,
                  displays: controller.flow.step == .displays ? controller.displayRows : [],
                  canSwitchDisplays: controller.canSwitchDisplays, allowTitle: ScreenRecording.allowTitle)
    }

    private func render() {
        let flow = controller.flow
        let now = page
        if now.looksDifferent(from: shown) {
            shown = now
            content.show(SetupSteps.view(for: now, actions: controller), centred: SetupSteps.isCentred(now.step),
                         animated: isVisible && !Motion.reduceMotion)
        }
        content.setFooter(step: flow.step.rawValue, isFirst: flow.isFirst, isLast: flow.isLast,
                          canContinue: flow.isLast || controller.canContinue,
                          // While access is missing, Return opens System Settings (that button is the default then).
                          returnContinues: !(flow.step == .access && !controller.access.isUsable))
    }
}

/// The window's content: the page on top, a separator, and the footer (Back, page dots,
/// Continue). It sizes its window to the page shown.
@MainActor
final class SetupContent: NSView {
    static let width: CGFloat = 480
    static let margin: CGFloat = 28
    static var textWidth: CGFloat { width - 2 * margin }
    /// Space above and below a page.
    static let top: CGFloat = 24, bottom: CGFloat = 24
    /// The welcome and the last page stand in the middle of at least this much height.
    static let centredHeight: CGFloat = 330

    let backButton = NSButton(title: "Back", target: nil, action: nil)
    let continueButton = NSButton(title: "Continue", target: nil, action: nil)
    private let dots = PageDots(count: SetupStep.allCases.count)
    private let pageHolder = NSView()
    private var page: NSView?
    private var centred = false

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: Self.width, height: 400))
        let footer = NSView()
        for view in [backButton, dots, continueButton] {
            view.translatesAutoresizingMaskIntoConstraints = false
            footer.addSubview(view)
        }
        continueButton.keyEquivalent = "\r"
        NSLayoutConstraint.activate([
            backButton.leadingAnchor.constraint(equalTo: footer.leadingAnchor, constant: 20),
            backButton.centerYAnchor.constraint(equalTo: continueButton.centerYAnchor),
            backButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 90),
            continueButton.trailingAnchor.constraint(equalTo: footer.trailingAnchor, constant: -20),
            continueButton.topAnchor.constraint(equalTo: footer.topAnchor, constant: 14),
            continueButton.bottomAnchor.constraint(equalTo: footer.bottomAnchor, constant: -14),
            continueButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 90),
            dots.centerXAnchor.constraint(equalTo: footer.centerXAnchor),
            dots.centerYAnchor.constraint(equalTo: continueButton.centerYAnchor),
        ])

        let separator = UI.separator()
        for view in [pageHolder, separator, footer] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
            NSLayoutConstraint.activate([
                view.leadingAnchor.constraint(equalTo: leadingAnchor),
                view.trailingAnchor.constraint(equalTo: trailingAnchor),
            ])
        }
        // The window's height wins while it animates to a new page (the page is faded out then).
        let fill = pageHolder.bottomAnchor.constraint(equalTo: separator.topAnchor)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: Self.width),
            pageHolder.topAnchor.constraint(equalTo: topAnchor),
            fill,
            footer.topAnchor.constraint(equalTo: separator.bottomAnchor),
            footer.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func setFooter(step: Int, isFirst: Bool, isLast: Bool, canContinue: Bool, returnContinues: Bool) {
        backButton.isHidden = isFirst || isLast
        continueButton.title = isLast ? "Done" : "Continue"
        continueButton.isEnabled = canContinue
        continueButton.keyEquivalent = returnContinues ? "\r" : ""
        dots.current = step
    }

    /// Swaps the page and fits the window's height to it, the top edge staying where it is.
    /// `centred`: the page stands in the middle of `centredHeight`; else at the top.
    /// `animated`: the window glides to its new height and the page fades in after it.
    func show(_ view: NSView, centred: Bool, animated: Bool) {
        page?.removeFromSuperview()
        page = view
        self.centred = centred
        view.translatesAutoresizingMaskIntoConstraints = false
        pageHolder.addSubview(view)
        let height = pageHolder.heightAnchor.constraint(greaterThanOrEqualTo: view.heightAnchor, constant: Self.top + Self.bottom)
        height.priority = NSLayoutConstraint.Priority(490)   // below windowSizeStayPut
        var constraints = [
            view.leadingAnchor.constraint(equalTo: pageHolder.leadingAnchor, constant: Self.margin),
            view.widthAnchor.constraint(equalToConstant: Self.textWidth),
            height,
        ]
        if centred {
            let minimum = pageHolder.heightAnchor.constraint(greaterThanOrEqualToConstant: Self.centredHeight)
            minimum.priority = NSLayoutConstraint.Priority(490)
            constraints += [view.centerYAnchor.constraint(equalTo: pageHolder.centerYAnchor, constant: -4), minimum]
        } else {
            constraints.append(view.topAnchor.constraint(equalTo: pageHolder.topAnchor, constant: Self.top))
        }
        NSLayoutConstraint.activate(constraints)
        fitWindow(animated: animated)
    }

    /// The content's height for the page now shown (laid out twice: wrapping labels learn their
    /// width, then their height, MACOS.md fact 129).
    var neededSize: NSSize {
        guard let page else { return NSSize(width: Self.width, height: 400) }
        layoutSubtreeIfNeeded()
        layoutSubtreeIfNeeded()
        let footer = frame.height - pageHolder.frame.height
        var pageHeight = ceil(page.fittingSize.height) + Self.top + Self.bottom
        if centred { pageHeight = max(pageHeight, Self.centredHeight) }
        return NSSize(width: Self.width, height: pageHeight + footer)
    }

    func fitWindow(animated: Bool) {
        guard let window, let page else { return }
        let size = neededSize
        var frame = window.frameRect(forContentRect: NSRect(origin: .zero, size: size))
        frame.origin = NSPoint(x: window.frame.minX, y: window.frame.maxY - frame.height)
        guard animated, abs(frame.height - window.frame.height) > 0.5 else {
            window.setFrame(frame, display: true)
            return
        }
        page.alphaValue = 0
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.2
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            window.animator().setFrame(frame, display: true)
        }, completionHandler: { [weak page] in
            MainActor.assumeIsolated {
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.12
                    page?.animator().alphaValue = 1
                }
            }
        })
    }
}

extension SetupWindow {
    /// The app's icon (the bundle's; a generic one when running unbundled).
    static func appIcon(size: CGFloat) -> NSImageView {
        let view = NSImageView()
        view.image = NSApp.applicationIconImage
        view.imageScaling = .scaleProportionallyUpOrDown
        view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([view.widthAnchor.constraint(equalToConstant: size), view.heightAnchor.constraint(equalToConstant: size)])
        view.setAccessibilityElement(false)
        return view
    }
}

/// Page dots under a step, like Apple's assistants: one per step, the current one filled.
private final class PageDots: NSView {
    private let count: Int
    var current = 0 {
        didSet {
            needsDisplay = true
            setAccessibilityValue("Step \(current + 1) of \(count)")
        }
    }

    private static let size: CGFloat = 7, gap: CGFloat = 8

    init(count: Int) {
        self.count = count
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.progressIndicator)
        setAccessibilityLabel("Setup progress")
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var intrinsicContentSize: NSSize {
        NSSize(width: CGFloat(count) * Self.size + CGFloat(count - 1) * Self.gap, height: Self.size)
    }

    override func draw(_ dirtyRect: NSRect) {
        for index in 0..<count {
            let dot = NSRect(x: CGFloat(index) * (Self.size + Self.gap), y: 0, width: Self.size, height: Self.size)
            (index == current ? NSColor.controlAccentColor : NSColor.tertiaryLabelColor).setFill()
            NSBezierPath(ovalIn: dot).fill()
        }
    }
}
