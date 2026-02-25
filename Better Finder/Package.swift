// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "BetterFinder",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "BetterFinder", targets: ["BetterFinder"]),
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
                "Managers/SharedIndexMap 2.swift",
                "Views/MetalShell/MetalShellRenderer 2.swift",
                "Views/MetalShell/MetalShellView 2.swift"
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
                .linkedLibrary("sqlite3")
            ]
        ),
        .executableTarget(
            name: "BetterFinder",
            dependencies: ["BetterFinderCore"],
            path: "Sources/BetterFinder",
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
