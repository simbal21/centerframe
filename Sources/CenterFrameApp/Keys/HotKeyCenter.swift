import AppKit
import Carbon.HIToolbox
import CenterFrameCore

/// Tags our hotkeys so the shared Carbon handler ignores everyone else's ("CFRM").
private let hotKeySignature: OSType = 0x4346_524D

/// System-wide hotkeys via Carbon's RegisterEventHotKey. Unlike a keyboard event tap, this needs
/// no Input Monitoring permission and only ever sees the registered combinations.
///
/// macOS 15+ rejects combinations whose only modifiers are ⌥ and/or ⇧ (MACOS.md fact 37), so ⇧F3
/// works only through the key tap. Plain function keys are fine.
@MainActor
final class HotKeyCenter {
    static let shared = HotKeyCenter()

    struct HotKey {
        let keyCode: UInt32
        let modifiers: UInt32
    }

    private var actions: [UInt32: @MainActor () -> Void] = [:]
    private var refs: [UInt32: EventHotKeyRef] = [:]
    private var handlerInstalled = false

    /// Returns false if macOS refused the combination (taken by another app or not allowed).
    @discardableResult
    func register(id: UInt32, _ hotKey: HotKey, action: @escaping @MainActor () -> Void) -> Bool {
        installHandlerIfNeeded()
        unregister(id: id)
        var ref: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: hotKeySignature, id: id)
        let status = RegisterEventHotKey(hotKey.keyCode, hotKey.modifiers, hotKeyID, GetApplicationEventTarget(), 0, &ref)
        Log.keys.debug("hotkey \(id, privacy: .public) key \(hotKey.keyCode, privacy: .public) mods \(hotKey.modifiers, privacy: .public) status \(status, privacy: .public)")
        guard status == noErr, let ref else { return false }
        refs[id] = ref
        actions[id] = action
        return true
    }

    func unregister(id: UInt32) {
        if let ref = refs.removeValue(forKey: id) { UnregisterEventHotKey(ref) }
        actions[id] = nil
    }

    fileprivate func fire(_ id: UInt32) {
        Log.keys.debug("hotkey fired \(id, privacy: .public)")
        actions[id]?()
    }

    private func installHandlerIfNeeded() {
        guard !handlerInstalled else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var hotKeyID = EventHotKeyID()
            let status = GetEventParameter(
                event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID
            )
            guard status == noErr, hotKeyID.signature == hotKeySignature else { return OSStatus(eventNotHandledErr) }
            let id = hotKeyID.id
            // Carbon delivers hotkey events on the main run loop.
            MainActor.assumeIsolated { HotKeyCenter.shared.fire(id) }
            return noErr
        }, 1, &spec, nil, nil)
        handlerInstalled = status == noErr
    }
}

extension ShortcutModifiers {
    /// Carbon's modifier mask for RegisterEventHotKey.
    var carbon: UInt32 {
        var mask = 0
        if contains(.control) { mask |= controlKey }
        if contains(.option) { mask |= optionKey }
        if contains(.shift) { mask |= shiftKey }
        if contains(.command) { mask |= cmdKey }
        return UInt32(mask)
    }

    init(_ flags: CGEventFlags) {
        var result: ShortcutModifiers = []
        if flags.contains(.maskControl) { result.insert(.control) }
        if flags.contains(.maskAlternate) { result.insert(.option) }
        if flags.contains(.maskShift) { result.insert(.shift) }
        if flags.contains(.maskCommand) { result.insert(.command) }
        self.init(rawValue: result.rawValue)
    }
}

extension Shortcut {
    var hotKey: HotKeyCenter.HotKey {
        .init(keyCode: UInt32(keyCode), modifiers: modifiers.carbon)
    }
}
