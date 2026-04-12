// swift-tools-version: 5.9
import PackageDescription

// Future: Add MLX when local model is implemented
// .package(url: "https://github.com/ml-explore/mlx-swift", from: "0.1.0"),

let package = Package(
    name: "BetterFinder",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "BetterFinder", targets: ["BetterFinder"]),
        .executable(name: "BetterFinderBench", targets: ["BetterFinderBench"]),
        .executable(name: "BetterFinderKPICheck", targets: ["BetterFinderKPICheck"]),
        .executable(name: "BetterFinderIndexer", targets: ["BetterFinderIndexer"]),
        .executable(name: "BetterFinderIndexerCPP", targets: ["BetterFinderIndexerCPP"]),
        .library(name: "BetterFinderCore", targets: ["BetterFinderCore"])
    ],
    targets: [
        .target(
            name: "BetterFinderCore",
            path: "Sources/BetterFinderCore",
            exclude: [
                "App/AppIcon.png",
                "Views/Modern/Metal/Shaders.metal"
            ],
            sources: [
                "Models",
                "ViewControllers",
                "Views",
                "Views/Modern",
                "Views/Components",
                "Services",
                "App",
                "Utilities",
                "Design",
                "Managers"
            ],
            resources: [
                .process("App/AppIcon.png"),
                .process("Views/Modern/Metal/Shaders.metal")
            ],
            linkerSettings: [
                .linkedFramework("Quartz"),
                .linkedFramework("AVKit"),
                .linkedFramework("CoreMedia"),
                .linkedFramework("CoreServices"),
                .linkedFramework("QuickLookThumbnailing"),
                .linkedFramework("NetFS"),
                .linkedLibrary("sqlite3")
            ]
        ),
        .executableTarget(
            name: "BetterFinder",
            dependencies: ["BetterFinderCore"],
            path: "Sources/BetterFinder",
            exclude: [
                "Info.plist",
                "BetterFinder.entitlements"
            ],
            sources: ["main.swift"]
        ),
        .executableTarget(
            name: "BetterFinderBench",
            path: "Sources/BetterFinderBench",
            sources: ["main.swift"]
        ),
        .executableTarget(
            name: "BetterFinderKPICheck",
            path: "Sources/BetterFinderKPICheck",
            sources: ["main.swift"]
        ),
        .executableTarget(
            name: "BetterFinderIndexer",
            dependencies: ["BetterFinderCore"],
            path: "Sources/BetterFinderIndexer",
            sources: ["main.swift"]
        ),
        .executableTarget(
            name: "BetterFinderIndexerCPP",
            path: "Sources/BetterFinderIndexerCPP",
            sources: ["main.cpp"],
            cxxSettings: [
                .unsafeFlags(["-std=c++17"])
            ],
            linkerSettings: [
                .linkedLibrary("sqlite3")
            ]
        ),
        .testTarget(
            name: "BetterFinderTests",
            dependencies: ["BetterFinderCore"],
            path: "Tests/BetterFinderTests"
        )
    ]
)
