// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SeismicMon",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "SeismicCore", targets: ["SeismicCore"]),
        .executable(name: "SeismicMon", targets: ["SeismicMon"])
    ],
    targets: [
        .target(
            name: "SeismicCore",
            path: "Sources/SeismicCore"
        ),
        .executableTarget(
            name: "SeismicMon",
            dependencies: ["SeismicCore"],
            path: "Sources/SeismicMon"
        ),
        .executableTarget(
            name: "SeismicVerify",
            dependencies: ["SeismicCore"],
            path: "Sources/SeismicVerify"
        ),
        .testTarget(
            name: "SeismicCoreTests",
            dependencies: ["SeismicCore"],
            path: "Tests/SeismicCoreTests"
        )
    ]
)
