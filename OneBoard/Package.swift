// swift-tools-version:6.2
// 语言模式保持 Swift 5，避免存量代码被迫做严格并发迁移。
import PackageDescription
import Foundation

// OpenSSL 仅为构建依赖；静态链接，安装包不依赖用户安装 Homebrew。
let architecture = ProcessInfo.processInfo.machineArchitecture
let opensslRoot = ProcessInfo.processInfo.environment["ONEBOARD_OPENSSL_ROOT"]
    ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent(".build-work/openssl-3.6.3-" + architecture).path

extension ProcessInfo {
    var machineArchitecture: String {
        #if arch(arm64)
        return "arm64"
        #else
        return "x86_64"
        #endif
    }
}

// 目录 README 只用于说明职责，不参与编译；按目录扫描，避免新增 README 时漏配。
func documentation(in roots: [String], skipping prefixes: [String] = []) -> [String] {
    let packageRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    var paths: [String] = []
    for root in roots {
        let directory = packageRoot.appendingPathComponent(root)
        guard let enumerator = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: nil) else { continue }
        for case let file as URL in enumerator where file.lastPathComponent == "README.md" {
            let relative = file.path.replacingOccurrences(of: packageRoot.path + "/", with: "")
            if prefixes.contains(where: { relative.hasPrefix($0) }) { continue }
            paths.append(relative)
        }
    }
    return paths.sorted()
}

let hostDocumentation = documentation(
    in: ["App", "Core", "Modules", "Shared"],
    skipping: [
        "Modules/AIModels/ProxyRuntime/",
        "Modules/NetworkCapture/Runtime/",
        "Modules/AppUninstaller/",
        "Modules/MouseScrolling/",
        "Modules/LocalIntelligence/Views/",
    ]
) + ["README.md"]
let testDocumentation = documentation(in: ["Tests"])
    .map { $0.hasPrefix("Tests/") ? String($0.dropFirst("Tests/".count)) : $0 }

// 拆分子表达式：清单以 Swift 6 编译，巨型字面量会导致 type-check 超时。
let packagePlatforms: [SupportedPlatform] = [.macOS("15.0")]

let packageDependencies: [Package.Dependency] = [
    .package(url: "https://github.com/6tail/lunar-swift.git", revision: "a7ec0e9b29f84a5d98b09b9ffd31145f17470d56"),
    .package(url: "https://github.com/groue/GRDB.swift", from: "6.29.0"),
    .package(url: "https://github.com/sindresorhus/KeyboardShortcuts", from: "2.0.0"),
    .package(url: "https://github.com/sindresorhus/LaunchAtLogin", from: "4.0.0"),
    // MLX：Apple 官方 M 芯片推理框架，屏幕时光机本地语义嵌入与本地生成用。≥0.32.3 含旧系统启动崩溃修复。
    .package(url: "https://github.com/ml-explore/mlx-swift.git", from: "0.32.3"),
    .package(url: "https://github.com/ml-explore/mlx-swift-lm.git", from: "3.33.0"),
    .package(url: "https://github.com/huggingface/swift-transformers.git", from: "1.1.0"),
]

let cryptoBridgeTarget = Target.target(
    name: "CryptoBridge",
    path: "CryptoBridge",
    exclude: ["README.md"],
    publicHeadersPath: "include",
    cSettings: [.unsafeFlags(["-I" + opensslRoot + "/include"])],
    linkerSettings: [.unsafeFlags([opensslRoot + "/lib/libcrypto.a"])]
)

let appExecutableTarget = Target.executableTarget(
    name: "OneBoard",
    dependencies: ["OneBoardKit"],
    path: ".",
    exclude: ["README.md", "App_minimal/README.md", "Tests", "App", "Core", "Modules", "Shared", "FinderSync", "FolderPreviewExtension", "Widgets", "Resources", "CryptoBridge"],
    sources: ["App_minimal"]
)

let strictConcurrencySettings: [SwiftSetting] = [.enableUpcomingFeature("StrictConcurrency")]

let coreTarget = Target.target(
    name: "OneBoardCore",
    path: "Core",
    exclude: [
        "README.md",
        "Database",
        "Theme",
        "OneBoardCoreExports.swift",
        "Localization/README.md",
        "Extensions/README.md",
        "Utilities/README.md",
        "Plugins/README.md",
    ],
    sources: ["Localization", "Extensions", "Utilities", "Plugins"],
    swiftSettings: strictConcurrencySettings,
    linkerSettings: [
        .linkedFramework("LocalAuthentication"),
        .linkedFramework("QuickLookThumbnailing"),
    ]
)

let persistenceTarget = Target.target(
    name: "OneBoardPersistence",
    dependencies: [
        "OneBoardCore",
        .product(name: "GRDB", package: "GRDB.swift"),
    ],
    path: "Core/Database",
    exclude: ["README.md", "Migrations/README.md"],
    swiftSettings: strictConcurrencySettings
)

let designSystemTarget = Target.target(
    name: "OneBoardDesignSystem",
    dependencies: ["OneBoardCore"],
    path: "Core/Theme",
    exclude: ["README.md"],
    swiftSettings: strictConcurrencySettings
)

let textToolsTarget = Target.target(
    name: "OneBoardTextTools",
    dependencies: [
        "OneBoardCore",
        "OneBoardPersistence",
        "OneBoardDesignSystem",
        "CryptoBridge",
        .product(name: "GRDB", package: "GRDB.swift"),
    ],
    path: "Modules/TextTools",
    exclude: [
        "README.md",
        "Models/README.md",
        "Services/README.md",
        "ViewModels/README.md",
        "Views/README.md",
    ],
    swiftSettings: strictConcurrencySettings
)

let networkCaptureTarget = Target.target(
    name: "OneBoardNetworkCapture",
    dependencies: [
        "OneBoardCore",
        "OneBoardPersistence",
        "OneBoardDesignSystem",
        "OneBoardTextTools",
        .product(name: "GRDB", package: "GRDB.swift"),
    ],
    path: "Modules/NetworkCapture",
    exclude: [
        "README.md",
        "Models/README.md",
        "Services/README.md",
        "ViewModels/README.md",
        "Views/README.md",
        "Runtime",
    ],
    swiftSettings: strictConcurrencySettings
)

let localIntelligenceTarget = Target.target(
    name: "OneBoardLocalIntelligence",
    dependencies: [
        "OneBoardCore",
        "OneBoardDesignSystem",
        "OneBoardTextTools",
        .product(name: "MLX", package: "mlx-swift"),
        .product(name: "MLXNN", package: "mlx-swift"),
        .product(name: "MLXLLM", package: "mlx-swift-lm"),
        .product(name: "MLXLMCommon", package: "mlx-swift-lm"),
        .product(name: "MLXHuggingFace", package: "mlx-swift-lm"),
        .product(name: "Tokenizers", package: "swift-transformers"),
    ],
    path: "Modules/LocalIntelligence",
    exclude: [
        "README.md",
        "Services/README.md",
        "Services/IdleIntelligenceScheduler.swift",
        "Views/README.md",
    ],
    sources: [
        "Services/LocalModelManager.swift",
        "Services/LocalMLXLLMRunner.swift",
        "Services/IntelligenceBackendRouter.swift",
        "Services/LocalIntelligenceHostBridge.swift",
        "Services/ScreenMemoryBERTEncoder.swift",
        "Services/ScreenMemoryWordPieceTokenizer.swift",
        "Services/ScreenMemorySemanticEmbedder.swift",
        "Views/LocalIntelligenceSettingsView.swift",
        "Views/LocalPickerSheets.swift",
    ],
    swiftSettings: strictConcurrencySettings
)

let appUninstallerTarget = Target.target(
    name: "OneBoardAppUninstaller",
    dependencies: [
        "OneBoardCore",
        "OneBoardDesignSystem",
        // 残留扫描需读取第三方 App 自带 SQLite 数据库。
        .product(name: "GRDB", package: "GRDB.swift"),
    ],
    path: "Modules/AppUninstaller",
    exclude: ["README.md"],
    swiftSettings: strictConcurrencySettings
)

let mouseScrollingTarget = Target.target(
    name: "OneBoardMouseScrolling",
    dependencies: [
        "OneBoardCore",
        "OneBoardDesignSystem",
    ],
    path: "Modules/MouseScrolling",
    exclude: ["README.md"]
)

let kitDependencies: [Target.Dependency] = [
    "OneBoardCore",
    "OneBoardPersistence",
    "OneBoardDesignSystem",
    "OneBoardTextTools",
    "OneBoardNetworkCapture",
    "OneBoardLocalIntelligence",
    "OneBoardAppUninstaller",
    "OneBoardMouseScrolling",
    "CryptoBridge",
    .product(name: "LunarSwift", package: "lunar-swift"),
    .product(name: "GRDB", package: "GRDB.swift"),
    .product(name: "KeyboardShortcuts", package: "KeyboardShortcuts"),
    .product(name: "LaunchAtLogin", package: "LaunchAtLogin"),
]

let kitLinkerSettings: [LinkerSetting] = [
    .linkedFramework("LocalAuthentication"),
    .linkedFramework("Security"),
    .linkedFramework("CloudKit"),
    .linkedFramework("EventKit"),
    .linkedFramework("ScreenCaptureKit"),
    .linkedFramework("AVFoundation"),
    .linkedFramework("AVKit"),
    .linkedFramework("CoreMedia"),
    .linkedFramework("QuickLookUI"),
    .linkedFramework("WidgetKit"),
    .linkedFramework("WebKit"),
]

// 菜单栏引擎由独立 Xcode 工程构建，避免 SwiftPM 重复编译上游入口及服务。
let kitTarget = Target.target(
    name: "OneBoardKit",
    dependencies: kitDependencies,
    path: ".",
    exclude: ["Tests", "App_minimal", "FinderSync", "FolderPreviewExtension", "Widgets", "Resources", "CryptoBridge", "Core/Localization", "Core/Extensions", "Core/Utilities", "Core/Plugins", "Core/Database", "Core/Theme", "Modules/TextTools", "Modules/NetworkCapture", "Modules/AppUninstaller", "Modules/MouseScrolling", "Modules/LocalIntelligence/Services/LocalModelManager.swift", "Modules/LocalIntelligence/Services/LocalMLXLLMRunner.swift", "Modules/LocalIntelligence/Services/IntelligenceBackendRouter.swift", "Modules/LocalIntelligence/Services/LocalIntelligenceHostBridge.swift", "Modules/LocalIntelligence/Services/ScreenMemoryBERTEncoder.swift", "Modules/LocalIntelligence/Services/ScreenMemoryWordPieceTokenizer.swift", "Modules/LocalIntelligence/Services/ScreenMemorySemanticEmbedder.swift", "Modules/LocalIntelligence/Views", "Modules/AIModels/ProxyRuntime", "Modules/NetworkCapture/Runtime"] + hostDocumentation,
    sources: ["App", "Core", "Modules", "Shared"],
    linkerSettings: kitLinkerSettings
)

let testsTarget = Target.testTarget(
    name: "OneBoardTests",
    dependencies: ["OneBoardKit", "OneBoardCore", "OneBoardPersistence", "OneBoardDesignSystem", "OneBoardTextTools", "OneBoardNetworkCapture", "OneBoardLocalIntelligence", "OneBoardAppUninstaller", "OneBoardMouseScrolling"],
    path: "Tests",
    exclude: testDocumentation
)

let packageTargets: [Target] = [cryptoBridgeTarget, appExecutableTarget, coreTarget, persistenceTarget, designSystemTarget, textToolsTarget, networkCaptureTarget, localIntelligenceTarget, appUninstallerTarget, mouseScrollingTarget, kitTarget, testsTarget]

let package = Package(
    name: "OneBoard",
    platforms: packagePlatforms,
    dependencies: packageDependencies,
    targets: packageTargets,
    swiftLanguageModes: [.v5]
)
