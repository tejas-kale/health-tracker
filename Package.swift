// swift-tools-version: 6.4

import PackageDescription

let package = Package(
    name: "HealthTracker",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [
        .library(name: "HealthTrackerCore", targets: ["HealthTrackerCore"]),
        .library(name: "HealthTrackerUI", targets: ["HealthTrackerUI"]),
    ],
    dependencies: [
        .package(url: "https://github.com/pointfreeco/sqlite-data", from: "1.13.0"),
        .package(url: "https://github.com/groue/GRDB.swift", from: "7.12.0"),
    ],
    targets: [
        .target(
            name: "HealthTrackerCore",
            dependencies: [
                .product(name: "SQLiteData", package: "sqlite-data"),
                .product(name: "GRDB", package: "GRDB.swift"),
            ],
            resources: [.process("Resources")]
        ),
        .target(name: "HealthTrackerUI", dependencies: ["HealthTrackerCore"]),
        .testTarget(name: "HealthTrackerCoreTests", dependencies: ["HealthTrackerCore"]),
    ]
)
