import AppKit
import CenterFrameCore

/// Reads the connected displays from AppKit and CoreGraphics and converts them to the Core's
/// top-left coordinate space.
@MainActor
enum DisplayService {
    struct Snapshot {
        var displays: [DisplayInfo]
        var names: [String: String]
        /// Height of the primary (menu bar) display, needed for coordinate conversion.
        var primaryHeight: Double
    }

    static func snapshot() -> Snapshot {
        let screens = NSScreen.screens
        guard let primary = screens.first else { return Snapshot(displays: [], names: [:], primaryHeight: 0) }
        let primaryHeight = primary.frame.height
        var displays: [DisplayInfo] = []
        var names: [String: String] = [:]
        for screen in screens {
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { continue }
            let id = CGDirectDisplayID(number.uint32Value)
            let millimetres = CGDisplayScreenSize(id)
            let info = DisplayInfo(
                identity: identity(of: id),
                isBuiltIn: CGDisplayIsBuiltin(id) != 0,
                frame: Coordinates.flipped(ScreenRect(screen.frame), primaryHeight: primaryHeight),
                visibleFrame: Coordinates.flipped(ScreenRect(screen.visibleFrame), primaryHeight: primaryHeight),
                physicalSize: ScreenSize(width: millimetres.width, height: millimetres.height)
            )
            displays.append(info)
            names[info.identity.key] = screen.localizedName
        }
        // Identical monitors sharing a key get keys of their own (F3); their names follow.
        let distinct = DisplayKeys.disambiguate(displays)
        if distinct != displays {
            var renamed: [String: String] = [:]
            for (old, new) in zip(displays, distinct) { renamed[new.identity.key] = names[old.identity.key] }
            displays = distinct
            names = renamed
        }
        return Snapshot(displays: displays, names: names, primaryHeight: primaryHeight)
    }

    private static func identity(of id: CGDirectDisplayID) -> DisplayIdentity {
        var uuid: String?
        if let ref = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() {
            uuid = CFUUIDCreateString(nil, ref) as String?
        }
        return DisplayIdentity(
            vendor: CGDisplayVendorNumber(id),
            model: CGDisplayModelNumber(id),
            serial: CGDisplaySerialNumber(id),
            uuid: uuid,
            pixelSize: nativePixelSize(of: id)
        )
    }

    /// Native sizes by display ID and hardware numbers. Listing every display mode is slow, and
    /// the answer only changes when another monitor takes over an ID.
    private static var nativeSizes: [String: ScreenSize] = [:]

    /// The largest pixel mode, which is the panel's native resolution. Independent of the
    /// scaling the user picked, so the display key stays stable when scaling changes.
    private static func nativePixelSize(of id: CGDirectDisplayID) -> ScreenSize {
        let cacheKey = "\(id)-\(CGDisplayVendorNumber(id))-\(CGDisplayModelNumber(id))-\(CGDisplaySerialNumber(id))"
        if let cached = nativeSizes[cacheKey] { return cached }
        let size = readNativePixelSize(of: id)
        nativeSizes[cacheKey] = size
        return size
    }

    private static func readNativePixelSize(of id: CGDirectDisplayID) -> ScreenSize {
        let options = [kCGDisplayShowDuplicateLowResolutionModes: kCFBooleanTrue] as CFDictionary
        let modes = (CGDisplayCopyAllDisplayModes(id, options) as? [CGDisplayMode]) ?? []
        if let largest = modes.max(by: { $0.pixelWidth * $0.pixelHeight < $1.pixelWidth * $1.pixelHeight }) {
            return ScreenSize(width: Double(largest.pixelWidth), height: Double(largest.pixelHeight))
        }
        return ScreenSize(width: Double(CGDisplayPixelsWide(id)), height: Double(CGDisplayPixelsHigh(id)))
    }
}
