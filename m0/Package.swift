// swift-tools-version: 6.0
// M0 gesture spike (docs/14-gesture-spike.md). Build: `swift build -c release` (Command Line Tools only).
import PackageDescription

let package = Package(
    name: "m0",
    // InlineArray (no per-frame allocation in TapCore) and the Synchronization module need macOS 26+.
    platforms: [.macOS("26.0")],
    products: [
        .library(name: "TapCore", targets: ["TapCore"]),
    ],
    targets: [
        // KEPT. Pure: no AppKit, no dlopen, no clock reads, no allocation per frame.
        .target(name: "TapCore"),
    ]
)
