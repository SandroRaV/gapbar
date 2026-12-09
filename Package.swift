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
        .testTarget(name: "GapbarCoreTests", dependencies: ["GapbarCore"]),
    ]
)