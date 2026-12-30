// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Underduck",
    platforms: [.macOS("14.2")],
    targets: [
        .target(name: "CRender", linkerSettings: [.linkedFramework("CoreAudio")]),
        .target(name: "MixerCore"),
        .target(name: "AudioEngine", dependencies: ["CRender", "MixerCore"]),
        .executableTarget(name: "ToneSource", dependencies: ["CRender"]),
        .executableTarget(name: "Underduck", dependencies: ["AudioEngine", "MixerCore", "CRender"]),
        .testTarget(name: "MixerCoreTests", dependencies: ["MixerCore", "CRender"]),
    ],
    swiftLanguageModes: [.v5]
)
