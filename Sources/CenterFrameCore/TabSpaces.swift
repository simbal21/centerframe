/// Tabs on all desktops (SPEC §7 "Tabs and desktops", D9). A tab shows on every desktop
/// (Space) by default; per window it can be limited to one desktop or hidden on some (right-click).
/// The app learns which desktop it is on without private API (invisible probe panels per seen
/// desktop) and numbers them; this file is the pure decision.
public enum TabDesktopMode: Sendable, Equatable {
    /// Default: the tab is on every desktop.
    case all
    /// The tab shows only on the desktop where this was chosen.
    case onlyHere
    /// The tab is hidden on the desktop(s) where this was chosen, and shown elsewhere.
    case hiddenHere
}

/// A window's desktop choice stated in terms of desktop numbers the app has seen, so the hard rule
/// can be checked for it: a tab hidden by the user's choice on this desktop still counts as
/// "visible" for the watchdog, but only while it shows on at least one other desktop. A tab hidden
/// on every desktop would leave its window with nothing on screen to find it by, and must never
/// be possible.
public struct TabDesktopChoice: Sendable, Equatable {
    /// "Only on this desktop": the one desktop the tab shows on. nil: no such limit.
    public var onlySpace: Int?
    /// "Not on this desktop": desktops the tab is hidden on.
    public var hiddenSpaces: Set<Int>

    public init(onlySpace: Int? = nil, hiddenSpaces: Set<Int> = []) {
        self.onlySpace = onlySpace
        self.hiddenSpaces = hiddenSpaces
    }

    public var mode: TabDesktopMode {
        if onlySpace != nil { return .onlyHere }
        if !hiddenSpaces.isEmpty { return .hiddenHere }
        return .all
    }

    /// Whether the tab shows on `space`. `nil` is a desktop the app cannot tell (a full-screen
    /// Space whose probe could not be placed): everything but an "only here" tab shows there.
    public func isShown(on space: Int?) -> Bool {
        if let only = onlySpace { return space == only }
        guard let space else { return true }
        return !hiddenSpaces.contains(space)
    }

    /// Whether the tab shows on at least one of the known desktops. Conservative: a desktop the
    /// app has never seen does not count.
    func isShownSomewhere(among known: Set<Int>) -> Bool {
        if let only = onlySpace { return known.contains(only) }
        if hiddenSpaces.isEmpty { return true }
        return known.contains { !hiddenSpaces.contains($0) }
    }

    /// Whether "not on this desktop" may be chosen on `space`: it must leave the tab on at least
    /// one other known desktop. (With one known desktop it is refused: that would hide the tab
    /// everywhere.)
    public func canHide(on space: Int, among known: Set<Int>) -> Bool {
        hiding(on: space).isShownSomewhere(among: known)
    }

    /// The choice after "Hide on This Desktop" on `space`.
    public func hiding(on space: Int) -> TabDesktopChoice {
        var next = self
        next.onlySpace = nil
        next.hiddenSpaces.insert(space)
        return next
    }

    /// Two desktops turned out to be the same one (probes found together): `from` becomes `to`.
    public func merging(_ from: Int, into to: Int) -> TabDesktopChoice {
        TabDesktopChoice(onlySpace: onlySpace == from ? to : onlySpace,
                         hiddenSpaces: Set(hiddenSpaces.map { $0 == from ? to : $0 }))
    }

    /// The choice after the known desktops changed: one that now shows nowhere is dropped
    /// (back to all desktops), so a tab can never be lost to a desktop that went away.
    public func sanitized(among known: Set<Int>) -> TabDesktopChoice {
        isShownSomewhere(among: known) ? self : TabDesktopChoice()
    }
}

public enum TabSpaces {
    /// For the watchdog: whether a window's tab counts as visible. On a desktop where the choice
    /// shows it, the tab must really be on screen (`tabOnScreenHere`); on a desktop where the
    /// user's choice hides it, that is no lost window as long as it shows somewhere else.
    public static func countsAsVisible(_ choice: TabDesktopChoice, current: Int?, known: Set<Int>,
                                       tabOnScreenHere: Bool) -> Bool {
        choice.isShown(on: current) ? tabOnScreenHere : choice.isShownSomewhere(among: known)
    }
}
