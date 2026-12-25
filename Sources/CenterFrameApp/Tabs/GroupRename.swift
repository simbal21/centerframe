import AppKit
import CenterFrameCore

/// Renaming a group in place (SPEC §7 "Groups": double-click the group tab, or "Rename Group…"): a
/// small field in the tabs' material appears right beside the group tab, the name selected.
/// Return or clicking elsewhere keeps the new name, Esc keeps the old one; an empty name goes back
/// to the suggested one. The field's panel is the one key-able panel CenterFrame has: it takes the
/// keyboard without activating CenterFrame, so the app in front stays in front (MACOS.md facts 123, 139).
@MainActor
final class GroupRename: NSObject, NSTextFieldDelegate {
    private var panel: NSPanel?
    private var field: NSTextField?
    private var commit: ((String) -> Void)?
    private var resignObserver: NSObjectProtocol?
    /// The app in front when editing began: it gets the keyboard back afterwards.
    private var previous: NSRunningApplication?
    /// Called whenever editing ends, saved or not.
    var onEnd: (() -> Void)?
    /// Right before the app that was in front is activated again (CenterFrame's own activation).
    var onActivate: ((pid_t) -> Void)?
    private static let size = NSSize(width: 220, height: 34)

    var isEditing: Bool { panel != nil }

    /// `tab`: the group tab (AppKit coordinates); the field stands on its inner side.
    func begin(name: String, beside tab: CGRect, side: ShelfSide, commit: @escaping (String) -> Void) {
        end(save: false, restoreFocus: false)
        self.commit = commit
        let front = NSWorkspace.shared.frontmostApplication
        previous = front?.processIdentifier == ProcessInfo.processInfo.processIdentifier ? nil : front
        let panel = KeyPanel(contentRect: NSRect(origin: .zero, size: Self.size), styleMask: [.borderless, .nonactivatingPanel],
                             backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = TabSurface.needsWindowShadow
        // Clicks on the clear glass beside the text stay here.
        panel.ignoresMouseEvents = false
        panel.level = Motion.tabLevel
        panel.becomesKeyOnlyIfNeeded = false
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle, .fullScreenAuxiliary]
        let face = NSView(frame: NSRect(origin: .zero, size: Self.size))
        let surface = TabSurface(content: face, radius: Self.size.height / 2)
        surface.frame = face.frame
        let field = NSTextField(string: name)
        field.frame = NSRect(x: 14, y: 6, width: Self.size.width - 28, height: 22)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 13)
        field.placeholderString = "Group Name"
        field.delegate = self
        field.setAccessibilityLabel("Group name")
        face.addSubview(field)
        panel.contentView = surface
        let x = side.outerEdgeIsLeft ? tab.maxX + 8 : tab.minX - 8 - Self.size.width
        var frame = NSRect(x: x, y: tab.midY - Self.size.height / 2, width: Self.size.width, height: Self.size.height)
        if let screen = NSScreen.screens.first(where: { $0.frame.intersects(tab) })?.visibleFrame {
            frame.origin.y = min(max(frame.minY, screen.minY), screen.maxY - frame.height)
        }
        panel.setFrame(frame, display: false)
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(field)
        field.currentEditor()?.selectAll(nil)
        self.panel = panel
        self.field = field
        resignObserver = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: panel,
                                                                queue: .main) { [weak self] _ in
            // Something else took the keyboard (a click elsewhere): keep the name, leave the focus there.
            MainActor.assumeIsolated { self?.end(save: true, restoreFocus: false) }
        }
    }

    /// Ends editing; `save` hands the name over. The field's panel goes, so no CenterFrame window
    /// stays key; with `restoreFocus` the app that was in front gets the keyboard back (after
    /// Return or Esc; a click elsewhere already gave it to what was clicked).
    func end(save: Bool, restoreFocus: Bool) {
        guard let panel else { return }
        let name = field?.stringValue ?? ""
        let done = commit
        let front = previous
        if let resignObserver { NotificationCenter.default.removeObserver(resignObserver) }
        resignObserver = nil
        self.panel = nil
        field = nil
        commit = nil
        previous = nil
        panel.makeFirstResponder(nil)
        panel.orderOut(nil)
        if restoreFocus, let front, !front.isTerminated {
            onActivate?(front.processIdentifier)
            front.activate(from: .current)
        }
        if save { done?(name) }
        onEnd?()
    }

    func controlTextDidChange(_ note: Notification) {
        guard let field, field.stringValue.count > TabGroupBook.maxNameLength else { return }
        field.stringValue = String(field.stringValue.prefix(TabGroupBook.maxNameLength))
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)):
            end(save: true, restoreFocus: true)
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            end(save: false, restoreFocus: true)
            return true
        default:
            return false
        }
    }
}

/// A borderless panel that can take the keyboard (for the name field only).
private final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}
