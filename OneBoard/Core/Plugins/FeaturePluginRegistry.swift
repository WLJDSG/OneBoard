import Combine
import Foundation

/// 插件分组分类：用于设置页「插件」视图的分组展示。
public enum OneBoardPluginCategory: String, CaseIterable, Sendable, Codable {
    case core
    case dailyTools
    case systemEnhancement
    case aiHub
    case developer
}

/// 内置插件稳定标识符清单。
public enum OneBoardPluginID {
    public static let coreAIHooks = "com.oneboard.plugin.ai-hooks"
    public static let launcher = "com.oneboard.plugin.launcher"
    public static let updates = "com.oneboard.plugin.updates"
    public static let cloudSync = "com.oneboard.plugin.cloud-sync"

    public static let clipboard = "com.oneboard.plugin.clipboard"
    public static let ocr = "com.oneboard.plugin.ocr"
    public static let translation = "com.oneboard.plugin.translation"
    public static let textTools = "com.oneboard.plugin.text-tools"
    public static let todo = "com.oneboard.plugin.todo"
    public static let calendar = "com.oneboard.plugin.calendar"
    public static let fileProcessing = "com.oneboard.plugin.file-processing"
    public static let fileStaging = "com.oneboard.plugin.file-staging"
    public static let finderEnhancements = "com.oneboard.plugin.finder-enhancements"
    public static let mouseScrolling = "com.oneboard.plugin.mouse-scrolling"
    public static let systemStatus = "com.oneboard.plugin.system-status"
    public static let gateway = "com.oneboard.plugin.gateway"
    public static let appUninstaller = "com.oneboard.plugin.app-uninstaller"
    public static let aiModels = "com.oneboard.plugin.ai-models"
    public static let aiAccounts = "com.oneboard.plugin.ai-accounts"
    public static let aiHub = "com.oneboard.plugin.ai-hub"
    public static let networkCapture = "com.oneboard.plugin.network-capture"
    public static let screenshot = "com.oneboard.plugin.screenshot"
    public static let screenRecording = "com.oneboard.plugin.screen-recording"
    public static let localIntelligence = "com.oneboard.plugin.local-intelligence"
    public static let screenMemory = "com.oneboard.plugin.screen-memory"
    public static let screenMemoryClipboard = "com.oneboard.plugin.screen-memory-clipboard"
}

/// 插件所需的 macOS 系统隐私权限与系统托管能力枚举（用于「授权」页按需动态聚合）。
public enum OneBoardSystemPermissionKind: String, CaseIterable, Hashable, Sendable, Codable {
    case accessibility
    case screenRecording
    case notifications
    case calendar
    case location
    case reminders
    case fullDiskAccess
    case automation
    case gatewayHelper
    case uninstallerHelper
    case finderExtension
    case folderPreview
    case appManagement

    public var isPrivacyPermission: Bool {
        switch self {
        case .accessibility, .screenRecording, .notifications, .calendar, .location, .reminders, .fullDiskAccess, .automation:
            return true
        case .gatewayHelper, .uninstallerHelper, .finderExtension, .folderPreview, .appManagement:
            return false
        }
    }
}

/// 单条系统权限需求声明。
public struct OneBoardPluginSystemPermissionRequirement: Hashable, Sendable, Codable {
    public let kind: OneBoardSystemPermissionKind
    public let isRequired: Bool
    public let reason: String

    public init(
        kind: OneBoardSystemPermissionKind,
        isRequired: Bool = false,
        reason: String = ""
    ) {
        self.kind = kind
        self.isRequired = isRequired
        self.reason = reason
    }
}

/// 跨插件可提供/可消费的抽象能力协议标识。
public enum OneBoardPluginCapabilityID: String, CaseIterable, Hashable, Sendable, Codable {
    case ocrService = "oneboard.capability.ocr"
    case translationService = "oneboard.capability.translation"
    case aiCompletion = "oneboard.capability.ai-completion"
    case todoQuery = "oneboard.capability.todo-query"
    case launcherCommands = "oneboard.capability.launcher-commands"
    case clipboardHistory = "oneboard.capability.clipboard-history"
    case clipboardTemplates = "oneboard.capability.clipboard-templates"
    case fileProcessing = "oneboard.capability.file-processing"
    case fileStaging = "oneboard.capability.file-staging"
    case lanDrop = "oneboard.capability.lan-drop"
    case launcher = "oneboard.capability.launcher"
    case commandPalette = "oneboard.capability.command-palette"
    case localIntelligence = "oneboard.capability.local-intelligence"
    case screenshot = "oneboard.capability.screenshot"
    case screenRecording = "oneboard.capability.screen-recording"
}

/// 动态聚合后的单条系统权限展示项（由当前已安装且已启用插件求并集生成）。
public struct AggregatedSystemPermission: Identifiable, Hashable, Sendable {
    public var id: OneBoardSystemPermissionKind { kind }
    public let kind: OneBoardSystemPermissionKind
    public let isRequired: Bool
    public let consumerNames: [String]

    public var consumerSummary: String {
        consumerNames.joined(separator: " · ")
    }

    public init(kind: OneBoardSystemPermissionKind, isRequired: Bool, consumerNames: [String]) {
        self.kind = kind
        self.isRequired = isRequired
        self.consumerNames = consumerNames
    }
}

/// 插件元数据描述：定义插件展示信息、所属分类、强依赖、系统权限声明与能力协议。
public struct OneBoardPluginDescriptor: Identifiable, Hashable, Sendable {
    public let id: String
    public let displayName: String
    public let summary: String
    public let highlights: [String]
    public let usageSteps: [String]
    public let category: OneBoardPluginCategory
    public let systemImage: String
    public let isCore: Bool
    public let defaultEnabled: Bool
    public let requiredPluginIDs: [String]
    public let systemPermissions: [OneBoardPluginSystemPermissionRequirement]
    public let providedCapabilities: [OneBoardPluginCapabilityID]
    public let optionalCapabilities: [OneBoardPluginCapabilityID]

    public init(
        id: String,
        displayName: String,
        summary: String = "",
        highlights: [String] = [],
        usageSteps: [String] = [],
        category: OneBoardPluginCategory = .dailyTools,
        systemImage: String = "puzzlepiece.extension.fill",
        isCore: Bool = false,
        defaultEnabled: Bool = true,
        requiredPluginIDs: [String] = [],
        systemPermissions: [OneBoardPluginSystemPermissionRequirement] = [],
        providedCapabilities: [OneBoardPluginCapabilityID] = [],
        optionalCapabilities: [OneBoardPluginCapabilityID] = []
    ) {
        self.id = id
        self.displayName = displayName
        self.summary = summary
        self.highlights = highlights
        self.usageSteps = usageSteps
        self.category = category
        self.systemImage = systemImage
        self.isCore = isCore
        self.defaultEnabled = defaultEnabled
        self.requiredPluginIDs = requiredPluginIDs
        self.systemPermissions = systemPermissions
        self.providedCapabilities = providedCapabilities
        self.optionalCapabilities = optionalCapabilities
    }
}

public extension Notification.Name {
    static let oneBoardPluginsDidChange = Notification.Name("OneBoardPluginsDidChange")
}

/// 微内核功能插件契约：各业务上下文在宿主启动时通过统一注册表挂载扩展点与事件订阅。
public protocol OneBoardFeaturePlugin: Sendable {
    static var pluginID: String { get }
    static var displayName: String { get }
    static var descriptor: OneBoardPluginDescriptor { get }
    @MainActor static func configure(registry: FeaturePluginRegistry)
    @MainActor static func onEnable(registry: FeaturePluginRegistry)
    @MainActor static func onDisable(registry: FeaturePluginRegistry)
}

public extension OneBoardFeaturePlugin {
    static var descriptor: OneBoardPluginDescriptor {
        OneBoardPluginDescriptor(
            id: pluginID,
            displayName: displayName,
            isCore: false
        )
    }

    @MainActor
    static func onEnable(registry: FeaturePluginRegistry) {
        configure(registry: registry)
    }

    @MainActor
    static func onDisable(registry: FeaturePluginRegistry) {}
}

/// 宿主微内核插件注册表：管理插件注册、按插件隔离的事件订阅、持久化启停状态与热卸载。
@MainActor
public final class FeaturePluginRegistry: ObservableObject {
    public static let shared = FeaturePluginRegistry()

    private struct LifecycleHandlers {
        let onEnable: (@MainActor () -> Void)?
        let onDisable: (@MainActor () -> Void)?
    }

    @Published public private(set) var registeredPluginIDs: [String] = []
    @Published public private(set) var descriptors: [OneBoardPluginDescriptor] = []
    @Published public private(set) var disabledPluginIDs: Set<String>
    @Published public private(set) var uninstalledPluginIDs: Set<String>

    public let eventBus: DomainEventBus

    private let userDefaults: UserDefaults
    private let disabledStorageKey: String
    private let uninstalledStorageKey: String
    private var pluginTypesByID: [String: any OneBoardFeaturePlugin.Type] = [:]
    private var descriptorByID: [String: OneBoardPluginDescriptor] = [:]
    private var lifecycleHandlers: [String: LifecycleHandlers] = [:]
    private var startedPluginIDs: Set<String> = []
    private var tokensByPluginID: [String: [DomainEventBus.SubscriptionToken]] = [:]
    private var activeConfigurePluginID: String?

    public init(
        eventBus: DomainEventBus = .shared,
        userDefaults: UserDefaults = .standard,
        storageKey: String = "oneboard.plugins.disabled_ids",
        uninstalledStorageKey: String = "oneboard.plugins.uninstalled_ids"
    ) {
        self.eventBus = eventBus
        self.userDefaults = userDefaults
        self.disabledStorageKey = storageKey
        self.uninstalledStorageKey = uninstalledStorageKey
        let savedDisabled = userDefaults.stringArray(forKey: storageKey) ?? []
        let savedUninstalled = userDefaults.stringArray(forKey: uninstalledStorageKey) ?? []
        self.disabledPluginIDs = Set(savedDisabled)
        self.uninstalledPluginIDs = Set(savedUninstalled)
    }

    // 旧合体包声明录屏权限。拆分后即使屏幕记忆卸载，也不能回落到纯知识库。
    func canonicalID(_ pluginID: String) -> String {
        if pluginID == OneBoardPluginID.screenMemory || pluginID == OneBoardPluginID.screenMemoryClipboard {
            if descriptorByID[OneBoardPluginID.screenMemory] == nil,
               descriptorByID[OneBoardPluginID.localIntelligence]?.systemPermissions.contains(where: { $0.kind == .screenRecording }) == true {
                return OneBoardPluginID.localIntelligence
            }
            return OneBoardPluginID.screenMemory
        }
        if descriptorByID[pluginID] != nil {
            return pluginID
        }
        switch pluginID {
        case OneBoardPluginID.ocr, OneBoardPluginID.translation, OneBoardPluginID.screenRecording:
            return OneBoardPluginID.screenshot
        case OneBoardPluginID.aiModels, OneBoardPluginID.aiAccounts:
            return OneBoardPluginID.aiHub
        default:
            return pluginID
        }
    }

    func inheritMemoryDisablement() {
        if disabledPluginIDs.contains(OneBoardPluginID.localIntelligence) ||
            disabledPluginIDs.contains(OneBoardPluginID.screenMemoryClipboard) {
            disabledPluginIDs.insert(OneBoardPluginID.screenMemory)
            persistDisabledPluginIDs()
        }
    }

    public func isInstalled(_ pluginID: String) -> Bool {
        let id = canonicalID(pluginID)
        if descriptorByID[id]?.isCore == true {
            return true
        }
        return registeredPluginIDs.contains(id) && !uninstalledPluginIDs.contains(id)
    }

    public func isEnabled(_ pluginID: String) -> Bool {
        isPackageEnabled(canonicalID(pluginID))
    }

    // 读取实际安装包前还没有描述符，独立旧包不能继承合包的开关。
    func isPackageEnabled(_ id: String) -> Bool {
        if descriptorByID[id]?.isCore == true {
            return true
        }
        if uninstalledPluginIDs.contains(id) {
            return false
        }
        return !disabledPluginIDs.contains(id)
    }

    public func isActive(_ pluginID: String) -> Bool {
        isInstalled(pluginID) && isEnabled(pluginID)
    }

    public func descriptor(for pluginID: String) -> OneBoardPluginDescriptor? {
        descriptorByID[canonicalID(pluginID)]
    }

    public func register(_ plugins: [any OneBoardFeaturePlugin.Type]) {
        for plugin in plugins {
            let id = plugin.pluginID
            guard !registeredPluginIDs.contains(id) else { continue }
            let desc = plugin.descriptor
            registeredPluginIDs.append(id)
            descriptors.append(desc)
            descriptorByID[id] = desc
            pluginTypesByID[id] = plugin
            if desc.isCore {
                disabledPluginIDs.remove(id)
                uninstalledPluginIDs.remove(id)
            }
            if isEnabled(id) {
                startedPluginIDs.insert(id)
                runEnable(for: plugin)
            }
        }
    }

    public func registerDescriptor(
        _ descriptor: OneBoardPluginDescriptor,
        replacingExternal: Bool = false,
        onEnable: (@MainActor () -> Void)? = nil,
        onDisable: (@MainActor () -> Void)? = nil
    ) {
        let id = descriptor.id
        if registeredPluginIDs.contains(id) {
            // The built-in Finder descriptor owns the stable identity and preferences.
            // An installed bundle supplies lifecycle callbacks, never another descriptor.
            if replacingExternal && id != OneBoardPluginID.finderEnhancements,
               descriptorByID[id]?.isCore == false, let index = descriptors.firstIndex(where: { $0.id == id }) {
                descriptorByID[id] = descriptor
                descriptors[index] = descriptor
                lifecycleHandlers[id] = LifecycleHandlers(onEnable: onEnable, onDisable: onDisable)
            } else if id == OneBoardPluginID.finderEnhancements, onEnable != nil, onDisable != nil {
                lifecycleHandlers[id] = LifecycleHandlers(onEnable: onEnable, onDisable: onDisable)
            }
            return
        }
        registeredPluginIDs.append(id)
        descriptors.append(descriptor)
        descriptorByID[id] = descriptor
        if descriptor.isCore {
            disabledPluginIDs.remove(id)
            uninstalledPluginIDs.remove(id)
        }
        if onEnable != nil || onDisable != nil {
            lifecycleHandlers[id] = LifecycleHandlers(onEnable: onEnable, onDisable: onDisable)
        }
    }

    /// 统一启动所有已注册且处于启用状态的描述型内置插件（幂等，已启动的不重复触发）。
    public func startEnabledPlugins() {
        for id in registeredPluginIDs where isEnabled(id) && !startedPluginIDs.contains(id) {
            startedPluginIDs.insert(id)
            lifecycleHandlers[id]?.onEnable?()
        }
        syncEnabledPluginIDsToAppGroup()
    }

    @discardableResult
    public func setEnabled(_ enabled: Bool, for pluginID: String) -> Bool {
        let pluginID = canonicalID(pluginID)
        if !enabled, descriptorByID[pluginID]?.isCore == true {
            return false
        }
        if enabled, uninstalledPluginIDs.contains(pluginID) {
            // 已卸载的内置插件只能通过「插件市场 → 安装」重新装机，避免开关把它悄悄装回来。
            return false
        }
        let currentlyEnabled = isEnabled(pluginID)
        if currentlyEnabled == enabled {
            return true
        }

        if enabled {
            disabledPluginIDs.remove(pluginID)
            persistDisabledPluginIDs()
            if let plugin = pluginTypesByID[pluginID] {
                unsubscribeTokens(for: pluginID)
                runEnable(for: plugin)
            }
            startedPluginIDs.insert(pluginID)
            lifecycleHandlers[pluginID]?.onEnable?()
        } else {
            disabledPluginIDs.insert(pluginID)
            persistDisabledPluginIDs()
            startedPluginIDs.remove(pluginID)
            unsubscribeTokens(for: pluginID)
            pluginTypesByID[pluginID]?.onDisable(registry: self)
            lifecycleHandlers[pluginID]?.onDisable?()
        }

        NotificationCenter.default.post(name: .oneBoardPluginsDidChange, object: pluginID)
        return true
    }

    @discardableResult
    public func enable(_ pluginID: String) -> Bool {
        setEnabled(true, for: pluginID)
    }

    @discardableResult
    public func disable(_ pluginID: String) -> Bool {
        setEnabled(false, for: pluginID)
    }

    /// 卸载官方内置插件：立即停用其服务与事件订阅，保留描述符以便在「插件市场 → 官方」一键重装。
    @discardableResult
    public func uninstallBuiltin(_ pluginID: String) -> Bool {
        guard registeredPluginIDs.contains(pluginID) else { return false }
        if descriptorByID[pluginID]?.isCore == true {
            return false
        }
        let wasEnabled = isEnabled(pluginID)
        uninstalledPluginIDs.insert(pluginID)
        disabledPluginIDs.insert(pluginID)
        persistUninstalledPluginIDs()
        persistDisabledPluginIDs()
        startedPluginIDs.remove(pluginID)
        unsubscribeTokens(for: pluginID)
        if wasEnabled {
            pluginTypesByID[pluginID]?.onDisable(registry: self)
            lifecycleHandlers[pluginID]?.onDisable?()
        }
        NotificationCenter.default.post(name: .oneBoardPluginsDidChange, object: pluginID)
        return true
    }

    private var finderDisabledBeforeRemovalKey: String {
        disabledStorageKey + ".finderDisabledBeforeRemoval"
    }

    func removeFinderBundle(keepData: Bool) {
        let id = OneBoardPluginID.finderEnhancements
        userDefaults.set(keepData && disabledPluginIDs.contains(id), forKey: finderDisabledBeforeRemovalKey)
        _ = uninstallBuiltin(id)
        lifecycleHandlers.removeValue(forKey: id)
    }

    /// 访达增强保留数据重装时沿用用户原来的停用选择，避免短暂开启监听。
    @discardableResult
    public func reinstallBuiltin(_ pluginID: String) -> Bool {
        guard registeredPluginIDs.contains(pluginID) else { return false }
        let wasRemoved = uninstalledPluginIDs.remove(pluginID) != nil
        if pluginID == OneBoardPluginID.finderEnhancements && wasRemoved {
            let keepDisabled = userDefaults.bool(forKey: finderDisabledBeforeRemovalKey)
            userDefaults.removeObject(forKey: finderDisabledBeforeRemovalKey)
            if keepDisabled {
                disabledPluginIDs.insert(pluginID)
                persistDisabledPluginIDs()
                persistUninstalledPluginIDs()
                NotificationCenter.default.post(name: .oneBoardPluginsDidChange, object: pluginID)
                return true
            }
        }
        let changed = wasRemoved || disabledPluginIDs.contains(pluginID)
        disabledPluginIDs.remove(pluginID)
        persistUninstalledPluginIDs()
        persistDisabledPluginIDs()
        if !startedPluginIDs.contains(pluginID) {
            if let plugin = pluginTypesByID[pluginID] {
                unsubscribeTokens(for: pluginID)
                runEnable(for: plugin)
            }
            startedPluginIDs.insert(pluginID)
            lifecycleHandlers[pluginID]?.onEnable?()
        }
        if changed {
            NotificationCenter.default.post(name: .oneBoardPluginsDidChange, object: pluginID)
        }
        return true
    }

    @discardableResult
    public func unload(_ pluginID: String, preserveDisabledState: Bool = false) -> Bool {
        guard registeredPluginIDs.contains(pluginID) else { return false }
        if descriptorByID[pluginID]?.isCore == true {
            return false
        }
        let wasEnabled = isEnabled(pluginID)
        startedPluginIDs.remove(pluginID)
        unsubscribeTokens(for: pluginID)
        if wasEnabled {
            pluginTypesByID[pluginID]?.onDisable(registry: self)
            lifecycleHandlers[pluginID]?.onDisable?()
        }
        registeredPluginIDs.removeAll { $0 == pluginID }
        descriptors.removeAll { $0.id == pluginID }
        descriptorByID.removeValue(forKey: pluginID)
        pluginTypesByID.removeValue(forKey: pluginID)
        lifecycleHandlers.removeValue(forKey: pluginID)
        if !preserveDisabledState { disabledPluginIDs.remove(pluginID) }
        uninstalledPluginIDs.remove(pluginID)
        persistDisabledPluginIDs()
        persistUninstalledPluginIDs()
        NotificationCenter.default.post(name: .oneBoardPluginsDidChange, object: pluginID)
        return true
    }

    // MARK: - 强依赖解析与级联启停 / 卸载

    /// 返回指定插件尚未安装或尚未启用的前置强依赖（按拓扑序去重）。
    public func missingOrDisabledDependencies(for pluginID: String) -> [OneBoardPluginDescriptor] {
        let owner = canonicalID(pluginID)
        var visited: Set<String> = [owner]
        var result: [OneBoardPluginDescriptor] = []
        func collect(_ id: String) {
            guard let desc = descriptorByID[id] else { return }
            for dependency in desc.requiredPluginIDs {
                let depID = canonicalID(dependency)
                guard visited.insert(depID).inserted else { continue }
                collect(depID)
                if !isEnabled(depID), let depDesc = descriptorByID[depID] {
                    result.append(depDesc)
                }
            }
        }
        collect(owner)
        return result
    }

    /// 返回当前已启用且直接或间接强依赖 `pluginID` 的插件列表。
    public func enabledDependents(of pluginID: String) -> [OneBoardPluginDescriptor] {
        collectDependents(of: pluginID) { isEnabled($0) }
    }

    /// 返回当前已安装且直接或间接强依赖 `pluginID` 的插件列表。
    public func installedDependents(of pluginID: String) -> [OneBoardPluginDescriptor] {
        collectDependents(of: pluginID) { isInstalled($0) }
    }

    private func collectDependents(of targetID: String, matching predicate: (String) -> Bool) -> [OneBoardPluginDescriptor] {
        let owner = canonicalID(targetID)
        var visited: Set<String> = [owner]
        var result: [OneBoardPluginDescriptor] = []
        func dfs(_ id: String) {
            for desc in descriptors where desc.requiredPluginIDs.contains(where: { canonicalID($0) == id }) {
                guard visited.insert(desc.id).inserted else { continue }
                dfs(desc.id)
                if predicate(desc.id) {
                    result.append(desc)
                }
            }
        }
        dfs(owner)
        return result
    }

    /// 启用指定插件及其全部前置强依赖（若前置已卸载则一并重装）。返回被启用的插件 ID 列表。
    @discardableResult
    public func enableWithDependencies(_ pluginID: String) -> [String] {
        let pluginID = canonicalID(pluginID)
        var affected: [String] = []
        for dep in missingOrDisabledDependencies(for: pluginID) {
            if !isInstalled(dep.id) {
                if reinstallBuiltin(dep.id) { affected.append(dep.id) }
            } else if enable(dep.id) {
                affected.append(dep.id)
            }
        }
        if !isInstalled(pluginID) {
            if reinstallBuiltin(pluginID) { affected.append(pluginID) }
        } else if enable(pluginID) {
            affected.append(pluginID)
        }
        return affected
    }

    /// 禁用指定插件，并级联禁用全部强依赖它的已启用插件。返回被禁用的插件 ID 列表。
    @discardableResult
    public func disableWithDependents(_ pluginID: String) -> [String] {
        let pluginID = canonicalID(pluginID)
        if descriptorByID[pluginID]?.isCore == true { return [] }
        var affected: [String] = []
        for dependent in enabledDependents(of: pluginID) {
            if disable(dependent.id) {
                affected.append(dependent.id)
            }
        }
        if disable(pluginID) {
            affected.append(pluginID)
        }
        return affected
    }

    /// 卸载官方内置插件，并级联卸载全部强依赖它的已安装插件。返回被卸载的插件 ID 列表。
    @discardableResult
    public func uninstallBuiltinWithDependents(_ pluginID: String) -> [String] {
        // 卸载必须指定实际安装的 ID，不能通过历史别名级联移除其他模块。
        guard descriptorByID[pluginID]?.isCore == false else { return [] }
        var affected: [String] = []
        for dependent in installedDependents(of: pluginID) {
            if uninstallBuiltin(dependent.id) {
                affected.append(dependent.id)
            }
        }
        if uninstallBuiltin(pluginID) {
            affected.append(pluginID)
        }
        return affected
    }

    // MARK: - 动态系统权限聚合（仅统计已安装且已启用的插件）

    /// 返回当前已安装且已启用插件所需的系统权限并集（按枚举声明顺序稳定排序）。
    public func activeSystemPermissions() -> [AggregatedSystemPermission] {
        var requiredByKind: [OneBoardSystemPermissionKind: Bool] = [:]
        var consumersByKind: [OneBoardSystemPermissionKind: [String]] = [:]

        for descriptor in descriptors where isInstalled(descriptor.id) && isEnabled(descriptor.id) {
            for req in descriptor.systemPermissions {
                requiredByKind[req.kind] = (requiredByKind[req.kind] ?? false) || req.isRequired
                var names = consumersByKind[req.kind] ?? []
                if !names.contains(descriptor.displayName) {
                    names.append(descriptor.displayName)
                }
                consumersByKind[req.kind] = names
            }
        }

        return OneBoardSystemPermissionKind.allCases.compactMap { kind in
            guard let names = consumersByKind[kind], !names.isEmpty else { return nil }
            return AggregatedSystemPermission(
                kind: kind,
                isRequired: requiredByKind[kind] ?? false,
                consumerNames: names
            )
        }
    }

    /// 判断当前是否有任意已安装且已启用的插件需要指定系统权限。
    public func requiresSystemPermission(_ kind: OneBoardSystemPermissionKind) -> Bool {
        descriptors.contains { desc in
            isInstalled(desc.id) && isEnabled(desc.id) && desc.systemPermissions.contains { $0.kind == kind }
        }
    }

    // MARK: - 能力协议动态查询

    /// 判断指定能力协议当前是否由至少一个已安装且已启用的插件提供。
    public func isCapabilityAvailable(_ capability: OneBoardPluginCapabilityID) -> Bool {
        descriptors.contains { desc in
            isInstalled(desc.id) && isEnabled(desc.id) && desc.providedCapabilities.contains(capability)
        }
    }

    /// 返回当前提供指定能力协议的全部已安装且已启用插件。
    public func providers(for capability: OneBoardPluginCapabilityID) -> [OneBoardPluginDescriptor] {
        descriptors.filter { desc in
            isInstalled(desc.id) && isEnabled(desc.id) && desc.providedCapabilities.contains(capability)
        }
    }

    @discardableResult
    public func subscribe<Event: OneBoardDomainEvent>(
        _ eventType: Event.Type = Event.self,
        handler: @escaping @Sendable (Event) -> Void
    ) -> DomainEventBus.SubscriptionToken {
        subscribe(for: activeConfigurePluginID ?? "", eventType, handler: handler)
    }

    @discardableResult
    public func subscribe<Event: OneBoardDomainEvent>(
        for pluginID: String,
        _ eventType: Event.Type = Event.self,
        handler: @escaping @Sendable (Event) -> Void
    ) -> DomainEventBus.SubscriptionToken {
        let token = eventBus.subscribe(eventType, handler: handler)
        tokensByPluginID[pluginID, default: []].append(token)
        return token
    }

    public func resetForTesting() {
        for tokens in tokensByPluginID.values {
            for token in tokens {
                eventBus.unsubscribe(token)
            }
        }
        tokensByPluginID.removeAll()
        registeredPluginIDs.removeAll()
        descriptors.removeAll()
        descriptorByID.removeAll()
        pluginTypesByID.removeAll()
        lifecycleHandlers.removeAll()
        startedPluginIDs.removeAll()
        disabledPluginIDs.removeAll()
        uninstalledPluginIDs.removeAll()
        userDefaults.removeObject(forKey: disabledStorageKey)
        userDefaults.removeObject(forKey: uninstalledStorageKey)
        userDefaults.removeObject(forKey: finderDisabledBeforeRemovalKey)
    }

    private func runEnable(for plugin: any OneBoardFeaturePlugin.Type) {
        let previous = activeConfigurePluginID
        activeConfigurePluginID = plugin.pluginID
        defer { activeConfigurePluginID = previous }
        plugin.onEnable(registry: self)
    }

    private func unsubscribeTokens(for pluginID: String) {
        guard let tokens = tokensByPluginID.removeValue(forKey: pluginID) else { return }
        for token in tokens {
            eventBus.unsubscribe(token)
        }
    }

    // MARK: - 预设场景包与状态快照（iCloud 换机恢复 / App Group 扩展同步）

    public struct StateSnapshot: Codable, Equatable, Sendable {
        public let installedPluginIDs: [String]
        public let disabledPluginIDs: [String]
        public let updatedAt: Date

        public init(installedPluginIDs: [String], disabledPluginIDs: [String], updatedAt: Date = Date()) {
            self.installedPluginIDs = installedPluginIDs
            self.disabledPluginIDs = disabledPluginIDs
            self.updatedAt = updatedAt
        }
    }

    public struct PresetPack: Identifiable, Hashable, Sendable {
        public let id: String
        public let title: String
        public let summary: String
        public let systemImage: String
        public let pluginIDs: [String]

        public init(id: String, title: String, summary: String, systemImage: String, pluginIDs: [String]) {
            self.id = id
            self.title = title
            self.summary = summary
            self.systemImage = systemImage
            self.pluginIDs = pluginIDs
        }
    }

    public static let officialPresetPacks: [PresetPack] = [
        PresetPack(
            id: "pack.essentials",
            title: "效率基础包",
            summary: "剪贴板、截图、OCR、翻译与快捷启动器",
            systemImage: "sparkles",
            pluginIDs: [
                OneBoardPluginID.clipboard,
                OneBoardPluginID.screenshot,
                OneBoardPluginID.ocr,
                OneBoardPluginID.translation,
                OneBoardPluginID.launcher,
            ]
        ),
        PresetPack(
            id: "pack.developer",
            title: "开发增强包",
            summary: "文本与开发工具、网络抓包、网关、访达增强与 Mac 状态",
            systemImage: "hammer.fill",
            pluginIDs: [
                OneBoardPluginID.textTools,
                OneBoardPluginID.networkCapture,
                OneBoardPluginID.gateway,
                OneBoardPluginID.finderEnhancements,
                OneBoardPluginID.systemStatus,
            ]
        ),
        PresetPack(
            id: "pack.ai-workbench",
            title: "AI 工作台",
            summary: "AI 供应商、Agent 客户端与本地知识库",
            systemImage: "cpu.fill",
            pluginIDs: [
                OneBoardPluginID.aiAccounts,
                OneBoardPluginID.aiModels,
                OneBoardPluginID.localIntelligence,
                OneBoardPluginID.screenMemory,
            ]
        ),
    ]

    /// 一键安装并启用预设包中的全部插件及其强依赖。
    @discardableResult
    public func applyPresetPack(_ pack: PresetPack) -> [String] {
        var affected: [String] = []
        var visited = Set<String>()
        for pluginID in pack.pluginIDs {
            let owner = canonicalID(pluginID)
            guard registeredPluginIDs.contains(owner), visited.insert(owner).inserted else { continue }
            affected.append(contentsOf: enableWithDependencies(owner))
        }
        return Array(Set(affected)).sorted()
    }

    /// 导出当前插件安装与启停状态快照（供 iCloud 同步与换机恢复）。
    public func exportStateSnapshot() -> StateSnapshot {
        let installed = descriptors
            .filter { !$0.isCore && isInstalled($0.id) }
            .map(\.id)
            .sorted()
        let disabled = disabledPluginIDs
            .filter { !uninstalledPluginIDs.contains($0) }
            .sorted()
        return StateSnapshot(installedPluginIDs: installed, disabledPluginIDs: disabled)
    }

    /// 从状态快照恢复插件安装与启停状态。
    public func applyStateSnapshot(_ snapshot: StateSnapshot) {
        let original = Set(snapshot.installedPluginIDs)
        var installedSet = Set(original.map { canonicalID($0) })
        var disabledSet = Set(snapshot.disabledPluginIDs)
        // 快照明确包含新 ID 时以其开关为准。纯旧快照按实际提供方合并，避免意外启用。
        for old in snapshot.disabledPluginIDs {
            let owner = canonicalID(old)
            if !original.contains(owner), original.contains(old) || old == OneBoardPluginID.screenMemoryClipboard {
                disabledSet.insert(owner)
            }
        }
        // 旧快照无法区分未安装和未拆分，不据此重新开启采集。
        if installedSet.contains(OneBoardPluginID.localIntelligence),
           !installedSet.contains(OneBoardPluginID.screenMemory), isInstalled(OneBoardPluginID.screenMemory) {
            installedSet.insert(OneBoardPluginID.screenMemory)
            if !isEnabled(OneBoardPluginID.screenMemory) || disabledSet.contains(OneBoardPluginID.localIntelligence) {
                disabledSet.insert(OneBoardPluginID.screenMemory)
            }
        }
        for desc in descriptors where !desc.isCore {
            if installedSet.contains(desc.id) {
                if !isInstalled(desc.id) {
                    _ = reinstallBuiltin(desc.id)
                }
                _ = setEnabled(!disabledSet.contains(desc.id), for: desc.id)
            } else if isInstalled(desc.id) {
                _ = uninstallBuiltin(desc.id)
            }
        }
    }

    /// 将当前已启用的插件 ID 同步到 App Group，供 FinderSync / FolderPreview / Widgets 扩展读取门控。
    public func syncEnabledPluginIDsToAppGroup(suiteName: String? = nil) {
        // Only the application registry owns the Finder extension's live state.
        guard let suiteName = suiteName ?? (self === Self.shared ? "group.com.oneboard.mac" : nil) else { return }
        guard let sharedDefaults = UserDefaults(suiteName: suiteName) else { return }
        let enabledIDs = registeredPluginIDs.filter { isInstalled($0) && isEnabled($0) }.sorted()
        sharedDefaults.set(enabledIDs, forKey: "oneboard.plugins.enabled_ids")
    }

    private func persistDisabledPluginIDs() {
        let sorted = disabledPluginIDs.sorted()
        userDefaults.set(sorted, forKey: disabledStorageKey)
        syncEnabledPluginIDsToAppGroup()
    }

    private func persistUninstalledPluginIDs() {
        let sorted = uninstalledPluginIDs.sorted()
        userDefaults.set(sorted, forKey: uninstalledStorageKey)
        syncEnabledPluginIDsToAppGroup()
    }
}
