// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Lucenfolio",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "Lucenfolio", path: "Sources/Lucenfolio"),
        .testTarget(name: "LucenfolioTests", dependencies: ["Lucenfolio"])
    ]
)
