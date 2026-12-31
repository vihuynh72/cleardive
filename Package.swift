// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "ClearDive",
    platforms: [.macOS(.v26)],
    targets: [
        .target(name: "DiveCore"),
        .executableTarget(name: "ClearDive", dependencies: ["DiveCore"]),
        .testTarget(name: "DiveCoreTests", dependencies: ["DiveCore"]),
        .testTarget(name: "ClearDiveTests", dependencies: ["ClearDive", "DiveCore"]),
    ],
    swiftLanguageModes: [.v5]
)
