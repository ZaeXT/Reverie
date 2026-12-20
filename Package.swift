// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Reverie",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "ReverieCore", targets: ["ReverieCore"]),
        .executable(name: "Reverie", targets: ["Reverie"])
    ],
    targets: [
        .target(
            name: "ReverieCore",
            path: "Sources/ReverieCore"
        ),
        .executableTarget(
            name: "Reverie",
            dependencies: ["ReverieCore"],
            path: "Sources/Reverie",
            exclude: ["Resources", "Shaders.metal"]
        ),
        .testTarget(
            name: "ReverieCoreTests",
            dependencies: ["ReverieCore"],
            path: "Tests/ReverieCoreTests"
        )
    ]
)
