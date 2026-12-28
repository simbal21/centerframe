/// Hardware identity of a display, as reported by CoreGraphics.
///
/// Serial numbers are often 0 (many monitors don't report one), so the stable key falls back to
/// the display UUID plus the panel's native resolution. Two identical monitors that still share a
/// key are told apart by `DisplayKeys.disambiguate`.
public struct DisplayIdentity: Equatable, Hashable, Sendable, Codable {
    public var vendor: UInt32
    public var model: UInt32
    public var serial: UInt32
    /// `CGDisplayCreateUUIDFromDisplayID`, if available.
    public var uuid: String?
    /// **Native** panel resolution in pixels (the largest native display mode), not the current
    /// mode: changing the scaling must not change the key. Used only when there is no serial number.
    public var pixelSize: ScreenSize

    public init(vendor: UInt32, model: UInt32, serial: UInt32, uuid: String?, pixelSize: ScreenSize) {
        self.vendor = vendor
        self.model = model
        self.serial = serial
        self.uuid = uuid
        self.pixelSize = pixelSize
    }

    /// The key under which this display's profile is stored.
    public var key: String {
        if serial != 0 {
            return "\(vendor)-\(model)-\(serial)"
        }
        let uuidPart = uuid ?? "nouuid"
        return "\(vendor)-\(model)-\(uuidPart)-\(Int(pixelSize.width))x\(Int(pixelSize.height))"
    }
}

/// Telling identical monitors apart.
public enum DisplayKeys {
    /// Connected displays that would share a profile key (identical monitors that report the same
    /// serial number, or none and no UUID) would share one profile. Those are keyed without the
    /// serial: by their display UUID, and without one by their left-to-right position. Displays
    /// with a unique key are unchanged.
    public static func disambiguate(_ displays: [DisplayInfo]) -> [DisplayInfo] {
        var result = displays
        let groups = Dictionary(grouping: result.indices, by: { result[$0].identity.key })
        for (_, indices) in groups where indices.count > 1 {
            let ordered = indices.sorted {
                (result[$0].frame.minX, result[$0].frame.minY) < (result[$1].frame.minX, result[$1].frame.minY)
            }
            for (position, index) in ordered.enumerated() {
                result[index].identity.serial = 0
                if result[index].identity.uuid == nil { result[index].identity.uuid = "position\(position)" }
            }
            // Same UUID too (should not happen): the position decides.
            let keys = ordered.map { result[$0].identity.key }
            if Set(keys).count < keys.count {
                for (position, index) in ordered.enumerated() {
                    result[index].identity.uuid = (result[index].identity.uuid ?? "") + "-position\(position)"
                }
            }
        }
        return result
    }
}

/// Everything the Core needs to know about one connected display.
/// All rectangles are in global top-left (Accessibility) coordinates; see `Coordinates`.
public struct DisplayInfo: Equatable, Sendable {
    public var identity: DisplayIdentity
    public var isBuiltIn: Bool
    /// Full display bounds in points.
    public var frame: ScreenRect
    /// Bounds minus menu bar and Dock, in points.
    public var visibleFrame: ScreenRect
    /// The panel's size in millimetres as the display reports it (`CGDisplayScreenSize`), as
    /// reported: `pointsPerMillimetre` decides whether it can be believed.
    public var physicalSize: ScreenSize?

    public init(identity: DisplayIdentity, isBuiltIn: Bool, frame: ScreenRect, visibleFrame: ScreenRect, physicalSize: ScreenSize? = nil) {
        self.physicalSize = physicalSize
        self.identity = identity
        self.isBuiltIn = isBuiltIn
        self.frame = frame
        self.visibleFrame = visibleFrame
    }

    /// How many points one millimetre of the panel shows at the current scaling; nil when the
    /// display reports no believable size.
    var pointsPerMillimetre: Double? {
        physicalSize.flatMap { PhysicalScale.pointsPerMillimetre(points: frame.size, millimetres: $0, nativePixels: identity.pixelSize) }
    }

    /// Height of the menu bar strip at the top of this display (0 if hidden).
    var menuBarInset: Double {
        max(0, visibleFrame.minY - frame.minY)
    }
}

/// Points per millimetre of a panel, so the frame is as large on the desk as the MacBook's screen
/// whatever scaling either display uses (SPEC §3 "Frame size").
public enum PhysicalScale {
    /// Panels CenterFrame believes: the long side between a small laptop and a big TV.
    static let believableLongSide: ClosedRange<Double> = 200...2500
    /// macOS assumes 72 dpi for a display that reports no size: that ratio is a guess, not a measurement.
    static let assumedPerMillimetre: Double = 72 / 25.4

    /// Measured along the long side (whole centimetres in the display's own data weigh least
    /// there, and it does not matter whether a turned display reports its size turned). nil for a
    /// size that is missing, out of range, of another shape than the picture (some displays report
    /// only their aspect ratio) or macOS' 72 dpi guess.
    static func pointsPerMillimetre(points: ScreenSize, millimetres: ScreenSize, nativePixels: ScreenSize) -> Double? {
        let long = max(points.width, points.height), short = min(points.width, points.height)
        let longMM = max(millimetres.width, millimetres.height), shortMM = min(millimetres.width, millimetres.height)
        guard long.isFinite, short > 0, shortMM > 0, believableLongSide.contains(longMM),
              abs((long / short) / (longMM / shortMM) - 1) <= 0.1 else { return nil }
        for side in [long, max(nativePixels.width, nativePixels.height)] where abs(side / longMM / assumedPerMillimetre - 1) < 0.001 {
            return nil
        }
        return long / longMM
    }
}

/// Lookups across all connected displays.
public enum Displays {
    /// The display containing `point` (half-open, so shared edges belong to exactly one display).
    public static func display(at point: ScreenPoint, in displays: [DisplayInfo]) -> DisplayInfo? {
        displays.first { $0.frame.contains(point) }
    }

    /// The display a window belongs to: the one with the largest overlap, falling back to the
    /// display under the window's center, then the nearest display.
    public static func display(for windowFrame: ScreenRect, in displays: [DisplayInfo]) -> DisplayInfo? {
        var best: (display: DisplayInfo, area: Double)?
        for d in displays {
            guard let overlap = d.frame.intersection(windowFrame) else { continue }
            let area = overlap.width * overlap.height
            if best == nil || area > best!.area { best = (d, area) }
        }
        if let best { return best.display }
        if let hit = display(at: windowFrame.center, in: displays) { return hit }
        return displays.min {
            Snapping.distance(from: windowFrame.center, to: $0.frame) < Snapping.distance(from: windowFrame.center, to: $1.frame)
        }
    }
}

/// Where a display sits among the others, for the menu's grey second line.
public enum DisplayPosition: String, Sendable {
    case left, right, above, below, middle
}

extension Displays {
    /// Where `display` sits relative to the other displays: the direction from their common
    /// center to its center, on the stronger axis. nil when it is the only display; `middle`
    /// when it sits between others (closer than a quarter of its size to their center).
    public static func position(of display: DisplayInfo, among displays: [DisplayInfo]) -> DisplayPosition? {
        let others = displays.filter { $0.identity != display.identity }
        guard !others.isEmpty else { return nil }
        let cx = others.map(\.frame.midX).reduce(0, +) / Double(others.count)
        let cy = others.map(\.frame.midY).reduce(0, +) / Double(others.count)
        let dx = display.frame.midX - cx, dy = display.frame.midY - cy
        if abs(dx) < display.frame.width / 4, abs(dy) < display.frame.height / 4 { return .middle }
        // Compare relative to the display's own size, so a wide monitor above a laptop that is
        // a bit off to one side still reads as "above".
        if abs(dx) / display.frame.width >= abs(dy) / display.frame.height {
            return dx < 0 ? .left : .right
        }
        return dy < 0 ? .above : .below   // top-left coordinates: smaller y is higher
    }

    /// The main display (the one with the menu bar) has its origin at 0,0.
    public static func isMain(_ display: DisplayInfo) -> Bool {
        display.frame.minX == 0 && display.frame.minY == 0
    }
}

/// What changed between two readings of the displays, for the log (MACOS.md Open,
/// "didChangeScreenParameters frequency"): every such notice makes things "under way" for 3 s,
/// so the device log must say how often it comes and why.
public enum DisplayDiff {
    /// One line: displays added and removed, frames changed (resolution, arrangement) and usable
    /// areas changed (Dock, menu bar), by display key; or that nothing CenterFrame reads changed.
    public static func describe(before: [DisplayInfo], after: [DisplayInfo]) -> String {
        let old = Dictionary(before.map { ($0.identity.key, $0) }, uniquingKeysWith: { first, _ in first })
        let new = Dictionary(after.map { ($0.identity.key, $0) }, uniquingKeysWith: { first, _ in first })
        var parts: [String] = []
        let added = new.keys.filter { old[$0] == nil }.sorted()
        let removed = old.keys.filter { new[$0] == nil }.sorted()
        let kept = new.keys.filter { old[$0] != nil }.sorted()
        let frames = kept.filter { old[$0]?.frame != new[$0]?.frame }
        let usable = kept.filter { old[$0]?.frame == new[$0]?.frame && old[$0]?.visibleFrame != new[$0]?.visibleFrame }
        if !added.isEmpty { parts.append("added \(added.joined(separator: ", "))") }
        if !removed.isEmpty { parts.append("removed \(removed.joined(separator: ", "))") }
        if !frames.isEmpty { parts.append("frame of \(frames.joined(separator: ", "))") }
        if !usable.isEmpty { parts.append("usable area (Dock / menu bar) of \(usable.joined(separator: ", "))") }
        return parts.isEmpty ? "nothing CenterFrame reads changed" : parts.joined(separator: "; ")
    }
}
