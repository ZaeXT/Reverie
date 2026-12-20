// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "PulseEdge",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "PulseEdgeCore", targets: ["PulseEdgeCore"]),
        .executable(name: "PulseEdge", targets: ["PulseEdge"])
    ],
    targets: [
        .target(
            name: "PulseEdgeCore",
            path: "Sources/PulseEdgeCore"
        ),
        .executableTarget(
            name: "PulseEdge",
            dependencies: ["PulseEdgeCore"],
            path: "Sources/PulseEdge",
            exclude: ["Resources", "Shaders.metal"]
        ),
        .testTarget(
            name: "PulseEdgeCoreTests",
            dependencies: ["PulseEdgeCore"],
            path: "Tests/PulseEdgeCoreTests"
        )
    ]
)
