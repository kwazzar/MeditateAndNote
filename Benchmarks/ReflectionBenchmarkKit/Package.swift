// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "ReflectionBenchmarkKit",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "ReflectionBenchmarkKit", targets: ["ReflectionBenchmarkKit"])
    ],
    dependencies: [
        .package(path: "../../Packages/MeditateAndNoteCore")
    ],
    targets: [
        .target(
            name: "ReflectionBenchmarkKit",
            dependencies: [.product(name: "MeditateAndNoteCore", package: "MeditateAndNoteCore")]
        ),
        .testTarget(
            name: "ReflectionBenchmarkKitTests",
            dependencies: ["ReflectionBenchmarkKit"]
        )
    ]
)
