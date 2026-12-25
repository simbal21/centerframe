import AppKit

/// The round pictures of the menu's switches, like those of Apple's own menus for Wi-Fi, Bluetooth
/// and Sound: a circle in the accent colour with a white symbol while on, a quiet grey one while
/// off. Drawn when shown, so it follows the accent colour, light and dark mode and Increase Contrast.
@MainActor
enum MenuBadge {
    private static let side: CGFloat = 26

    static func image(_ symbolName: String, on: Bool, enabled: Bool = true) -> NSImage {
        let configuration = NSImage.SymbolConfiguration(pointSize: 12.5, weight: .medium)
            .applying(NSImage.SymbolConfiguration(paletteColors: [on ? .white : .labelColor]))
        let symbol = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?.withSymbolConfiguration(configuration)
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            let strong = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
            (on ? NSColor.controlAccentColor : NSColor.labelColor.withAlphaComponent(strong ? 0.22 : 0.1)).setFill()
            NSBezierPath(ovalIn: rect).fill()
            guard let symbol else { return true }
            let size = symbol.size
            symbol.draw(in: NSRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2, width: size.width, height: size.height),
                        from: .zero, operation: .sourceOver, fraction: enabled ? 1 : 0.4)
            return true
        }
        image.isTemplate = false
        return image
    }
}

extension NSMenuItem {
    /// Makes the item a switch in that style; VoiceOver hears whether it is on.
    @MainActor
    func showSwitch(_ symbolName: String, on: Bool) {
        image = MenuBadge.image(symbolName, on: on, enabled: isEnabled)
        keepImageVisible()
        setAccessibilityLabel("\(title), \(on ? "on" : "off")")
    }

    /// The grey second line (macOS 14.4 and later).
    func showSubtitle(_ text: String?) {
        if #available(macOS 14.4, *) { subtitle = text }
    }
}
