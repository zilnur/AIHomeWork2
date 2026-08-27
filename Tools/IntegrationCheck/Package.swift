// swift-tools-version: 6.0
import PackageDescription

// Сквозная проверка: настоящие файлы фикстур → ReconImport → ReconDomain.
// Существует только после слияния веток: до него два пакета живут порознь.
let package = Package(
    name: "IntegrationCheck",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(path: "../../Packages/ReconDomain"),
        .package(path: "../../Packages/ReconImport"),
    ],
    targets: [
        .executableTarget(name: "IntegrationCheck", dependencies: [
            .product(name: "ReconDomain", package: "ReconDomain"),
            .product(name: "ReconImport", package: "ReconImport"),
        ])
    ]
)
