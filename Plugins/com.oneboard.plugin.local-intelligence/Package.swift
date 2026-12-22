// swift-tools-version:6.2
import PackageDescription

let package = Package(
    name: "LocalIntelligence",
    platforms: [.macOS("15.0")],
    products: [
        .library(name: "LocalIntelligence", type: .dynamic, targets: ["LocalIntelligence"]),
    ],
    dependencies: [
        .package(url: "https://github.com/groue/GRDB.swift", from: "6.29.0"),
        .package(url: "https://github.com/ml-explore/mlx-swift.git", from: "0.32.3"),
        .package(url: "https://github.com/ml-explore/mlx-swift-lm.git", from: "3.33.0"),
        .package(url: "https://github.com/huggingface/swift-transformers.git", from: "1.1.0"),
    ],
    targets: [
        .target(
            name: "LocalIntelligence",
            dependencies: [
                .product(name: "GRDB", package: "GRDB.swift"),
                .product(name: "MLX", package: "mlx-swift"),
                .product(name: "MLXNN", package: "mlx-swift"),
                .product(name: "MLXLLM", package: "mlx-swift-lm"),
                .product(name: "MLXLMCommon", package: "mlx-swift-lm"),
                .product(name: "MLXHuggingFace", package: "mlx-swift-lm"),
                .product(name: "Tokenizers", package: "swift-transformers"),
            ],
            path: "Sources/LocalIntelligence",
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [
                .linkedLibrary("sqlite3"),
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("Vision"),
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("PDFKit"),
                .linkedFramework("NaturalLanguage"),
                .linkedFramework("IOKit"),
            ]
        ),
        .testTarget(
            name: "LocalIntelligenceTests",
            dependencies: ["LocalIntelligence"],
            path: "Tests/LocalIntelligenceTests",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
