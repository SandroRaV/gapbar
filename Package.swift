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
        .executable(name: "GapbarHideLab", targets: ["GapbarHideLab"]),
    ],
    dependencies: [
        // Sparkle 2: update framework for the app. Binary-target package
        // (prebuilt xcframework); App/make-app.sh embeds Sparkle.framework
        // into the bundle and adds the @rpath entry at link time.
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.10.1"),
    ],
    targets: [
        .target(name: "GapbarCore"),
        .executableTarget(name: "GapbarCLI", dependencies: ["GapbarCore"]),
        // Menu bar agent. SPM executable + App/make-app.sh bundle script
        // (Info.plist with LSUIElement, ad-hoc signing) for M1; the real
        // Xcode app target for archiving/notarization lands in M2.
        .executableTarget(
            name: "GapbarApp",
            dependencies: ["GapbarCore", "Sparkle"],
            // Bundled app layout: Sparkle.framework lives in
            // Contents/Frameworks next to the executable.
            linkerSettings: [
                .unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"]),
            ]
        ),
        // M3/v2 spike: overflow-pusher hiding prototype (public API only),
        // gated by GapbarCore's HidingCapability (macOS 26+, arm64). Standalone
        // executable — not bundled into Gapbar.app until the spike validates.
        .executableTarget(name: "GapbarHideLab", dependencies: ["GapbarCore"]),
        .testTarget(name: "GapbarCoreTests", dependencies: ["GapbarCore"]),
    ]
)