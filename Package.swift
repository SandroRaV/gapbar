// swift-tools-version: 6.2
// (6.2 is the minimum for the `.macOS(.v26)` platform option; the dev machine
// runs Xcode 27.2 with Swift 6.4.2.)
import PackageDescription

let package = Package(
    name: "Gapbar",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "GapbarCore", targets: ["GapbarCore"]),
        .executable(name: "gapbar", targets: ["GapbarCLI"]),
        .executable(name: "GapbarApp", targets: ["GapbarApp"]),
    ],
    targets: [
        .target(name: "GapbarCore"),
        .executableTarget(name: "GapbarCLI", dependencies: ["GapbarCore"]),
        // Menu bar agent. SPM executable + App/make-app.sh bundle script
        // (Info.plist with LSUIElement, ad-hoc signing) for M1; the real
        // Xcode app target for archiving/notarization lands in M2.
        .executableTarget(name: "GapbarApp", dependencies: ["GapbarCore"]),
        .testTarget(name: "GapbarCoreTests", dependencies: ["GapbarCore"]),
    ]
)