// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "TVBoxKit",
    platforms: [
        .iOS(.v17),
        .macOS(.v14)
    ],
    products: [
        .library(name: "TVBoxCore", targets: ["TVBoxCore"]),
        .library(name: "TVBoxUI", targets: ["TVBoxUI"])
    ],
    targets: [
        .target(
            name: "TVBoxCore",
            resources: [.copy("Resources/drpy-runtime.js")]
        ),
        .target(
            name: "TVBoxUI",
            dependencies: ["TVBoxCore"]
        ),
        .executableTarget(
            name: "TVBoxCheck",
            dependencies: ["TVBoxCore"],
            path: "Checks"
        ),
        .testTarget(
            name: "TVBoxCoreTests",
            dependencies: ["TVBoxCore"],
            resources: [.copy("Fixtures")]
        )
    ]
)
