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
    var removable = false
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
    var sortMode: LaunchpadSort?
    var sortDescending: Bool?
    var customOrder: [String]?
    var aliases: [String: String]?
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
    case file
    case clipboard
    case aiAccount
    case gateway
    case screenMemory
    case browserTab
    case fallback

    var badgeTitle: String {
        switch self {
        case .inlineTool: return L10n.tr("内联工具")
        case .todoCreate: return L10n.tr("新建待办")
        case .app: return L10n.tr("应用")
        case .oneboardAction: return L10n.tr("工具")
        case .file: return L10n.tr("文件")
        case .clipboard: return L10n.tr("剪贴板")
        case .aiAccount: return L10n.tr("AI 账号")
        case .gateway: return L10n.tr("网关")
        case .screenMemory: return L10n.tr("画面记忆")
        case .browserTab: return L10n.tr("标签页")
        case .fallback: return L10n.tr("快捷操作")
        }
    }
}

/// 命令面板本机文件搜索范围。
enum FileSearchScopeMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case home
    case commonFolders
    case custom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .home: return L10n.tr("用户主目录（~）")
        case .commonFolders: return L10n.tr("仅常用目录")
        case .custom: return L10n.tr("自定义目录")
        }
    }
}

/// Spotlight 本机文件搜索结果条目。
struct SpotlightFileEntry: Identifiable, Equatable, Sendable {
    var id: String { url.path }
    let url: URL
    let displayName: String
    let relativePath: String
    let isDirectory: Bool
    let typeBadge: String
    let lastUsedDate: Date?
    let contentModificationDate: Date?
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
    let fileURL: URL?
    let execute: @MainActor () -> Void
    /// 非空时在该行上方渲染一个分组标题（仅第一行需要设置，标题本身不可选中）。
    var sectionHeader: String? = nil
    var secondaryURL: URL? = nil
    var onCopyAction: (@MainActor () -> Void)? = nil
    var onCloseAction: (@MainActor () -> Void)? = nil
    var onArchiveAction: (@MainActor () -> Void)? = nil
}

enum LauncherDefaultsKeys {
    static let commandPaletteEnabled = "launcher.commandPaletteEnabled"
    static let launchpadEnabled = "launcher.launchpadEnabled"
    static let columns = "launcher.columns"
    static let rows = "launcher.rows"
    static let pinchEnabled = "launcher.pinchEnabled"
    static let replaceSpotlight = "launcher.replaceSpotlight"
    static let searchEngine = "launcher.searchEngine"
    static let fileSearchEnabled = "launcher.fileSearchEnabled"
    static let fileSearchScopeMode = "launcher.fileSearchScopeMode"
    static let fileSearchCustomPaths = "launcher.fileSearchCustomPaths"
    static let browserTabSearchEnabled = "launcher.browserTabSearchEnabled"

    static func isFeatureEnabled(_ key: String, defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: key) == nil ? true : defaults.bool(forKey: key)
    }

    static func fileSearchScope(defaults: UserDefaults = .standard) -> FileSearchScopeMode {
        guard let raw = defaults.string(forKey: fileSearchScopeMode),
              let mode = FileSearchScopeMode(rawValue: raw) else {
            return .home
        }
        return mode
    }

    static func customFileSearchPaths(defaults: UserDefaults = .standard) -> [String] {
        guard let data = defaults.data(forKey: fileSearchCustomPaths),
              let paths = try? JSONDecoder().decode([String].self, from: data) else {
            return []
        }
        return paths
    }

    static func saveCustomFileSearchPaths(_ paths: [String], defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(paths) {
            defaults.set(data, forKey: fileSearchCustomPaths)
        }
    }
}
