import AppKit
import ApplicationServices
import CenterFrameCore

/// A handle to another app's window. AXUIElement is a thread-safe CF object, so sharing the
/// reference between the main actor and `WindowWorker` is safe.
struct WindowRef: @unchecked Sendable {
    let element: AXUIElement
    let pid: pid_t
    /// The window server's ID for this window, when it could be matched. Used to follow a
    /// window during a live drag, when Accessibility still reports the old position.
    var windowID: CGWindowID? = nil
}

struct WindowHit: Sendable {
    let window: WindowRef
    let frame: ScreenRect
}

/// Thin, synchronous wrappers around the Accessibility C API. Attribute names are spelled out
/// as strings to avoid importing mutable C globals. All frames are in top-left coordinates.
enum AX {
    /// How long a call may wait for an unresponsive app before giving up.
    static let messagingTimeout: Float = 0.25
    /// The access probe's shorter wait (SPEC NFR, MACOS.md fact 19): it asks up to 5 apps beside
    /// the worker, so Setup and the launch check answer within about a second even when apps hang.
    static let probeTimeout: Float = 0.2

    static var isTrusted: Bool { AXIsProcessTrusted() }

    /// Asks macOS to show its own "allow Accessibility" prompt (only once per app, macOS decides).
    static func requestTrust() {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value
    }

    static func element(_ element: AXUIElement, _ name: String) -> AXUIElement? {
        guard let value = attribute(element, name), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    static func string(_ element: AXUIElement, _ name: String) -> String? {
        attribute(element, name) as? String
    }

    static func bool(_ element: AXUIElement, _ name: String) -> Bool? {
        (attribute(element, name) as? NSNumber)?.boolValue
    }

    /// A live check that Accessibility really works (SPEC §2): asks up to five apps that show a
    /// window on screen for their windows. macOS can report CenterFrame as trusted while every
    /// answer is an error or windows without role and frame (an outdated permission entry).
    static func probe() -> AccessProbe {
        let own = ProcessInfo.processInfo.processIdentifier
        var pids: [pid_t] = []
        for hit in WindowServer.normalWindows(excludingPID: own) where !pids.contains(hit.pid) {
            pids.append(hit.pid)
            if pids.count == 5 { break }
        }
        guard !pids.isEmpty else { return .nothingToRead }
        for pid in pids {
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, probeTimeout)
            guard let windows = attribute(app, "AXWindows") as? [AXUIElement] else { continue }
            for window in windows {
                AXUIElementSetMessagingTimeout(window, probeTimeout)
                if string(window, "AXRole") == "AXWindow", frame(of: window) != nil { return .readable }
            }
        }
        return .unreadable
    }

    static func frame(of element: AXUIElement) -> ScreenRect? {
        guard let posValue = attribute(element, "AXPosition"), CFGetTypeID(posValue) == AXValueGetTypeID(),
              let sizeValue = attribute(element, "AXSize"), CFGetTypeID(sizeValue) == AXValueGetTypeID() else { return nil }
        var position = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(posValue as! AXValue, .cgPoint, &position),
              AXValueGetValue(sizeValue as! AXValue, .cgSize, &size) else { return nil }
        return ScreenRect(CGRect(origin: position, size: size))
    }

    static func setPosition(_ element: AXUIElement, _ point: ScreenPoint) {
        var p = point.cgPoint
        if let value = AXValueCreate(.cgPoint, &p) {
            AXUIElementSetAttributeValue(element, "AXPosition" as CFString, value)
        }
    }

    static func setSize(_ element: AXUIElement, _ size: ScreenSize) {
        var s = CGSize(width: size.width, height: size.height)
        if let value = AXValueCreate(.cgSize, &s) {
            AXUIElementSetAttributeValue(element, "AXSize" as CFString, value)
        }
    }

    /// Size, then position, then size again: moving to another display can clamp the first resize.
    static func setFrame(_ element: AXUIElement, _ frame: ScreenRect) {
        setSize(element, frame.size)
        setPosition(element, frame.origin)
        setSize(element, frame.size)
    }

    /// Some apps animate every AX-driven change while "enhanced user interface" is on (set by
    /// VoiceOver and some tools). Turn it off for the duration of `body`, then restore it.
    static func withoutEnhancedUI(pid: pid_t, _ body: () -> Void) {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, messagingTimeout)
        let wasOn = bool(app, "AXEnhancedUserInterface") == true
        if wasOn { AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanFalse) }
        body()
        if wasOn { AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue) }
    }

    /// Windows CenterFrame may move: standard windows and dialogs (not palettes, sheets or
    /// popovers) that are not full screen or minimized and whose position can be changed.
    static func isMovable(_ window: AXUIElement) -> Bool {
        guard let subrole = string(window, "AXSubrole"), subrole == "AXStandardWindow" || subrole == "AXDialog" else { return false }
        if bool(window, "AXFullScreen") == true || bool(window, "AXMinimized") == true { return false }
        var settable = DarwinBoolean(false)
        guard AXUIElementIsAttributeSettable(window, "AXPosition" as CFString, &settable) == .success else { return false }
        return settable.boolValue
    }

    static func children(_ element: AXUIElement) -> [AXUIElement] {
        guard let value = attribute(element, "AXChildren") as? [AnyObject] else { return [] }
        return value.compactMap { CFGetTypeID($0) == AXUIElementGetTypeID() ? ($0 as! AXUIElement) : nil }
    }

    static func pid(of element: AXUIElement) -> pid_t? {
        var pid: pid_t = 0
        return AXUIElementGetPid(element, &pid) == .success ? pid : nil
    }

    /// The window server's number of an Accessibility window. The one private call (DECISIONS D6);
    /// callers fall back to matching by frame when it gives nothing.
    static func windowID(of window: AXUIElement) -> CGWindowID? {
        var id: CGWindowID = 0
        return _AXUIElementGetWindow(window, &id) == .success && id != 0 ? id : nil
    }
}

/// Window number of an Accessibility window. Not in the public headers, but stable for years and
/// used by most window managers; it reads a local attribute and makes no network call.
@_silgen_name("_AXUIElementGetWindow")
private func _AXUIElementGetWindow(_ element: AXUIElement, _ id: UnsafeMutablePointer<CGWindowID>) -> AXError
