// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Underduck",
    platforms: [.macOS("14.2")],
    targets: [
        .binaryTarget(name: "Sparkle", path: ".build/ud-sparkle/Sparkle.xcframework"),
        .target(name: "CRender", linkerSettings: [.linkedFramework("CoreAudio")]),
        .target(name: "MixerCore"),
        .target(name: "AudioEngine", dependencies: ["CRender", "MixerCore"]),
        .executableTarget(name: "ToneSource", dependencies: ["CRender"]),
        .executableTarget(name: "Underduck", dependencies: ["AudioEngine", "MixerCore", "CRender", "Sparkle"],
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]),
        .testTarget(name: "MixerCoreTests", dependencies: ["MixerCore", "CRender"]),
    ],
    swiftLanguageModes: [.v5]
)
