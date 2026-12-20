import AppKit
import Foundation

// 插件独立更新，旧版宿主的译表尚未收录这些提示。
enum UninstallText {
    static func localized(_ key: String, english: String) -> String {
        let value = PluginHostBridge.localize(key)
        return value == key && UserDefaults.standard.string(forKey: "appLanguage") == "en" ? english : value
    }
}

public struct TrashedAppInfo: Sendable, Equatable {
    let bundleURL: URL
    let bundleID: String
    let appName: String
    let displayName: String
    let embeddedBundleIDs: [String]
    let appGroupIDs: [String]

    var primaryTitle: String {
        displayName.isEmpty ? appName : displayName
    }
}

public enum AppLeftoverCategory: String, CaseIterable, Sendable, Identifiable {
    case appData
    case cachesAndLogs
    case launchAgents

    public var id: String { rawValue }

    var title: String {
        switch self {
        case .appData: return PluginHostBridge.localize("应用数据")
        case .cachesAndLogs: return PluginHostBridge.localize("缓存与日志")
        case .launchAgents: return PluginHostBridge.localize("启动项与后台代理")
        }
    }
}

public struct AppLeftoverItem: Identifiable, Sendable, Equatable {
    public let id: String
    let url: URL
    let title: String
    let displayPath: String
    let category: AppLeftoverCategory
    let sizeBytes: Int64
    let isSystemLevel: Bool
    var isSelected: Bool

    var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: max(0, sizeBytes), countStyle: .file)
    }
}

public struct AppPermissionItem: Identifiable, Sendable, Equatable {
    public let id: String
    let serviceKey: String
    let displayName: String
    let symbolName: String
    let canAutoReset: Bool
    let requiresAdmin: Bool
    let systemSettingsURLString: String
    var isSelected: Bool

    init(
        id: String,
        serviceKey: String,
        displayName: String,
        symbolName: String,
        canAutoReset: Bool,
        requiresAdmin: Bool = false,
        systemSettingsURLString: String,
        isSelected: Bool
    ) {
        self.id = id
        self.serviceKey = serviceKey
        self.displayName = displayName
        self.symbolName = symbolName
        self.canAutoReset = canAutoReset
        self.requiresAdmin = requiresAdmin
        self.systemSettingsURLString = systemSettingsURLString
        self.isSelected = isSelected
    }

    var scopeLabel: String {
        if canAutoReset && requiresAdmin {
            return PluginHostBridge.localize("需管理员")
        }
        return canAutoReset ? PluginHostBridge.localize("tccutil 自动重置") : PluginHostBridge.localize("系统级 · 前往系统设置")
    }
}

public struct AppUninstallScanResult: Sendable, Equatable {
    let app: TrashedAppInfo
    var leftovers: [AppLeftoverItem]
    var permissions: [AppPermissionItem]
    var missingFullDiskAccess: Bool = false
    var unreadablePermissionSources: Set<URL> = []

    mutating func restoreSelections(from previous: Self) {
        guard app.bundleID == previous.app.bundleID else { return }
        let files = Set(previous.leftovers.filter(\.isSelected).map(\.url))
        let grants = Set(previous.permissions.filter(\.isSelected).map(\.id))
        for i in leftovers.indices { leftovers[i].isSelected = files.contains(leftovers[i].url) }
        for i in permissions.indices {
            permissions[i].isSelected = permissions[i].canAutoReset && grants.contains(permissions[i].id)
        }
    }

    var totalBytes: Int64 {
        leftovers.reduce(0) { $0 + $1.sizeBytes }
    }

    var isEmpty: Bool {
        leftovers.isEmpty && permissions.isEmpty
    }
}

public struct AppCleanupReport: Sendable, Equatable {
    let trashedCount: Int
    let freedBytes: Int64
    let resetPermissionsCount: Int
    let failedPaths: [String]

    var summaryText: String {
        let sizeText = ByteCountFormatter.string(fromByteCount: freedBytes, countStyle: .file)
        let base: String
        if trashedCount > 0 && resetPermissionsCount > 0 {
            base = PluginHostBridge.format("已将 %@ 处残留（%@）移入废纸篓，并重置 %@ 项权限", String(trashedCount), sizeText, String(resetPermissionsCount))
        } else if trashedCount > 0 {
            base = PluginHostBridge.format("已将 %@ 处残留（%@）移入废纸篓", String(trashedCount), sizeText)
        } else if resetPermissionsCount > 0 {
            base = PluginHostBridge.format("已重置 %@ 项权限", String(resetPermissionsCount))
        } else {
            base = PluginHostBridge.localize("未清理任何项目")
        }
        if failedPaths.isEmpty {
            return base
        }
        return base + PluginHostBridge.format("（%@ 项失败）", String(failedPaths.count))
    }
}
