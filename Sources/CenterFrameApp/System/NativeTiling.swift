import Foundation

/// macOS' own edge tiling (macOS 15+): a window dragged to the very screen edge is tiled by macOS.
/// CenterFrame steps aside there (SPEC §4) and waits before parking a window dropped into the
/// MacBook's drop box at the edge (SPEC §11). The preference keys are undocumented
/// (`com.apple.WindowManager`, MACOS.md fact 49): read optionally, never written, macOS default
/// when missing.
enum NativeTiling {
    static func edgeTilingIsOn() -> Bool {
        guard #available(macOS 15, *) else { return false }
        let defaults = UserDefaults(suiteName: "com.apple.WindowManager")
        func flag(_ key: String) -> Bool { (defaults?.object(forKey: key) as? NSNumber)?.boolValue ?? true }
        return flag("EnableTilingByEdgeDrag") || flag("EnableTopTilingByEdgeDrag")
    }
}
