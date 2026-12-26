// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "ClipDeck",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "ClipDeck", targets: ["ClipDeck"]),
        .library(name: "ClipDeckCore", targets: ["ClipDeckCore"]),
    ],
    targets: [
        .target(name: "ClipDeckCore"),
        .executableTarget(name: "ClipDeck", dependencies: ["ClipDeckCore"]),
        .testTarget(name: "ClipDeckTests", dependencies: ["ClipDeckCore"]),
    ],
    swiftLanguageModes: [.v5]
)
