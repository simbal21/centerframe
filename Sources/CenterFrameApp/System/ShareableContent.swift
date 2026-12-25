@preconcurrency import ScreenCaptureKit

/// One ScreenCaptureKit list of windows and displays for every still taken within a second (the
/// Genie stills, the drawn-yet probes, the corner cover; MACOS.md fact 162). Asking for the list
/// makes the system enumerate every window on the Mac; a tab switch used to ask up to three times.
/// Time-based, plus a fresh start on every desktop change (`invalidate`: which windows are on
/// screen changed). A list that lacks what the caller needs (a window that just appeared) is
/// fetched again at once. Never written anywhere (DECISIONS D3).
@MainActor
enum ShareableContent {
    private static let maxAge: Double = 1
    private static var cached: (content: SCShareableContent, at: Double)?
    private static var pending: (task: Task<SCShareableContent, Error>, generation: Int)?
    /// Counts desktop changes: a list asked for before the last one is never kept or handed out.
    private static var generation = 0

    /// The list, at most a second old and from after the last desktop change, unless `isEnough`
    /// says it lacks what is needed. Off-screen windows are included (a still of a window waiting
    /// off screen, fact 80).
    static func current(_ isEnough: @Sendable (SCShareableContent) -> Bool = { _ in true }) async throws -> SCShareableContent {
        if let cached, ProcessInfo.processInfo.systemUptime - cached.at < maxAge, isEnough(cached.content) {
            return cached.content
        }
        // Several captures at once share one request, if it has what this one needs.
        if let pending, pending.generation == generation {
            let content = try await pending.task.value
            if isEnough(content), pending.generation == generation { return content }
        }
        let asked = generation
        let task = Task { try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false) }
        pending = (task, asked)
        defer { if pending?.generation == asked, pending?.task == task { pending = nil } }
        let content = try await task.value
        // The desktop changed while it was asked for: ask again, after the change.
        guard asked == generation else { return try await current(isEnough) }
        cached = (content, ProcessInfo.processInfo.systemUptime)
        return content
    }

    /// The window `id` in the list (fresh if a cached list lacks it).
    static func window(_ id: CGWindowID) async throws -> SCWindow? {
        try await current { $0.windows.contains { $0.windowID == id } }.windows.first { $0.windowID == id }
    }

    /// A still will be taken in about `delay` seconds: the list is asked for shortly before, so it
    /// is ready (and fresh) then. Nothing without Screen Recording.
    static func warm(for delay: Double) {
        guard CGPreflightScreenCaptureAccess() else { return }
        Task {
            try? await Task.sleep(for: .milliseconds(Int(max(delay - 0.2, 0) * 1000)))
            _ = try? await current()
        }
    }

    /// The desktop changed: on-screen flags in the list are out of date.
    static func invalidate() {
        generation += 1
        cached = nil
        pending = nil
    }
}
