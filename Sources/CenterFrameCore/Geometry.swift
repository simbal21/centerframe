/// Minimal geometry types used throughout the Core.
///
/// The Core deliberately avoids CoreGraphics/Foundation geometry so it behaves identically on
/// macOS and Linux. The app layer converts to and from CGRect. The `Screen` prefix avoids clashes
/// with the legacy MacTypes `Point`, `Rect` and `Size` that AppKit brings into scope.
public struct ScreenPoint: Equatable, Hashable, Sendable, Codable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

/// A size whose width and height are never negative and never NaN or infinite.
public struct ScreenSize: Equatable, Hashable, Sendable, Codable {
    public var width: Double { didSet { width = Self.sanitize(width) } }
    public var height: Double { didSet { height = Self.sanitize(height) } }

    public init(width: Double, height: Double) {
        self.width = Self.sanitize(width)
        self.height = Self.sanitize(height)
    }

    static func sanitize(_ v: Double) -> Double {
        v.isFinite ? max(0, v) : 0
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(width: try c.decode(Double.self, forKey: .width), height: try c.decode(Double.self, forKey: .height))
    }

    private enum CodingKeys: String, CodingKey { case width, height }
}

/// An axis-aligned rectangle. `origin` is the corner with the smallest x and y in whatever
/// coordinate space the caller uses.
public struct ScreenRect: Equatable, Hashable, Sendable, Codable {
    public var origin: ScreenPoint
    public var size: ScreenSize

    public init(origin: ScreenPoint, size: ScreenSize) {
        self.origin = origin
        self.size = size
    }

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.init(origin: ScreenPoint(x: x, y: y), size: ScreenSize(width: width, height: height))
    }

    public var minX: Double { origin.x }
    public var minY: Double { origin.y }
    public var maxX: Double { origin.x + size.width }
    public var maxY: Double { origin.y + size.height }
    public var width: Double { size.width }
    public var height: Double { size.height }
    public var midX: Double { origin.x + size.width / 2 }
    public var midY: Double { origin.y + size.height / 2 }
    public var center: ScreenPoint { ScreenPoint(x: midX, y: midY) }
    public var isEmpty: Bool { size.width <= 0 || size.height <= 0 }

    /// True if `point` lies inside the rectangle. Min edges are inclusive, max edges exclusive,
    /// so adjacent zones never both claim the same point.
    public func contains(_ point: ScreenPoint) -> Bool {
        point.x >= minX && point.x < maxX && point.y >= minY && point.y < maxY
    }

    /// The overlapping part of two rectangles, or nil if they don't overlap.
    public func intersection(_ other: ScreenRect) -> ScreenRect? {
        let x0 = max(minX, other.minX), x1 = min(maxX, other.maxX)
        let y0 = max(minY, other.minY), y1 = min(maxY, other.maxY)
        guard x1 > x0, y1 > y0 else { return nil }
        return ScreenRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
    }

    /// The smallest rectangle containing both.
    public func union(_ other: ScreenRect) -> ScreenRect {
        let x0 = min(minX, other.minX), x1 = max(maxX, other.maxX)
        let y0 = min(minY, other.minY), y1 = max(maxY, other.maxY)
        return ScreenRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
    }

    /// The smallest rectangle around all of `rects`; nil for none.
    public static func union(of rects: [ScreenRect]) -> ScreenRect? {
        guard let first = rects.first else { return nil }
        return rects.dropFirst().reduce(first) { $0.union($1) }
    }

    /// Whether the two overlap by more than half a point each way (touching edges and rounding
    /// slivers don't count).
    public func overlaps(_ other: ScreenRect) -> Bool {
        guard let overlap = intersection(other) else { return false }
        return overlap.width > 0.5 && overlap.height > 0.5
    }

    /// The rectangle with every edge moved down to a whole point.
    ///
    /// Window frames should land on whole points: on 1x displays half a point is half a pixel,
    /// which the window server rounds, so the preview and the real frame would differ.
    /// Width and height follow from the rounded edges, so gaps between zones stay exact.
    public func alignedToPoints() -> ScreenRect {
        let x0 = minX.rounded(.down), x1 = maxX.rounded(.down)
        let y0 = minY.rounded(.down), y1 = maxY.rounded(.down)
        return ScreenRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
    }

    /// The rectangle moved (not resized) so that it lies inside `bounds` as far as possible.
    /// If it is larger than `bounds`, its top-left corner is aligned with `bounds`.
    public func movedInside(_ bounds: ScreenRect) -> ScreenRect {
        var x = minX, y = minY
        if x + width > bounds.maxX { x = bounds.maxX - width }
        if y + height > bounds.maxY { y = bounds.maxY - height }
        x = max(x, bounds.minX)
        y = max(y, bounds.minY)
        return ScreenRect(x: x, y: y, width: width, height: height)
    }

    /// The rectangle shrunk by `dx` on the left and right and `dy` on the top and bottom.
    /// If an inset is larger than half the rectangle, that dimension collapses to zero
    /// around the original center instead of moving past it.
    public func insetBy(dx: Double, dy: Double) -> ScreenRect {
        let w = max(0, width - 2 * dx)
        let h = max(0, height - 2 * dy)
        return ScreenRect(x: midX - w / 2, y: midY - h / 2, width: w, height: h)
    }
}
