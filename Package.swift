// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Lucenfolio",
    defaultLocalization: "en",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "Lucenfolio",
            path: "Sources/Lucenfolio",
            resources: [.process("Resources")]
        ),
        .testTarget(name: "LucenfolioTests", dependencies: ["Lucenfolio"])
    ]
)
