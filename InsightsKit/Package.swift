// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "InsightsKit",
    platforms: [
        .macOS(.v13),
        .iOS(.v17)
    ],
    products: [
        .library(name: "InsightsKit", targets: ["InsightsKit"])
    ],
    targets: [
        .target(name: "InsightsKit"),
        .testTarget(name: "InsightsKitTests", dependencies: ["InsightsKit"])
    ]
)
