// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "ClearDive",
    platforms: [.macOS(.v26)],
    dependencies: [
        // No traits: only speech recognition and voice detection are linked.
        .package(url: "https://github.com/FluidInference/FluidAudio.git", exact: "0.18.8", traits: ["TTS", "NemoTextProcessing"]),
    ],
    targets: [
        .target(name: "DiveCore"),
        .executableTarget(name: "ClearDive", dependencies: [
            "DiveCore", .product(name: "FluidAudio", package: "FluidAudio"),
        ], resources: [.copy("TurnJudge.mlmodelc")]),
        .testTarget(name: "DiveCoreTests", dependencies: ["DiveCore"]),
        .testTarget(name: "ClearDiveTests", dependencies: ["ClearDive", "DiveCore"]),
    ],
    swiftLanguageModes: [.v5]
)
