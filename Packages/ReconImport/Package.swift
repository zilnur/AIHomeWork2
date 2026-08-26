// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ReconImport",
    platforms: [.iOS(.v18), .macOS(.v14)],
    products: [
        .library(name: "ReconImport", targets: ["ReconImport"])
    ],
    dependencies: [
        .package(path: "../ReconDomain")
    ],
    targets: [
        .target(
            name: "ReconImport",
            dependencies: [.product(name: "ReconDomain", package: "ReconDomain")]
        ),
        .testTarget(name: "ReconImportTests", dependencies: ["ReconImport"])
    ]
)
