// swift-tools-version:5.9
import PackageDescription

// Platform-neutral code (redaction rules, layout, token counting, ledger) lives in
// CheapshotPortable, which imports Foundation only. CheapshotCore holds the Apple-framework
// parts (Vision OCR, PDFKit, ImageIO, AppKit/UIKit) and re-exports CheapshotPortable, so code
// that says `import CheapshotCore` sees the same API as before the split.

// Swift (manifest): the targets every platform builds.
var targets: [Target] = [
    .target(name: "CheapshotPortable"),
    .testTarget(name: "CheapshotPortableTests", dependencies: ["CheapshotPortable"], resources: [.copy("Golden")]),
]
var products: [Product] = [
    .library(name: "CheapshotPortable", targets: ["CheapshotPortable"]),
]

#if !os(Windows) && !os(Linux)
// Apple-only targets. Left out of the manifest on Windows and Linux so `swift build` and
// `swift test` there only see the portable target (the windows-core job in windows-weekly.yml;
// cheapshot Windows investigation, section 7, "first step"; and the linux-portable job in ci.yml).
targets += [
    .target(
        name: "CheapshotCore",
        dependencies: ["CheapshotPortable"],
        // AppKit only on macOS: iOS has no AppKit. Core reaches it only behind `#if os(macOS)`.
        linkerSettings: [.linkedFramework("Vision"), .linkedFramework("AppKit", .when(platforms: [.macOS])),
                         .linkedFramework("PDFKit")]
    ),
    .target(name: "CheapshotCLI", dependencies: ["CheapshotCore"]),
    .executableTarget(name: "cheapshot", dependencies: ["CheapshotCore", "CheapshotCLI"]),
    .testTarget(name: "CheapshotCoreTests", dependencies: ["CheapshotCore"]),
    .testTarget(name: "CheapshotCLITests", dependencies: ["CheapshotCLI", "CheapshotCore"]),
]
products += [
    .library(name: "CheapshotCore", targets: ["CheapshotCore"]),
    .executable(name: "cheapshot", targets: ["cheapshot"]),
]
#endif

let package = Package(
    name: "cheapshot",
    // macOS 13 is the CLI's floor and stays put. iOS 17 is for the app (cheapshot native app plan,
    // step 1): only CheapshotCore is meant to build there; the CLI targets are macOS only.
    // Windows and Linux have no entry here: SwiftPM has no version to set for either.
    platforms: [.macOS(.v13), .iOS(.v17)],
    products: products,
    targets: targets
)
