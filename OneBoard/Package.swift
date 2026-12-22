// swift-tools-version:6.2
// 语言模式保持 Swift 5，避免存量代码被迫做严格并发迁移。
import PackageDescription
import Foundation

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
    in: ["App", "Core", "Modules", "Shared"]
) + ["README.md"]
let testDocumentation = documentation(in: ["Tests"])
    .map { $0.hasPrefix("Tests/") ? String($0.dropFirst("Tests/".count)) : $0 }

// 拆分子表达式：清单以 Swift 6 编译，巨型字面量会导致 type-check 超时。
let packagePlatforms: [SupportedPlatform] = [.macOS("15.0")]

let packageDependencies: [Package.Dependency] = [
    .package(url: "https://github.com/groue/GRDB.swift", from: "6.29.0"),
    .package(url: "https://github.com/sindresorhus/KeyboardShortcuts", from: "2.0.0"),
    .package(url: "https://github.com/sindresorhus/LaunchAtLogin", from: "4.0.0"),
]

let appExecutableTarget = Target.executableTarget(
    name: "OneBoard",
    dependencies: ["OneBoardKit"],
    path: ".",
    exclude: ["README.md", "App_minimal/README.md", "MCP", "MCPTransport", "Tests", "App", "Core", "Modules", "Shared", "FinderSync", "FolderPreviewExtension", "Widgets", "Resources"],
    sources: ["App_minimal"]
)

let strictConcurrencySettings: [SwiftSetting] = [.enableUpcomingFeature("StrictConcurrency")]

let transportTarget = Target.target(
    name: "OneBoardMCPTransport", path: "MCPTransport", exclude: ["README.md"],
    swiftSettings: strictConcurrencySettings, linkerSettings: [.linkedFramework("Security")]
)
let mcpTarget = Target.executableTarget(
    name: "OneBoardMCP", dependencies: ["OneBoardMCPTransport"], path: "MCP",
    exclude: ["README.md"], swiftSettings: strictConcurrencySettings
)

let coreTarget = Target.target(
    name: "OneBoardCore",
    dependencies: ["OneBoardMCPTransport"],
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
        "NativeBridge/README.md",
        "Automation/README.md",
        "Resources/README.md",
    ],
    sources: ["Localization", "Extensions", "Utilities", "Plugins", "NativeBridge", "Automation", "Resources"],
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

let kitDependencies: [Target.Dependency] = [
    "OneBoardCore",
    "OneBoardPersistence",
    "OneBoardDesignSystem",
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
    exclude: ["Tests", "App_minimal", "MCP", "MCPTransport", "FinderSync", "FolderPreviewExtension", "Widgets", "Resources", "Core/Localization", "Core/Extensions", "Core/Utilities", "Core/Plugins", "Core/Automation", "Core/NativeBridge", "Core/Resources", "Core/Database", "Core/Theme"] + hostDocumentation,
    sources: ["App", "Core", "Modules", "Shared"],
    linkerSettings: kitLinkerSettings
)

let testsTarget = Target.testTarget(
    name: "OneBoardTests",
    dependencies: ["OneBoardKit", "OneBoardCore", "OneBoardPersistence", "OneBoardDesignSystem", "OneBoardMCPTransport"],
    path: "Tests",
    exclude: testDocumentation
)

let packageTargets: [Target] = [appExecutableTarget, transportTarget, mcpTarget, coreTarget, persistenceTarget, designSystemTarget, kitTarget, testsTarget]

let package = Package(
    name: "OneBoard",
    platforms: packagePlatforms,
    dependencies: packageDependencies,
    targets: packageTargets,
    swiftLanguageModes: [.v5]
)
