// swift-tools-version:6.2
import PackageDescription

// Shared Swift code for the iPhone app and the Chrome (WebAssembly) build.
// Shared targets use only the standard library and FoundationEssentials.
let package = Package(
    name: "Tangibility",
    platforms: [.iOS(.v26), .macOS(.v26)],
    products: [
        .library(name: "TangibilityModel", targets: ["TangibilityModel"]),
        .library(name: "TangibilityEngine", targets: ["TangibilityEngine"]),
        .library(name: "TangibilityScene", targets: ["TangibilityScene"]),
        .library(name: "TangibilityStudio", targets: ["TangibilityStudio"]),
    ],
    targets: [
        .target(name: "TangibilityModel"),
        .target(name: "TangibilityEngine", dependencies: ["TangibilityModel"],
                swiftSettings: [.unsafeFlags(["-Xcc", "-msimd128"], .when(platforms: [.wasi]))]),
        .target(name: "TangibilityScene", dependencies: ["TangibilityModel"]),
        .target(name: "TangibilityStudio",
                dependencies: ["TangibilityModel", "TangibilityEngine", "TangibilityScene"]),
        .executableTarget(name: "TangibilityWeb",
                          dependencies: ["TangibilityModel", "TangibilityStudio"],
                          linkerSettings: [.unsafeFlags(["-Xclang-linker", "-mexec-model=reactor"],
                                                        .when(platforms: [.wasi]))]),
        .executableTarget(name: "SceneDump", dependencies: ["TangibilityModel", "TangibilityScene"]),
        .executableTarget(name: "TangibilityBench",
                          dependencies: ["TangibilityModel", "TangibilityEngine"]),
        .testTarget(name: "TangibilityModelTests", dependencies: ["TangibilityModel"]),
        .testTarget(name: "TangibilityEngineTests",
                    dependencies: ["TangibilityModel", "TangibilityEngine"],
                    exclude: ["Fixtures"]),
        .testTarget(name: "TangibilityStudioTests", dependencies: ["TangibilityModel", "TangibilityStudio"]),
        .testTarget(name: "TangibilityScenesTests", dependencies: ["TangibilityModel", "TangibilityScene"]),
    ]
)
