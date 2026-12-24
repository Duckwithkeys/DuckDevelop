// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "DuckDevelop",
    platforms: [.macOS("27.0")],
    products: [
        .executable(name: "DuckDevelop", targets: ["DuckDevelopApp"]),
        .library(name: "DuckDevelopCore", targets: ["DuckDevelopCore"]),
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
            dependencies: ["DuckDevelopBinding", "DuckDevelopCore"],
            path: "Sources/DuckDevelopApp",
            resources: [
                .copy("Resources"),
            ],
            linkerSettings: [
                .linkedFramework("CoreML"),
                .linkedFramework("Metal"),
                .linkedFramework("MetalKit"),
            ]
        ),
        .testTarget(
            name: "DuckDevelopTests",
            dependencies: ["DuckDevelopCore", "DuckDevelopBinding"],
            path: "Tests/DuckDevelopTests",
            linkerSettings: [
                .linkedFramework("CoreML"),
                .linkedFramework("Metal"),
                .linkedFramework("MetalKit"),
            ]
        ),
    ]
)
