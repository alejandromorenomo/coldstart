// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "Coldstart",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "ColdstartCore", targets: ["ColdstartCore"]),
        .executable(name: "coldstart", targets: ["coldstart-cli"]),
        .executable(name: "ColdstartApp", targets: ["ColdstartApp"])
    ],
    targets: [
        .target(
            name: "ColdstartCore",
            path: "Sources/ColdstartCore"
        ),
        .executableTarget(
            name: "coldstart-cli",
            dependencies: ["ColdstartCore"],
            path: "Sources/coldstart-cli"
        ),
        .executableTarget(
            name: "ColdstartApp",
            dependencies: ["ColdstartCore"],
            path: "Sources/ColdstartApp"
        ),
        .testTarget(
            name: "ColdstartCoreTests",
            dependencies: ["ColdstartCore"],
            path: "Tests/ColdstartCoreTests"
        )
    ]
)
