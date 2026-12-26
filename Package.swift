// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "LightTab",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(
            name: "LightTab",
            path: "Sources/LightTab"
        )
    ]
)
