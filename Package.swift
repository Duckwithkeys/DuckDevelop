// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "DuckDevelop",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "DuckDevelop", targets: ["DuckDevelopApp"]),
    ],
    targets: [
        .binaryTarget(name: "DuckDevelopFFI", path: "build/DuckDevelopFFI.xcframework"),
        .target(name: "DuckDevelopBinding", dependencies: ["DuckDevelopFFI"]),
        .executableTarget(
            name: "DuckDevelopApp",
            dependencies: ["DuckDevelopBinding"],
            path: "Sources/DuckDevelopApp",
            resources: [
                .copy("Resources"),
            ],
            linkerSettings: [
                .linkedFramework("CoreML"),
                .linkedFramework("Metal"),
            ]
        ),
    ]
)
