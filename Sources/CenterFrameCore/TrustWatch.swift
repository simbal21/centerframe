/// How often the tap thread asks whether Accessibility is still granted (MACOS.md facts 33, 160). A
/// tap that outlives a revoked grant can freeze the Mac's input, so the pace is once a second while
/// that is likely, and slow while it is not: each check wakes the processor.
public enum TrustWatch {
    /// Someone at the Mac counts as away after this long without input.
    static let away: Double = 60
    public static let longest: Double = 30

    /// - `settingsOpen`: System Settings runs, where the permission is switched off.
    /// - `trusted`: the last answer; while it is "no" the way back is watched closely too.
    /// - `idle`: seconds since the last key, click or movement.
    public static func interval(settingsOpen: Bool, trusted: Bool, idle: Double) -> Double {
        if settingsOpen || !trusted { return idle < away ? 1 : 5 }
        return idle < away ? 5 : longest
    }
}

/// How long the safety timers behind the event-driven checks wait (fact 33): short while someone
/// uses the Mac, long while nobody does. Every event that matters checks at once anyway.
public enum SafetyPace {
    /// The tabs' cover check: windows moved or opened by keyboard send no event of their own.
    /// In a short break it stays near, so keyboard work after it is noticed soon.
    public static func coverCheck(idle: Double, windowMoving: Bool) -> Double {
        if windowMoving || idle < 60 { return 2 }
        return idle < 300 ? 8 : 30
    }

    /// The check that every hidden window has a reachable tab (DECISIONS D7). `urgent`: a window is
    /// owed a way back, or the system is not calm; never slowed then.
    public static func hiddenCheck(idle: Double, urgent: Bool) -> Double {
        urgent || idle < 30 ? 5 : 30
    }
}
