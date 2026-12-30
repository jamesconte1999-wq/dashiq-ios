// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "DashCore",
    platforms: [.iOS("26.0"), .macOS("15.0")],
    products: [
        .library(name: "DashCore", targets: ["DashCore"]),
        .library(name: "DashVision", targets: ["DashVision"]),
    ],
    targets: [
        .target(name: "DashCore", resources: [.copy("Resources/graph.bin"), .copy("Resources/merchants.tsv"), .copy("Resources/suburbs.tsv")]),
        .target(name: "DashVision", dependencies: ["DashCore"]),
        .testTarget(name: "DashCoreTests", dependencies: ["DashCore"], resources: [.copy("Fixtures")]),
        .testTarget(name: "DashVisionTests", dependencies: ["DashVision", "DashCore"], resources: [.copy("Fixtures")]),
    ]
)
