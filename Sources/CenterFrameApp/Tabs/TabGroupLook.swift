import AppKit
import CenterFrameCore

/// What a group tab shows (SPEC §7 "Groups"): its name (the one the user gave it, else one
/// suggested from its members' apps) and its members' colours. An app's colour is the dominant
/// colour of its icon (`IconColor`), worked out locally from a 32 × 32 copy of the icon and kept
/// per app; its category is read from its own Info.plist file (`LSApplicationCategoryType`). Nothing
/// leaves the Mac (D2).
@MainActor
enum TabGroupLook {
    private static var colors: [String: RGB?] = [:]
    private static var categories: [String: String?] = [:]
    /// The size the icon is read at: enough for its colours, cheap to go through.
    private static let sample = 32

    /// The group's name: "More" for the automatic group, else the user's name or the suggestion.
    static func name(of id: TabGroupID, customName: String?, members: [SideTab]) -> String {
        if case .more = id { return TabGroupName.more }
        if case let .app(name) = id { return TabGroupName.suggest([TabGroupName.App(name: name, category: nil)]) }
        if let customName { return customName }
        return TabGroupName.suggest(members.map { tab in
            let app = NSRunningApplication(processIdentifier: tab.pid)
            return TabGroupName.App(name: app?.localizedName ?? "", category: app.flatMap { category(of: $0) })
        })
    }

    /// The members' colours, top to bottom (a grey icon gives the system grey).
    static func colors(of members: [SideTab]) -> [NSColor] {
        members.map { tab in
            guard let app = NSRunningApplication(processIdentifier: tab.pid), let rgb = color(of: app) else { return .systemGray }
            return NSColor(srgbRed: rgb.red, green: rgb.green, blue: rgb.blue, alpha: 1)
        }
    }

    /// VoiceOver's name for a group tab: "<name>, group of N windows".
    static func spoken(name: String, count: Int) -> String {
        "\(name), group of \(count) window\(count == 1 ? "" : "s")"
    }

    private static func key(of app: NSRunningApplication) -> String? {
        app.bundleIdentifier ?? app.bundleURL?.path
    }

    private static func category(of app: NSRunningApplication) -> String? {
        guard let key = key(of: app) else { return nil }
        if let known = categories[key] { return known }
        // Read as a plain file: no bundle is loaded (D2).
        let plist = app.bundleURL.flatMap { try? Data(contentsOf: $0.appendingPathComponent("Contents/Info.plist")) }
        let info = plist.flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) as? [String: Any] }
        let type = info?["LSApplicationCategoryType"] as? String
        categories[key] = type
        return type
    }

    private static func color(of app: NSRunningApplication) -> RGB? {
        guard let key = key(of: app) else { return nil }
        if let known = colors[key] { return known }
        let rgb = app.icon.flatMap(dominant)
        colors[key] = rgb
        return rgb
    }

    /// The icon drawn small into a known pixel format (8-bit RGBA, premultiplied, sRGB).
    private static func dominant(of icon: NSImage) -> RGB? {
        let side = sample
        var rect = NSRect(x: 0, y: 0, width: side, height: side)
        guard let image = icon.cgImage(forProposedRect: &rect, context: nil, hints: nil),
              let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8,
                                          bytesPerRow: side * 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        return drawn ? IconColor.dominant(rgba: pixels) : nil
    }
}
