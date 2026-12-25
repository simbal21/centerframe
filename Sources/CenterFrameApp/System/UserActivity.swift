import AppKit
import CenterFrameCore

/// How long nobody has touched keyboard, mouse or trackpad. Safety timers stretch while the user is
/// away, so an unused Mac is hardly ever woken for CenterFrame (MACOS.md fact 33). Reading it wakes nothing.
enum UserActivity {
    static var idleSeconds: Double {
        guard let any = CGEventType(rawValue: ~0) else { return 0 }
        return CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: any)
    }
}
