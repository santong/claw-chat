// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "AgentChat",
    platforms: [.iOS(.v17)],
    products: [
        .library(name: "AgentChat", targets: ["AgentChat"])
    ],
    dependencies: [],
    targets: [
        .target(
            name: "AgentChat",
            dependencies: [],
            path: "Sources"
        )
    ]
)
