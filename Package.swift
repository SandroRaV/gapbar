// swift-tools-version: 6.2
// (6.2 is the minimum for the `.macOS(.v26)` platform option; CLT on the dev
// machine is Swift 6.4.2.)
import PackageDescription

let package = Package(
    name: "Gapbar",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "GapbarCore", targets: ["GapbarCore"]),
        .executable(name: "gapbar", targets: ["GapbarCLI"]),
    ],
    targets: [
        .target(name: "GapbarCore"),
        .executableTarget(name: "GapbarCLI", dependencies: ["GapbarCore"]),
        // Self-check executable, not a testTarget: this machine's Command Line
        // Tools ship neither XCTest.framework (Xcode-only) nor a working
        // swift-testing macro plugin, so `swift test` cannot compile either.
        // Run: swift run GapbarCoreTests  (exit code 0 = all checks passed).
        // Migrate to XCTest once Xcode is installed (M1 follow-up).
        .executableTarget(name: "GapbarCoreTests", dependencies: ["GapbarCore"], path: "Tests/GapbarCoreTests"),
    ]
)