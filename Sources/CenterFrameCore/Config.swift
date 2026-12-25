/// Per-monitor settings. Every field has a default, so a hand-edited file may omit any of them.
/// Keys of removed settings (layout, size mode, gap, dead areas, custom zones, ...) are ignored.
public struct MonitorProfile: Equatable, Sendable, Codable {
    public var enabled: Bool = true
    /// Optional fixed frame height in points ("use MacBook height" when nil).
    public var heightOverride: Double?
    /// Vertical position of the frame inside the free space: 0 = top, 0.5 = centred, 1 = bottom.
    public var verticalPosition: Double = 0.5 { didSet { verticalPosition = Self.clampUnit(verticalPosition) } }
    /// The monitor's name as macOS last reported it (shown in Settings).
    public var name: String?

    public init() {}

    private enum CodingKeys: String, CodingKey { case enabled, heightOverride, verticalPosition, name }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        heightOverride = try c.decodeIfPresent(Double.self, forKey: .heightOverride)
        verticalPosition = Self.clampUnit(try c.decodeIfPresent(Double.self, forKey: .verticalPosition) ?? 0.5)
        name = try c.decodeIfPresent(String.self, forKey: .name)
    }

    private static func clampUnit(_ v: Double) -> Double { v.isFinite ? min(1, max(0, v)) : 0.5 }
}

/// The whole configuration, stored as JSON in Application Support (`ConfigCodec`).
public struct Config: Equatable, Sendable, Codable {
    /// 10: the rebuild (2026-11-04) dropped every setting of a removed feature.
    static let currentSchemaVersion = 10

    public var schemaVersion: Int = Config.currentSchemaVersion
    /// Profiles by `DisplayIdentity.key`.
    public var profiles: [String: MonitorProfile] = [:]
    public var builtInReference: BuiltInReference?
    /// Focus mode (⌃⇧F3) is on; it stays on across relaunches. Stored as `focusGlass`, its
    /// name before the rebuild, so existing files keep it.
    public var focusMode: Bool = false
    /// The user switched the built-in display on. `Config()` and files without the key keep it
    /// off (an older file never changes by itself); `Config.fresh()` starts with it on.
    public var builtInEnabled: Bool = false
    /// The MacBook also gets a frame and side zones like a monitor. Off: "tabs only, left".
    public var builtInFrame: Bool = false
    /// The setup assistant was finished once. Older files have none: the assistant shows.
    public var setupCompleted: Bool = false

    public init() {}

    /// The configuration of a first launch (no file yet, or a reset): the MacBook's own display
    /// is managed as "tabs only, left" without a frame.
    public static func fresh() -> Config {
        var config = Config()
        config.builtInEnabled = true
        return config
    }

    /// What CenterFrame runs on while its file can't be read (SPEC §1): not a fresh install, so
    /// the setup assistant is not reopened (it still opens when Accessibility is missing) and the
    /// MacBook keeps the default of an existing file (off). Nothing is saved meanwhile.
    public static func standInForUnreadableFile() -> Config {
        var config = Config()
        config.setupCompleted = true
        return config
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, profiles, builtInReference, builtInEnabled, builtInFrame, setupCompleted
        case focusMode = "focusGlass"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Config.currentSchemaVersion
        profiles = try c.decodeIfPresent([String: MonitorProfile].self, forKey: .profiles) ?? [:]
        builtInReference = try c.decodeIfPresent(BuiltInReference.self, forKey: .builtInReference)
        focusMode = try c.decodeIfPresent(Bool.self, forKey: .focusMode) ?? false
        builtInEnabled = try c.decodeIfPresent(Bool.self, forKey: .builtInEnabled) ?? false
        builtInFrame = try c.decodeIfPresent(Bool.self, forKey: .builtInFrame) ?? false
        setupCompleted = try c.decodeIfPresent(Bool.self, forKey: .setupCompleted) ?? false
    }

    public func profile(for display: DisplayInfo) -> MonitorProfile? {
        profiles[display.identity.key]
    }

    /// Whether CenterFrame manages this display. Displays without a profile (new monitors) are
    /// never touched; the built-in display only after the user switched it on.
    public func isActive(_ display: DisplayInfo) -> Bool {
        guard profile(for: display)?.enabled == true else { return false }
        return !display.isBuiltIn || builtInEnabled
    }

    /// Whether CenterFrame draws a frame (and side zones) on this display. The built-in display
    /// has one only when the user asked for it; otherwise it is "tabs only, left" (`TabsOnly`).
    public func hasFrame(_ display: DisplayInfo) -> Bool {
        !display.isBuiltIn || builtInFrame
    }

    /// Creates or replaces the profile for a display.
    public mutating func setProfile(_ profile: MonitorProfile, for display: DisplayInfo) {
        profiles[display.identity.key] = profile
    }
}
