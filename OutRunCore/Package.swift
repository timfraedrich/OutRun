// swift-tools-version: 6.2
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "OutRunCore",
    defaultLocalization: "en",
    platforms: [.iOS(.v18)],
    products: [
        .library(name: "OutRunCore", targets: ["OutRunCore"]),
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-nio", from: "2.84.0"),
        .package(url: "https://github.com/pointfreeco/swift-perception", from: "2.0.6"),
        .package(url: "https://github.com/hyperoslo/Cache", from: "7.4.0"),
        .package(url: "https://github.com/apple/swift-async-algorithms", from: "1.1.1"),
        .package(url: "https://github.com/groue/Semaphore", from: "0.1.0"),
        .package(url: "https://github.com/timfraedrich/TFSpeechSynthesizer", from: "1.0.0"),
        .package(url: "https://github.com/weichsel/ZIPFoundation", from: "0.9.20"),
    ],
    targets: [
        .target(
            name: "OutRunCore",
            dependencies: [
                .product(name: "NIOCore", package: "swift-nio"),
                .product(name: "Perception", package: "swift-perception"),
                .product(name: "Cache", package: "Cache"),
                .product(name: "AsyncAlgorithms", package: "swift-async-algorithms"),
                .product(name: "Semaphore", package: "Semaphore"),
                .product(name: "TFSpeechSynthesizer", package: "TFSpeechSynthesizer"),
                .product(name: "ZIPFoundation", package: "ZIPFoundation"),
            ],
        ),
        .testTarget(
            name: "OutRunCoreTests",
            dependencies: ["OutRunCore"],
            resources: [.process("ExampleData")]
        ),
    ]
)
