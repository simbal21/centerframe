/// Identifies a zone within a monitor's layout: the frame in the middle, or a side zone.
public enum ZoneID: String, Sendable, CaseIterable {
    case center
    case left, right

    /// The frame holds a window; the other zones are side zones (shelves).
    public var isFrame: Bool { self == .center }
}

public struct Zone: Equatable, Sendable {
    public var id: ZoneID
    public var rect: ScreenRect

    public init(id: ZoneID, rect: ScreenRect) {
        self.id = id
        self.rect = rect
    }
}

/// Why a layout could not be computed.
public enum LayoutProblem: Error, Equatable, Sendable {
    /// The built-in display was never measured (first launch in clamshell mode). The UI asks for
    /// the MacBook model (`BuiltInPreset`).
    case noBuiltInReference
    /// The monitor's usable area is empty or smaller than the gaps.
    case displayTooSmall
}

public struct LayoutResult: Equatable, Sendable {
    /// Zones in priority order: the frame first, then side zones.
    public var zones: [Zone]
    /// The frame size after clamping (zero on a display without a frame).
    public var frameSize: ScreenSize

    public init(zones: [Zone], frameSize: ScreenSize) {
        self.zones = zones
        self.frameSize = frameSize
    }

    public func zone(_ id: ZoneID) -> Zone? {
        zones.first { $0.id == id }
    }

    /// The frame, nil on a display without one ("tabs only").
    public var frame: Zone? { zone(.center) }
}

/// The frame and side zones of a managed monitor (SPEC §3).
public enum LayoutEngine {
    /// Space between the frame and the side zones, and around the usable area.
    public static let gap: Double = 8
    /// Side zones narrower than this are left out: too small for a useful window.
    static let minimumSideZoneWidth: Double = 160

    /// The configured frame size before clamping to the monitor: as large on the desk as the
    /// MacBook's screen minus its menu bar, with the height override applied.
    static func requestedFrameSize(profile: MonitorProfile, display: DisplayInfo, builtIn: BuiltInReference?) -> Result<ScreenSize, LayoutProblem> {
        guard let builtIn else { return .failure(.noBuiltInReference) }
        var size = builtIn.size(on: display)
        if let h = profile.heightOverride, h.isFinite, h > 0 { size.height = h }
        return .success(size)
    }

    /// Computes all zones for one monitor, in global top-left coordinates: the frame centred
    /// horizontally at its vertical position, a side zone left and right of it (full usable
    /// height) where at least `minimumSideZoneWidth` is left.
    public static func layout(profile: MonitorProfile, display: DisplayInfo, builtIn: BuiltInReference?) -> Result<LayoutResult, LayoutProblem> {
        let requested: ScreenSize
        switch requestedFrameSize(profile: profile, display: display, builtIn: builtIn) {
        case let .success(s): requested = s
        case let .failure(p): return .failure(p)
        }
        let area = display.visibleFrame.insetBy(dx: gap, dy: gap)
        guard area.width >= 1, area.height >= 1 else { return .failure(.displayTooSmall) }

        let frameSize = ScreenSize(width: min(requested.width, area.width), height: min(requested.height, area.height))
        let frameX = area.midX - frameSize.width / 2
        let frameY = area.minY + (area.height - frameSize.height) * profile.verticalPosition

        var zones = [Zone(id: .center, rect: ScreenRect(x: frameX, y: frameY, width: frameSize.width, height: frameSize.height))]
        let leftWidth = frameX - gap - area.minX
        let rightX = frameX + frameSize.width + gap
        if leftWidth >= minimumSideZoneWidth {
            zones.append(Zone(id: .left, rect: ScreenRect(x: area.minX, y: area.minY, width: leftWidth, height: area.height)))
        }
        if area.maxX - rightX >= minimumSideZoneWidth {
            zones.append(Zone(id: .right, rect: ScreenRect(x: rightX, y: area.minY, width: area.maxX - rightX, height: area.height)))
        }
        zones = zones.map { Zone(id: $0.id, rect: $0.rect.alignedToPoints()) }
        return .success(LayoutResult(zones: zones, frameSize: frameSize))
    }
}
