/// Tabs on a full-screen app's Space (SPEC §7 "Auto-hide", MACOS.md fact 180). No public API
/// brings another app's window into a full-screen Space, so a tab there could not be used: the
/// lanes of a display that shows a full-screen Space tuck away (as when a window covers them) and
/// the edge does not call them back; they come out again once that display shows a desktop. Per
/// display: with a monitor one display can be full screen while the other shows a desktop.
///
/// Pure: the app reads the window server (one list, the one the cover check reads anyway) and asks
/// the candidate window's own app for `AXFullScreen`, once per window, on the worker.
public enum TabFullScreen {
    /// An on-screen normal (layer 0) window, front to back as the window server lists them.
    public struct Window: Equatable, Sendable {
        public var id: UInt32
        public var frame: ScreenRect

        public init(id: UInt32, frame: ScreenRect) {
            self.id = id
            self.frame = frame
        }
    }

    /// A window that may be a display's full-screen window.
    public struct Candidate: Equatable, Sendable {
        public var id: UInt32
        /// As large as the display (±2 pt). On a notched MacBook a full-screen window can stop
        /// below the camera housing instead, so `exact` is false then.
        public var exact: Bool
    }

    /// How far below the display's top a full-screen window may start (the notched MacBook's
    /// menu-bar strip is about 32–38 pt).
    static let topAllowance: Double = 44
    static let tolerance: Double = 2

    /// Whether `window` fills `display`: full width, down to the bottom, from the top or from
    /// just below the notch strip. nil when it does not.
    static func fill(of window: ScreenRect, display: ScreenRect) -> Candidate? {
        let t = tolerance
        guard abs(window.minX - display.minX) <= t, abs(window.maxX - display.maxX) <= t,
              abs(window.maxY - display.maxY) <= t,
              window.minY >= display.minY - t, window.minY <= display.minY + topAllowance else { return nil }
        return Candidate(id: 0, exact: abs(window.minY - display.minY) <= t)
    }

    /// Per display (by its frame), the front-most on-screen normal window that fills it. Only these
    /// are asked whether they are full screen; a display without one shows a desktop.
    public static func candidates(windows: [Window], displays: [ScreenRect]) -> [ScreenRect: Candidate] {
        var result: [ScreenRect: Candidate] = [:]
        for display in displays {
            for window in windows {
                guard var candidate = fill(of: window.frame, display: display) else { continue }
                candidate.id = window.id
                result[display] = candidate
                break
            }
        }
        return result
    }

    /// Whether the candidate's display shows a full-screen Space: its app's own answer
    /// (`AXFullScreen`; a zoomed window or a game's borderless one on a desktop says no). With no
    /// answer (a hung app, fact 7) by size alone, as for F3 (fact 26): only a window exactly as
    /// large as its display counts then.
    public static func isFullScreen(_ candidate: Candidate, answer: Bool?) -> Bool {
        answer ?? candidate.exact
    }

    /// A window out of its tab that the user resized or moved (SPEC §7 "Pinned"): whether it may
    /// have gone full screen (it fills one of `displays`), so its app is asked before its new
    /// frame is taken as placed by hand (D5: macOS' own full screen keeps its result). nil: it
    /// does not; else whether it counts as full screen without an answer.
    public static func mayBeFullScreen(_ frame: ScreenRect, displays: [ScreenRect]) -> Candidate? {
        displays.lazy.compactMap { fill(of: frame, display: $0) }.first
    }
}
