import Foundation

/// 设置页侧边栏分组标识。
public enum SettingsGroupID: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case dailyTools
    case system
    case aiHub
    case extensions
    case app

    public var id: String { rawValue }

    public var localizedTitle: String {
        switch self {
        case .dailyTools: return L10n.tr("日常效率")
        case .system: return L10n.tr("系统增强")
        case .aiHub: return L10n.tr("AI 与知识")
        case .extensions: return L10n.tr("扩展")
        case .app: return L10n.tr("应用")
        }
    }

    public static func resolve(_ raw: String?) -> SettingsGroupID {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty,
              let parsed = SettingsGroupID(rawValue: raw) else {
            return .extensions
        }
        return parsed
    }
}

/// 设置页内容来源。
public enum SettingsPageSource: Hashable, Sendable {
    case builtin(String)
    case nativePlugin(pluginID: String, slot: String)
    case jsSchemaPlugin(pluginID: String, page: OneBoardPluginSettingsPageManifest)
}

/// 单个设置页描述符（统一内置页面与外部插件声明页面）。
public struct SettingsPageDescriptor: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let subtitle: String
    public let systemImage: String
    public let iconColorName: String
    public let defaultGroup: SettingsGroupID
    public let isCoreLocked: Bool
    public let source: SettingsPageSource

    public init(
        id: String,
        title: String,
        subtitle: String = "",
        systemImage: String,
        iconColorName: String = "purple",
        defaultGroup: SettingsGroupID,
        isCoreLocked: Bool = false,
        source: SettingsPageSource
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.systemImage = systemImage
        self.iconColorName = iconColorName
        self.defaultGroup = defaultGroup
        self.isCoreLocked = isCoreLocked
        self.source = source
    }

    public static func pluginPageID(pluginID: String, pageID: String) -> String {
        // 保留旧布局中的位置和隐藏标记。插件实际提供方仍取自页面 source。
        let owner = pluginID == OneBoardPluginID.screenMemory && pageID == "screenMemory"
            ? OneBoardPluginID.localIntelligence : pluginID
        return "plugin:\(owner):\(pageID)"
    }
}

/// 解析后的侧边栏分组，用于直接渲染。
public struct ResolvedSettingsGroup: Identifiable, Hashable, Sendable {
    public let id: SettingsGroupID
    public let title: String
    public let pages: [SettingsPageDescriptor]

    public init(id: SettingsGroupID, title: String, pages: [SettingsPageDescriptor]) {
        self.id = id
        self.title = title
        self.pages = pages
    }
}

/// 用户自定义的侧边栏布局配置。
public struct SettingsLayoutConfiguration: Codable, Equatable, Sendable {
    public var groupOrder: [String: [String]]
    public var hiddenPageIDs: [String]

    public init(groupOrder: [String: [String]] = [:], hiddenPageIDs: [String] = []) {
        self.groupOrder = groupOrder
        self.hiddenPageIDs = hiddenPageIDs
    }
}

/// 设置页侧边栏分组、排序与显隐存储。
@MainActor
public final class SettingsLayoutStore: ObservableObject {
    public static let shared = SettingsLayoutStore()
    public static let defaultStorageKey = "settings.sidebarLayout.v1"

    @Published public private(set) var configuration: SettingsLayoutConfiguration

    private let userDefaults: UserDefaults
    private let storageKey: String

    public convenience init() {
        self.init(userDefaults: .standard, storageKey: Self.defaultStorageKey)
    }

    public init(userDefaults: UserDefaults, storageKey: String = SettingsLayoutStore.defaultStorageKey) {
        self.userDefaults = userDefaults
        self.storageKey = storageKey
        if let data = userDefaults.data(forKey: storageKey),
           let decoded = try? JSONDecoder().decode(SettingsLayoutConfiguration.self, from: data) {
            self.configuration = decoded
        } else {
            self.configuration = SettingsLayoutConfiguration()
        }
    }

    public func isHidden(_ pageID: String) -> Bool {
        configuration.hiddenPageIDs.contains(pageID)
    }

    public func hiddenCount(in descriptors: [SettingsPageDescriptor]) -> Int {
        let validIDs = Set(descriptors.filter { !$0.isCoreLocked }.map(\.id))
        return configuration.hiddenPageIDs.filter { validIDs.contains($0) }.count
    }

    public func setHidden(_ hidden: Bool, for pageID: String, isCoreLocked: Bool) {
        guard !isCoreLocked else { return }
        var hiddenSet = Set(configuration.hiddenPageIDs)
        if hidden {
            hiddenSet.insert(pageID)
        } else {
            hiddenSet.remove(pageID)
        }
        configuration.hiddenPageIDs = hiddenSet.sorted()
        persist()
    }

    public func movePage(
        _ pageID: String,
        toGroup targetGroup: SettingsGroupID,
        before targetPageID: String? = nil,
        allDescriptors: [SettingsPageDescriptor]
    ) {
        guard allDescriptors.contains(where: { $0.id == pageID }) else { return }
        if pageID == targetPageID { return }

        // 停用时页面描述符会暂时缺席。沿用已存位置，只追加尚未排过序的页面。
        var orderMap = configuration.groupOrder
        var placed = Set([pageID])
        for group in SettingsGroupID.allCases {
            orderMap[group.rawValue] = (orderMap[group.rawValue] ?? []).filter { placed.insert($0).inserted }
        }
        for page in allDescriptors where placed.insert(page.id).inserted {
            orderMap[page.defaultGroup.rawValue, default: []].append(page.id)
        }

        var targetList = orderMap[targetGroup.rawValue] ?? []
        if let targetPageID, let idx = targetList.firstIndex(of: targetPageID) {
            targetList.insert(pageID, at: idx)
        } else {
            targetList.append(pageID)
        }
        orderMap[targetGroup.rawValue] = targetList

        configuration.groupOrder = orderMap
        persist()
    }

    /// Move to the target row's position. Dropping one row down must also work at the end.
    @discardableResult
    public func movePage(_ id: String, onto target: String, in group: ResolvedSettingsGroup,
                         allDescriptors: [SettingsPageDescriptor]) -> Bool {
        guard id != target, let destination = group.pages.firstIndex(where: { $0.id == target }),
              allDescriptors.contains(where: { $0.id == id }) else { return false }
        let source = group.pages.firstIndex { $0.id == id }
        let movingDown = source.map { $0 < destination } ?? false
        let before = movingDown ? group.pages.dropFirst(destination + 1).first?.id : target
        movePage(id, toGroup: group.id, before: before, allDescriptors: allDescriptors)
        return true
    }

    public func resetToDefault() {
        configuration = SettingsLayoutConfiguration()
        userDefaults.removeObject(forKey: storageKey)
    }

    public func resolvedGroups(
        from descriptors: [SettingsPageDescriptor],
        includeHidden: Bool
    ) -> [ResolvedSettingsGroup] {
        let byID = Dictionary(uniqueKeysWithValues: descriptors.map { ($0.id, $0) })
        let hiddenSet = Set(configuration.hiddenPageIDs)

        var placedIDs = Set<String>()
        var groupedIDs: [SettingsGroupID: [String]] = [:]

        // 1. 先按用户已保存的分组顺序放置仍存在的页面。
        for group in SettingsGroupID.allCases {
            let saved = configuration.groupOrder[group.rawValue] ?? []
            var list: [String] = []
            for pageID in saved where byID[pageID] != nil && !placedIDs.contains(pageID) {
                list.append(pageID)
                placedIDs.insert(pageID)
            }
            groupedIDs[group] = list
        }

        // 2. 将尚未出现在配置中的页面（默认内置或新安装插件）追加到各自默认分组末尾。
        for descriptor in descriptors where !placedIDs.contains(descriptor.id) {
            groupedIDs[descriptor.defaultGroup, default: []].append(descriptor.id)
            placedIDs.insert(descriptor.id)
        }

        // 3. 过滤隐藏项与空分组。
        return SettingsGroupID.allCases.compactMap { group in
            let pageIDs = groupedIDs[group] ?? []
            let pages = pageIDs.compactMap { id -> SettingsPageDescriptor? in
                guard let desc = byID[id] else { return nil }
                if !includeHidden && !desc.isCoreLocked && hiddenSet.contains(desc.id) {
                    return nil
                }
                return desc
            }
            guard !pages.isEmpty else { return nil }
            return ResolvedSettingsGroup(id: group, title: group.localizedTitle, pages: pages)
        }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(configuration) {
            userDefaults.set(data, forKey: storageKey)
        }
    }
}
