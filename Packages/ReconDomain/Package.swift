// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ReconDomain",
    platforms: [.iOS(.v18), .macOS(.v14)],
    products: [
        .library(name: "ReconDomain", targets: ["ReconDomain"])
    ],
    targets: [
        .target(name: "ReconDomain"),
        .testTarget(name: "ReconDomainTests", dependencies: ["ReconDomain"])
    ]
)
