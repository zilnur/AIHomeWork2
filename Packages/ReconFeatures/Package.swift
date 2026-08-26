// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ReconFeatures",
    platforms: [.iOS(.v18), .macOS(.v14)],
    products: [
        .library(name: "ReconFeatures", targets: ["ReconFeatures"])
    ],
    dependencies: [
        .package(path: "../ReconDomain")
    ],
    targets: [
        .target(
            name: "ReconFeatures",
            dependencies: [.product(name: "ReconDomain", package: "ReconDomain")]
        ),
        .testTarget(
            name: "ReconFeaturesTests",
            dependencies: ["ReconFeatures"]
        )
    ]
)
