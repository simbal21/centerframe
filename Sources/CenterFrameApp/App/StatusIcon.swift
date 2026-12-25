import AppKit
import CenterFrameCore

/// The menu bar icon (SPEC §1), drawn as a template image so it takes the menu bar's colour: a
/// monitor with the frame in its middle and a shelf on each side. In focus mode the shelves have
/// gone behind tabs: the monitor shows the frame alone. Without Accessibility: the system's
/// warning triangle.
@MainActor
enum StatusIcon {
    enum State: Equatable {
        case normal, focusMode, needsAccess
    }

    static func image(_ state: State) -> NSImage? {
        let image: NSImage?
        switch state {
        case .needsAccess:
            image = NSImage(systemSymbolName: "exclamationmark.triangle",
                            accessibilityDescription: "\(CenterFrameInfo.name): Accessibility is missing")
        case .normal, .focusMode:
            image = draw(focus: state == .focusMode)
        }
        image?.isTemplate = true
        return image
    }

    private static func draw(focus: Bool) -> NSImage {
        let image = NSImage(size: NSSize(width: 20, height: 16), flipped: false) { _ in
            NSColor.black.set()
            // The monitor.
            let screen = NSBezierPath(roundedRect: NSRect(x: 1.25, y: 2.25, width: 17.5, height: 11.5), xRadius: 2.2, yRadius: 2.2)
            screen.lineWidth = 1.3
            screen.stroke()
            // The frame in its middle.
            NSBezierPath(roundedRect: NSRect(x: 6.5, y: 4.5, width: 7, height: 7), xRadius: 1, yRadius: 1).fill()
            // A shelf window on each side; in focus mode they are behind tabs, the sides stay empty.
            if !focus {
                for x in [3.0, 14.5] {
                    NSBezierPath(roundedRect: NSRect(x: x, y: 5.5, width: 2.5, height: 5), xRadius: 0.6, yRadius: 0.6).fill()
                }
            }
            return true
        }
        image.accessibilityDescription = focus ? "\(CenterFrameInfo.name), focus mode on" : CenterFrameInfo.name
        return image
    }
}
