// swift-tools-version: 6.0
import PackageDescription

// CenterFrame has zero third-party dependencies on purpose (DECISIONS D2).
// The pure-logic Core builds and tests on Linux, so CI can verify it without a Mac.
// The macOS app target only exists when building on macOS.

var products: [Product] = [
    .library(name: "CenterFrameCore", targets: ["CenterFrameCore"]),
]

var targets: [Target] = [
    .target(name: "CenterFrameCore"),
    .testTarget(name: "CenterFrameCoreTests", dependencies: ["CenterFrameCore"]),
]

// CF_CORE_ONLY=1 builds and tests only the Core (fast, and what Linux CI runs).
import Foundation
let coreOnly = ProcessInfo.processInfo.environment["CF_CORE_ONLY"] == "1"

#if os(macOS)
if !coreOnly {
products.append(.executable(name: "CenterFrame", targets: ["CenterFrameApp"]))
targets.append(
    .executableTarget(
        name: "CenterFrameApp",
        dependencies: ["CenterFrameCore"]
    )
)
}
#endif

let package = Package(
    name: "CenterFrame",
    platforms: [.macOS(.v14)],
    products: products,
    targets: targets
)
