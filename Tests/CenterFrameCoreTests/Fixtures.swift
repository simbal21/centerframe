@testable import CenterFrameCore

/// Realistic setups, all in global top-left (Accessibility) coordinates.
enum Fixtures {
    /// 14" MacBook Pro at default scaling: 1512 x 982 pt, menu bar with notch ~38 pt, Dock hidden.
    static let builtIn14 = DisplayInfo(
        identity: DisplayIdentity(vendor: 1552, model: 41_234, serial: 0, uuid: "BUILTIN-UUID", pixelSize: ScreenSize(width: 3024, height: 1964)),
        isBuiltIn: true,
        frame: ScreenRect(x: 0, y: 0, width: 1512, height: 982),
        visibleFrame: ScreenRect(x: 0, y: 38, width: 1512, height: 944)
    )

    /// 27" 1440p monitor right of the MacBook, top edges aligned, menu bar 25 pt, no Dock.
    static func monitor27(
        x: Double = 1512, y: Double = 0,
        width: Double = 2560, height: Double = 1440,
        visibleInsets: (left: Double, top: Double, right: Double, bottom: Double) = (0, 25, 0, 0),
        serial: UInt32 = 0x1234
    ) -> DisplayInfo {
        DisplayInfo(
            identity: DisplayIdentity(vendor: 4268, model: 41_200, serial: serial, uuid: "EXT-UUID", pixelSize: ScreenSize(width: 2560, height: 1440)),
            isBuiltIn: false,
            frame: ScreenRect(x: x, y: y, width: width, height: height),
            visibleFrame: ScreenRect(
                x: x + visibleInsets.left, y: y + visibleInsets.top,
                width: width - visibleInsets.left - visibleInsets.right,
                height: height - visibleInsets.top - visibleInsets.bottom
            )
        )
    }

    static let reference14 = BuiltInReference(builtIn: builtIn14)!
}
