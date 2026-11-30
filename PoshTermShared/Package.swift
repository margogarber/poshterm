// swift-tools-version: 5.9
// Лабораторна робота 9 — спільна частина (middleware) клієнт-серверної архітектури PoshTerm.
// Її підключають обидві сторони: застосунок PoshTerm.app (клієнт) і консольний poshterm-server.
import PackageDescription

let package = Package(
    name: "PoshTermShared",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "PoshTermShared", targets: ["PoshTermShared"]),
    ],
    targets: [
        .target(name: "PoshTermShared"),
        .testTarget(name: "PoshTermSharedTests", dependencies: ["PoshTermShared"]),
    ]
)
