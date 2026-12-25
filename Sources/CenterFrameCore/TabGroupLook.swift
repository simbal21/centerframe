/// How a group tab looks and is called (SPEC §7 "Groups"): its suggested name, the gradient of
/// its members' colours, and the colour of one app taken from its icon. Pure; the app reads the
/// icons and the apps' Info.plist locally.

/// A colour, each part 0…1.
public struct RGB: Equatable, Hashable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double

    public init(red: Double, green: Double, blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }
}

public enum TabGroupName {
    /// The plain English names of the App Store categories (`LSApplicationCategoryType`).
    static let categories: [String: String] = [
        "business": "Business", "developer-tools": "Developer Tools", "education": "Education",
        "entertainment": "Entertainment", "finance": "Finance", "games": "Games",
        "graphics-design": "Graphics & Design", "healthcare-fitness": "Health & Fitness", "lifestyle": "Lifestyle",
        "medical": "Medical", "music": "Music", "news": "News", "photography": "Photography",
        "productivity": "Productivity", "reference": "Reference", "social-networking": "Social Networking",
        "sports": "Sports", "travel": "Travel", "utilities": "Utilities", "video": "Video", "weather": "Weather",
    ]

    /// The name of the automatic group of an overfull lane.
    public static let more = "More"

    /// "public.app-category.music" → "Music"; every kind of game ("…-games") is "Games".
    public static func categoryName(_ type: String?) -> String? {
        guard let type else { return nil }
        let prefix = "public.app-category."
        guard type.hasPrefix(prefix) else { return nil }
        let key = String(type.dropFirst(prefix.count))
        if key.hasSuffix("-games") { return "Games" }
        return categories[key]
    }

    /// One member as the name sees it: its app's name and App Store category type.
    public struct App: Equatable, Sendable {
        public var name: String
        public var category: String?

        public init(name: String, category: String?) {
            self.name = name
            self.category = category
        }
    }

    /// The suggested name: one app's windows are named after the app; apps that share an App
    /// Store category after the category ("Music"); otherwise the apps' names ("Mail & Calendar",
    /// "Mail, Calendar & 1 More").
    public static func suggest(_ apps: [App]) -> String {
        var names: [String] = []
        for app in apps where !app.name.isEmpty && !names.contains(app.name) { names.append(app.name) }
        if names.count <= 1 { return names.first ?? "Group" }
        let kinds = Set(apps.map { categoryName($0.category) })
        if kinds.count == 1, let shared = kinds.first ?? nil { return shared }
        if names.count == 2 { return "\(names[0]) & \(names[1])" }
        return "\(names[0]), \(names[1]) & \(names.count - 2) More"
    }
}

public enum TabGroupGradient {
    public struct Stop: Equatable, Sendable {
        /// 0 at the top of the tab, 1 at the bottom.
        public var location: Double
        public var color: RGB
    }

    /// The members' colours from top to bottom, evenly spaced (one colour: flat).
    public static func stops(_ colors: [RGB]) -> [Stop] {
        guard let first = colors.first else { return [] }
        guard colors.count > 1 else { return [Stop(location: 0, color: first), Stop(location: 1, color: first)] }
        let last = Double(colors.count - 1)
        return colors.enumerated().map { Stop(location: Double($0.offset) / last, color: $0.element) }
    }
}

/// An app's colour: the dominant colour of its icon. Near-white, near-black, grey and
/// transparent pixels do not count; of the rest, the hue with the most saturation wins (frequent
/// and vivid), and its pixels' average is the colour.
public enum IconColor {
    static let hueBins = 24
    /// Fewer coloured pixels than this share of the visible ones: a grey icon, no colour.
    static let minColouredShare = 0.03

    /// `rgba`: 8-bit red, green, blue, alpha per pixel (alpha premultiplied when `premultiplied`).
    public static func dominant(rgba: [UInt8], premultiplied: Bool = true) -> RGB? {
        var weight = Array(repeating: 0.0, count: hueBins)
        var sums = Array(repeating: (r: 0.0, g: 0.0, b: 0.0, w: 0.0), count: hueBins)
        var visible = 0, coloured = 0
        var index = 0
        while index + 3 < rgba.count {
            let a = Double(rgba[index + 3]) / 255
            defer { index += 4 }
            guard a >= 0.5 else { continue }
            visible += 1
            let scale = premultiplied ? 1 / a : 1
            let r = min(Double(rgba[index]) / 255 * scale, 1)
            let g = min(Double(rgba[index + 1]) / 255 * scale, 1)
            let b = min(Double(rgba[index + 2]) / 255 * scale, 1)
            let high = max(r, g, b), low = min(r, g, b)
            let saturation = high > 0 ? (high - low) / high : 0
            // Near black, near white and grey say nothing about the app.
            guard high >= 0.15, saturation >= 0.2, !(high > 0.92 && saturation < 0.25) else { continue }
            coloured += 1
            let bin = hueBin(r: r, g: g, b: b, high: high, low: low)
            weight[bin] += saturation
            sums[bin].r += r * saturation
            sums[bin].g += g * saturation
            sums[bin].b += b * saturation
            sums[bin].w += saturation
        }
        guard visible > 0, Double(coloured) >= Double(visible) * minColouredShare else { return nil }
        // A hue between two bins should not lose to a narrower one: neighbours count half.
        let smoothed: [Double] = (0..<hueBins).map { (bin: Int) -> Double in
            let next = weight[(bin + 1) % hueBins], previous = weight[(bin + hueBins - 1) % hueBins]
            return weight[bin] + 0.5 * (next + previous)
        }
        guard let best = smoothed.indices.max(by: { smoothed[$0] < smoothed[$1] }), sums[best].w > 0 else { return nil }
        let sum = sums[best]
        return RGB(red: sum.r / sum.w, green: sum.g / sum.w, blue: sum.b / sum.w)
    }

    private static func hueBin(r: Double, g: Double, b: Double, high: Double, low: Double) -> Int {
        let delta = high - low
        guard delta > 0 else { return 0 }
        var hue: Double
        if high == r { hue = (g - b) / delta } else if high == g { hue = 2 + (b - r) / delta } else { hue = 4 + (r - g) / delta }
        hue = (hue * 60).truncatingRemainder(dividingBy: 360)
        if hue < 0 { hue += 360 }
        return min(Int(hue / 360 * Double(hueBins)), hueBins - 1)
    }
}
