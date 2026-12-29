// swift-tools-version: 5.9
// For editors and `swift build`. The app bundle is built with ./build.sh.
import PackageDescription

let package = Package(
    name: "AeroPanel",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "AeroPanel", path: "Sources/AeroPanel"),
        .testTarget(name: "AeroPanelTests", dependencies: ["AeroPanel"], path: "Tests/AeroPanelTests"),
    ]
)
