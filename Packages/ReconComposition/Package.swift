// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ReconComposition",
    platforms: [.iOS(.v18), .macOS(.v14)],
    products: [
        .library(name: "ReconComposition", targets: ["ReconComposition"])
    ],
    dependencies: [
        .package(path: "../ReconDomain"),
        .package(path: "../ReconImport"),
        .package(path: "../ReconFeatures"),
    ],
    targets: [
        .target(
            name: "ReconComposition",
            dependencies: [
                .product(name: "ReconDomain", package: "ReconDomain"),
                .product(name: "ReconImport", package: "ReconImport"),
                .product(name: "ReconFeatures", package: "ReconFeatures"),
            ]
        ),
        .testTarget(name: "ReconCompositionTests", dependencies: ["ReconComposition"])
    ]
)
