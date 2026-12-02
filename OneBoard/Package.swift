// swift-tools-version:5.9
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
        "Modules/MenuBarOrganizer/Engine/",
        "Modules/AIModels/ProxyRuntime/",
        "Modules/NetworkCapture/Runtime/",
    ]
) + ["README.md"]
let testDocumentation = documentation(in: ["Tests"])
    .map { $0.hasPrefix("Tests/") ? String($0.dropFirst("Tests/".count)) : $0 }

let package = Package(
    name: "OneBoard",
    platforms: [
        .macOS("15.0")
    ],
    dependencies: [
        .package(url: "https://github.com/6tail/lunar-swift.git", revision: "a7ec0e9b29f84a5d98b09b9ffd31145f17470d56"),
        .package(url: "https://github.com/groue/GRDB.swift", from: "6.29.0"),
        .package(url: "https://github.com/sindresorhus/KeyboardShortcuts", from: "2.0.0"),
        .package(url: "https://github.com/sindresorhus/LaunchAtLogin", from: "4.0.0"),
    ],
    targets: [
        .target(name: "CryptoBridge", path: "CryptoBridge", exclude: ["README.md"], publicHeadersPath: "include",
                cSettings: [.unsafeFlags(["-I" + opensslRoot + "/include"])],
                linkerSettings: [.unsafeFlags([opensslRoot + "/lib/libcrypto.a"])]),
        .executableTarget(
            name: "OneBoard",
            dependencies: ["OneBoardKit"],
            path: ".",
            exclude: ["README.md", "App_minimal/README.md", "Tests", "App", "Core", "Modules", "Shared", "FinderSync", "FolderPreviewExtension", "Widgets", "Resources", "CryptoBridge"],
            sources: ["App_minimal"]
        ),
        .target(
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
            ],
            sources: ["Localization", "Extensions", "Utilities"],
            linkerSettings: [
                .linkedFramework("LocalAuthentication"),
                .linkedFramework("QuickLookThumbnailing"),
            ]
        ),
        .target(
            name: "OneBoardKit",
            dependencies: [
                "OneBoardCore",
                "CryptoBridge",
                .product(name: "LunarSwift", package: "lunar-swift"),
                .product(name: "GRDB", package: "GRDB.swift"),
                .product(name: "KeyboardShortcuts", package: "KeyboardShortcuts"),
                .product(name: "LaunchAtLogin", package: "LaunchAtLogin"),
            ],
            path: ".",
            // 菜单栏引擎由独立 Xcode 工程构建，避免 SwiftPM 重复编译上游入口及服务。
            exclude: ["Tests", "App_minimal", "FinderSync", "FolderPreviewExtension", "Widgets", "Resources", "CryptoBridge", "Core/Localization", "Core/Extensions", "Core/Utilities", "Modules/MenuBarOrganizer/Engine", "Modules/AIModels/ProxyRuntime", "Modules/NetworkCapture/Runtime"] + hostDocumentation,
            sources: ["App", "Core", "Modules", "Shared"],
            linkerSettings: [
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
            ]
        ),
        .testTarget(
            name: "OneBoardTests",
            dependencies: ["OneBoardKit", "OneBoardCore"],
            path: "Tests",
            exclude: testDocumentation
        )
    ]
)
