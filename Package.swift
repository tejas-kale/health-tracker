// swift-tools-version: 6.4

import PackageDescription

let package = Package(
    name: "Rhythm",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [
        .library(name: "RhythmCore", targets: ["RhythmCore"]),
        .library(name: "RhythmInference", targets: ["RhythmInference"]),
        .library(name: "RhythmUI", targets: ["RhythmUI"]),
    ],
    dependencies: [
        .package(url: "https://github.com/pointfreeco/sqlite-data", from: "1.13.0"),
        .package(url: "https://github.com/groue/GRDB.swift", from: "7.12.0"),
        .package(url: "https://github.com/weichsel/ZIPFoundation.git", from: "0.9.21"),
        .package(url: "https://github.com/ml-explore/mlx-swift-lm", exact: "3.33.0"),
        .package(url: "https://github.com/ml-explore/mlx-swift", exact: "0.33.0"),
        .package(url: "https://github.com/huggingface/swift-huggingface.git", exact: "1.0.1"),
        .package(url: "https://github.com/huggingface/swift-transformers", exact: "1.4.0"),
    ],
    targets: [
        .target(
            name: "RhythmCore",
            dependencies: [
                .product(name: "SQLiteData", package: "sqlite-data"),
                .product(name: "GRDB", package: "GRDB.swift"),
                .product(name: "ZIPFoundation", package: "ZIPFoundation"),
            ],
            resources: [.process("Resources")]
        ),
        .target(
            name: "RhythmInference",
            dependencies: [
                "RhythmCore",
                .product(name: "MLX", package: "mlx-swift"),
                .product(name: "MLXLMCommon", package: "mlx-swift-lm"),
                .product(name: "MLXVLM", package: "mlx-swift-lm"),
                .product(name: "MLXGuidedGeneration", package: "mlx-swift-lm"),
                .product(name: "MLXHuggingFace", package: "mlx-swift-lm"),
                .product(name: "HuggingFace", package: "swift-huggingface"),
                .product(name: "Tokenizers", package: "swift-transformers"),
            ]
        ),
        .target(name: "RhythmUI", dependencies: ["RhythmCore", "RhythmInference"]),
        .testTarget(name: "RhythmCoreTests", dependencies: ["RhythmCore"]),
    ]
)
