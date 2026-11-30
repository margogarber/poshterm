// swift-tools-version: 5.9
// Лабораторна робота 9 — серверна частина PoshTerm: сервер сесій оболонок по TCP.
//
//   swift run poshterm-server                 # слухає 127.0.0.1:7878
//   swift run poshterm-server --port 7900     # інший порт
//   swift test                                # інтеграційні тести сервера
import PackageDescription

let package = Package(
    name: "poshterm-server",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "poshterm-server", targets: ["poshterm-server"]),
    ],
    dependencies: [
        .package(path: "../PoshTermShared"),
    ],
    targets: [
        // Уся логіка сервера — у бібліотеці, щоб її можна було тестувати.
        .target(name: "PoshTermServerCore",
                dependencies: [.product(name: "PoshTermShared", package: "PoshTermShared")],
                linkerSettings: [.linkedLibrary("sqlite3")]),
        .executableTarget(name: "poshterm-server", dependencies: ["PoshTermServerCore"]),
        .testTarget(name: "PoshTermServerTests",
                    dependencies: ["PoshTermServerCore",
                                   .product(name: "PoshTermShared", package: "PoshTermShared")]),
    ]
)
