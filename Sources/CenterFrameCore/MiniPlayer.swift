import Foundation

/// Mini players (SPEC §10): a music app joining a shelf or a tab switches to its OWN mini player,
/// by the app's own menu item, and back when it leaves. The item is found by its exact title in
/// the app's menus (English or German, as the apps ship them; MACOS.md fact 108); nothing else of the
/// app is touched. Spotify 1.3 offers no such item (MACOS.md fact 109): its titles stay listed so a
/// version that has one works, and until then the press finds nothing and it is an ordinary window.
public enum MiniPlayer {
    /// Apps with a mini player in their menus.
    public static let bundleIDs: Set<String> = ["com.apple.Music", "com.spotify.client"]

    public enum Direction: Sendable { case open, close }

    /// Mini players are small: a window this size or smaller either way may be one (MACOS.md
    /// fact 108).
    static let maxSize: Double = 700

    /// Whether the app's front window after the switch can be its mini player: another window
    /// than the big one, at most 700 × 700 pt.
    public static func canBeMiniPlayer(_ size: ScreenSize, isBigWindow: Bool) -> Bool {
        !isBigWindow && size.width <= maxSize && size.height <= maxSize
    }

    /// Titles, normalized (lowercase, no spaces, dashes or trailing dots), from Music's and
    /// Spotify's own English and German strings.
    private static let openTitles: Set<String> = ["switchtominiplayer", "zumminiplayerwechseln", "openminiplayer", "miniplayeröffnen"]
    private static let closeTitles: Set<String> = ["switchfromminiplayer", "vomminiplayerwechseln", "ausminiplayerwechseln",
                                                   "closeminiplayer", "miniplayerschließen"]
    /// A bare "MiniPlayer" item, used as a toggle only when the app has no explicit item.
    private static let toggleTitle = "miniplayer"

    static func normalize(_ title: String) -> String {
        var t = title.precomposedStringWithCanonicalMapping.lowercased()
        for junk in [" ", "-", "\u{00A0}", "…", "."] { t = t.replacingOccurrences(of: junk, with: "") }
        return t
    }

    /// The index of the menu item that switches the mini player in `direction`, or nil.
    public static func pick(_ direction: Direction, in titles: [String]) -> Int? {
        let normalized = titles.map(normalize)
        let wanted = direction == .open ? openTitles : closeTitles
        if let index = normalized.firstIndex(where: wanted.contains) { return index }
        let hasExplicit = normalized.contains { openTitles.contains($0) || closeTitles.contains($0) }
        return hasExplicit ? nil : normalized.firstIndex(of: toggleTitle)
    }
}
