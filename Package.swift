// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "DuckDevelop",
    platforms: [.macOS("27.0")],
    products: [
        .executable(name: "DuckDevelop", targets: ["DuckDevelopApp"]),
        .library(name: "DuckDevelopCore", targets: ["DuckDevelopCore"]),
    ],
    dependencies: [
        .package(url: "https://github.com/xocialize/mlx-birefnet-swift", from: "0.4.3"),
        .package(url: "https://github.com/ml-explore/mlx-swift.git", from: "0.31.3"),
    ],
    targets: [
        .binaryTarget(name: "DuckDevelopFFI", path: "build/DuckDevelopFFI.xcframework"),
        .target(name: "DuckDevelopBinding", dependencies: ["DuckDevelopFFI"]),
        .target(
            name: "DuckDevelopCore",
            path: "Sources/DuckDevelopCore"
        ),
        .executableTarget(
            name: "DuckDevelopApp",
            dependencies: [
                "DuckDevelopBinding",
                "DuckDevelopCore",
                .product(name: "BiRefNet", package: "mlx-birefnet-swift"),
                .product(name: "MLX", package: "mlx-swift"),
            ],
            path: "Sources/DuckDevelopApp",
            resources: [
                .copy("Resources"),
            ],
            linkerSettings: [
                .linkedFramework("CoreAI"),
                .linkedFramework("CoreML"),
                .linkedFramework("Metal"),
                .linkedFramework("MetalKit"),
                .linkedFramework("Vision"),
            ]
        ),
        .testTarget(
            name: "DuckDevelopTests",
            dependencies: ["DuckDevelopCore", "DuckDevelopBinding"],
            path: "Tests/DuckDevelopTests",
            linkerSettings: [
                .linkedFramework("CoreAI"),
                .linkedFramework("CoreML"),
                .linkedFramework("Metal"),
                .linkedFramework("MetalKit"),
                .linkedFramework("Vision"),
            ]
        ),
    ]
)
