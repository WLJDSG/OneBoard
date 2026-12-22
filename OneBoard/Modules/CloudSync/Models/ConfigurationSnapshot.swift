import Foundation

struct ScreenMemoryFactRecord: Codable, Equatable, Sendable {
    let id: String
    var category: String
    var subject: String
    var fact: String
    var confidence: Double
    var evidenceCount: Int
    var sourceType: String
    var sourceRefs: String
    var pinned: Int
    var status: String
    let createdAt: TimeInterval
    var lastConfirmedAt: TimeInterval
}

struct ConfigurationSnapshot: Codable, Equatable, Sendable {
    static let schemaVersion = 1

    let schema: Int
    let modifiedAt: Date
    let standardDefaults: Data
    let sharedDefaults: Data
    let privateRecords: [PrivateConfigurationRecord]
    let applicationState: [ApplicationConfigurationRecord]
    /// 可选：L3 个人知识库（开启「包含个人知识库」时随配置一同备份，兼容旧版无此字段的快照）。
    let knowledgeFacts: [ScreenMemoryFactRecord]?

    init(
        schema: Int,
        modifiedAt: Date,
        standardDefaults: Data,
        sharedDefaults: Data,
        privateRecords: [PrivateConfigurationRecord],
        applicationState: [ApplicationConfigurationRecord],
        knowledgeFacts: [ScreenMemoryFactRecord]? = nil
    ) {
        self.schema = schema
        self.modifiedAt = modifiedAt
        self.standardDefaults = standardDefaults
        self.sharedDefaults = sharedDefaults
        self.privateRecords = privateRecords
        self.applicationState = applicationState
        self.knowledgeFacts = knowledgeFacts
    }
}

enum ConfigurationSnapshotCodec {
    static let standardKeys: [String] = [
        "calendar.countdowns",
        "quickLaunch.optionMigration",
        "macStatus.menuMode", "macStatus.menuIcon", "quickLaunch.bindings",
        QuickLaunchModifierPreset.storageKey,
        Constants.UserDefaultsKeys.maxClipboardItems,
        Constants.UserDefaultsKeys.retentionDays,
        Constants.UserDefaultsKeys.ocrServiceType,
        Constants.UserDefaultsKeys.ocrAIProviderID,
        Constants.UserDefaultsKeys.ocrLanguage,
        Constants.UserDefaultsKeys.translationServiceType,
        Constants.UserDefaultsKeys.translationSourceLanguage,
        Constants.UserDefaultsKeys.translationTargetLanguage,
        Constants.UserDefaultsKeys.todoRetentionDays,
        Constants.UserDefaultsKeys.todoAutoRetractDelay,
        Constants.UserDefaultsKeys.todoShowNotifications,
        "translation_ai_provider_id",
        Constants.UserDefaultsKeys.calendarWeekStart,
        Constants.UserDefaultsKeys.calendarShowInMenuBar,
        Constants.UserDefaultsKeys.macStatusShowInMenuBar,
        Constants.UserDefaultsKeys.iCloudIncludeKnowledgeBase,
        "launcher.commandPaletteEnabled",
        "launcher.launchpadEnabled",
        "launcher.columns",
        "launcher.rows",
        "launcher.pinchEnabled",
        "launcher.replaceSpotlight",
        "launcher.searchEngine",
        "gateway_profiles",
    ]

    static let sharedKeys = [Constants.UserDefaultsKeys.enabledFileTypes]

    private static func isSyncedShortcutKey(_ key: String) -> Bool {
        key.hasPrefix("KeyboardShortcuts_") && !key.hasPrefix("KeyboardShortcuts_basicScreenshot.")
    }

    static func encodeDefaults(_ defaults: UserDefaults, keys: [String]) throws -> Data {
        let exportedKeys = Set(keys).union(defaults.dictionaryRepresentation().keys.filter(isSyncedShortcutKey))
        let values = Dictionary(uniqueKeysWithValues: exportedKeys.compactMap { key in
            defaults.object(forKey: key).map { (key, $0) }
        })
        return try PropertyListSerialization.data(fromPropertyList: values, format: .xml, options: 0)
    }

    static func applyDefaults(_ data: Data, to defaults: UserDefaults, keys: [String]) throws {
        applyDecoded(try decodeDefaults(data), to: defaults, keys: keys)
    }

    static func decodeDefaults(_ data: Data) throws -> [String: Any] {
        guard let values = try PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] else {
            throw ConfigurationSyncError.invalidSnapshot
        }
        return values
    }

    static func applyDecoded(_ values: [String: Any], to defaults: UserDefaults, keys: [String]) {
        let restoredKeys = Set(keys)
            .union(values.keys.filter(isSyncedShortcutKey))
            .union(defaults.dictionaryRepresentation().keys.filter(isSyncedShortcutKey))
        for key in restoredKeys {
            if let value = values[key] { defaults.set(value, forKey: key) }
            else { defaults.removeObject(forKey: key) }
        }
    }
}

enum ConfigurationConflictChoice: Sendable {
    case smartMerge
    case useRemote
    case useLocal
}

struct ConfigurationConflictSideInfo: Equatable, Sendable {
    let updatedAt: Date
    let summaryLines: [String]
}

struct PendingCloudSyncConflict: Identifiable, Equatable, Sendable {
    let id = UUID()
    let local: ConfigurationSnapshot
    let remote: ConfigurationSnapshot
    let localInfo: ConfigurationConflictSideInfo
    let remoteInfo: ConfigurationConflictSideInfo
}

enum ConfigurationSyncError: LocalizedError, Equatable {
    case invalidSnapshot
    case iCloudUnavailable
    case missingBackup
    case knowledgeUnavailable

    var errorDescription: String? {
        switch self {
        case .invalidSnapshot: return "iCloud 中的 OneBoard 配置格式无效"
        case .iCloudUnavailable: return "iCloud 当前不可用，请检查系统账号与网络"
        case .missingBackup: return L10n.tr("所选目录中没有 OneBoard 备份，请选择包含备份的目录。")
        case .knowledgeUnavailable: return L10n.tr("无法读写个人知识库。请确认「本地知识库」已启用，检查磁盘空间后重试。")
        }
    }
}
