// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "pasteit",
    platforms: [.macOS(.v13)],
    products: [
        // The executable is copied into the app bundle as `pasteit` by scripts/build-app.sh.
        .executable(name: "PasteIt", targets: ["PasteIt"]),
        .library(name: "PasteItCore", targets: ["PasteItCore"]),
    ],
    targets: [
        // Objective-C, for the one system call that needs a newer SDK than macOS 13 has.
        .target(name: "PasteItBridge"),
        .target(name: "PasteItCore", dependencies: ["PasteItBridge"]),
        .executableTarget(name: "PasteIt", dependencies: ["PasteItCore"]),
        .testTarget(name: "PasteItTests", dependencies: ["PasteItCore"]),
    ],
    swiftLanguageModes: [.v5]
)
