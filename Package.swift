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
    ],
    targets: [
        .target(name: "TangibilityModel"),
        .target(name: "TangibilityEngine", dependencies: ["TangibilityModel"],
                swiftSettings: [.unsafeFlags(["-Xcc", "-msimd128"], .when(platforms: [.wasi]))]),
        .target(name: "TangibilityScene", dependencies: ["TangibilityModel"]),
        .executableTarget(name: "TangibilityWeb",
                          dependencies: ["TangibilityModel", "TangibilityEngine", "TangibilityScene"]),
        .executableTarget(name: "SceneDump", dependencies: ["TangibilityModel", "TangibilityScene"]),
        .executableTarget(name: "TangibilityBench",
                          dependencies: ["TangibilityModel", "TangibilityEngine"]),
        .testTarget(name: "TangibilityModelTests", dependencies: ["TangibilityModel"]),
        .testTarget(name: "TangibilityEngineTests",
                    dependencies: ["TangibilityModel", "TangibilityEngine"],
                    exclude: ["Fixtures"]),
        .testTarget(name: "TangibilityScenesTests", dependencies: ["TangibilityModel", "TangibilityScene"]),
    ]
)
