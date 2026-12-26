// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "LightTab",
    defaultLocalization: "en",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(
            name: "LightTab",
            path: "Sources/LightTab",
            resources: [.process("Localization")]
        )
    ]
)
