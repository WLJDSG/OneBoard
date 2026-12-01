import AppKit
import Foundation

/// 已安装的本机应用索引条目。
struct InstalledAppEntry: Identifiable, Equatable, Sendable {
    var id: String { bundleID }
    let bundleID: String
    let appURL: URL
    let localizedName: String
    let englishName: String
    let isUtility: Bool
    let searchEntry: SearchIndexEntry
    let englishSearchEntry: SearchIndexEntry

    init(
        bundleID: String,
        appURL: URL,
        localizedName: String,
        englishName: String,
        isUtility: Bool,
        searchEntry: SearchIndexEntry,
        englishSearchEntry: SearchIndexEntry? = nil
    ) {
        self.bundleID = bundleID
        self.appURL = appURL
        self.localizedName = localizedName
        self.englishName = englishName
        self.isUtility = isUtility
        self.searchEntry = searchEntry
        self.englishSearchEntry = englishSearchEntry ?? SearchIndexEntry(text: englishName)
    }
}

/// 启动台文件夹。
struct LaunchpadFolder: Codable, Equatable, Identifiable, Sendable {
    var id: UUID
    var name: String
    var appBundleIDs: [String]

    init(id: UUID = UUID(), name: String, appBundleIDs: [String]) {
        self.id = id
        self.name = name
        self.appBundleIDs = appBundleIDs
    }
}

/// 启动台网格项（单个应用或文件夹）。
enum LaunchpadItem: Codable, Equatable, Identifiable, Sendable {
    case app(bundleID: String)
    case folder(LaunchpadFolder)

    var id: String {
        switch self {
        case .app(let bundleID): return "app:\(bundleID)"
        case .folder(let folder): return "folder:\(folder.id.uuidString)"
        }
    }
}

/// 启动台持久化布局与网格配置。
struct LaunchpadLayoutState: Codable, Equatable, Sendable {
    static let defaultColumns = 7
    static let defaultRows = 5
    static let columnsRange = 5...10
    static let rowsRange = 4...7

    var pages: [[LaunchpadItem]]
    var hiddenBundleIDs: Set<String>
    var columns: Int
    var rows: Int

    var itemsPerPage: Int {
        max(1, clampedColumns * clampedRows)
    }

    var clampedColumns: Int {
        min(Self.columnsRange.upperBound, max(Self.columnsRange.lowerBound, columns))
    }

    var clampedRows: Int {
        min(Self.rowsRange.upperBound, max(Self.rowsRange.lowerBound, rows))
    }

    init(
        pages: [[LaunchpadItem]] = [],
        hiddenBundleIDs: Set<String> = [],
        columns: Int = LaunchpadLayoutState.defaultColumns,
        rows: Int = LaunchpadLayoutState.defaultRows
    ) {
        self.pages = pages
        self.hiddenBundleIDs = hiddenBundleIDs
        self.columns = columns
        self.rows = rows
    }
}

/// 命令面板自然文本兜底网页搜索引擎。
enum LauncherSearchEngine: String, CaseIterable, Codable, Identifiable, Sendable {
    case google
    case baidu
    case bing

    var id: String { rawValue }

    var title: String {
        switch self {
        case .google: return "Google"
        case .baidu: return L10n.tr("百度")
        case .bing: return "Bing"
        }
    }

    func searchURL(for query: String) -> URL? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) else {
            return nil
        }
        switch self {
        case .google:
            return URL(string: "https://www.google.com/search?q=\(encoded)")
        case .baidu:
            return URL(string: "https://www.baidu.com/s?wd=\(encoded)")
        case .bing:
            return URL(string: "https://www.bing.com/search?q=\(encoded)")
        }
    }
}

/// 命令面板使用频次统计记录。
struct LauncherUsageRecord: Equatable, Sendable {
    let itemID: String
    let useCount: Int
    let lastUsedAt: Date
}

enum CommandPaletteItemKind: String, Sendable {
    case inlineTool
    case todoCreate
    case app
    case oneboardAction
    case clipboard
    case aiAccount
    case gateway
    case fallback

    var badgeTitle: String {
        switch self {
        case .inlineTool: return L10n.tr("内联工具")
        case .todoCreate: return L10n.tr("新建待办")
        case .app: return L10n.tr("应用")
        case .oneboardAction: return L10n.tr("工具")
        case .clipboard: return L10n.tr("剪贴板")
        case .aiAccount: return L10n.tr("AI 账号")
        case .gateway: return L10n.tr("网关")
        case .fallback: return L10n.tr("快捷操作")
        }
    }
}

enum CommandPaletteIcon: @unchecked Sendable {
    case appIcon(NSImage)
    case symbol(name: String, colorHex: UInt32)
}

@MainActor
struct CommandPaletteItem: Identifiable {
    let id: String
    let kind: CommandPaletteItemKind
    let title: String
    let subtitle: String
    let badge: String
    let icon: CommandPaletteIcon
    let score: Double
    let appURL: URL?
    let execute: @MainActor () -> Void
}

enum LauncherDefaultsKeys {
    static let commandPaletteEnabled = "launcher.commandPaletteEnabled"
    static let launchpadEnabled = "launcher.launchpadEnabled"
    static let columns = "launcher.columns"
    static let rows = "launcher.rows"
    static let pinchEnabled = "launcher.pinchEnabled"
    static let replaceSpotlight = "launcher.replaceSpotlight"
    static let searchEngine = "launcher.searchEngine"

    static func isFeatureEnabled(_ key: String, defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: key) == nil ? true : defaults.bool(forKey: key)
    }
}
