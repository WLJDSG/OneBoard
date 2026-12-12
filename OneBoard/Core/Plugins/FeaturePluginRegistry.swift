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
    public static let textTools = "com.oneboard.plugin.text-tools"
    public static let todo = "com.oneboard.plugin.todo"
    public static let calendar = "com.oneboard.plugin.calendar"
    public static let fileStaging = "com.oneboard.plugin.file-staging"
    public static let mouseScrolling = "com.oneboard.plugin.mouse-scrolling"
    public static let systemStatus = "com.oneboard.plugin.system-status"
    public static let gateway = "com.oneboard.plugin.gateway"
    public static let appUninstaller = "com.oneboard.plugin.app-uninstaller"
    public static let aiModels = "com.oneboard.plugin.ai-models"
    public static let aiAccounts = "com.oneboard.plugin.ai-accounts"
    public static let networkCapture = "com.oneboard.plugin.network-capture"
    public static let screenshot = "com.oneboard.plugin.screenshot"
    public static let screenRecording = "com.oneboard.plugin.screen-recording"
    public static let localIntelligence = "com.oneboard.plugin.local-intelligence"
    public static let screenMemoryClipboard = "com.oneboard.plugin.screen-memory-clipboard"
}

/// 插件元数据描述：定义插件展示信息、所属分类以及是否属于不可关闭的微内核本体。
public struct OneBoardPluginDescriptor: Identifiable, Hashable, Sendable {
    public let id: String
    public let displayName: String
    public let summary: String
    public let category: OneBoardPluginCategory
    public let systemImage: String
    public let isCore: Bool
    public let defaultEnabled: Bool

    public init(
        id: String,
        displayName: String,
        summary: String = "",
        category: OneBoardPluginCategory = .dailyTools,
        systemImage: String = "puzzlepiece.extension.fill",
        isCore: Bool = false,
        defaultEnabled: Bool = true
    ) {
        self.id = id
        self.displayName = displayName
        self.summary = summary
        self.category = category
        self.systemImage = systemImage
        self.isCore = isCore
        self.defaultEnabled = defaultEnabled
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

    public func isInstalled(_ pluginID: String) -> Bool {
        if descriptorByID[pluginID]?.isCore == true {
            return true
        }
        return registeredPluginIDs.contains(pluginID) && !uninstalledPluginIDs.contains(pluginID)
    }

    public func isEnabled(_ pluginID: String) -> Bool {
        if descriptorByID[pluginID]?.isCore == true {
            return true
        }
        if uninstalledPluginIDs.contains(pluginID) {
            return false
        }
        return !disabledPluginIDs.contains(pluginID)
    }

    public func descriptor(for pluginID: String) -> OneBoardPluginDescriptor? {
        descriptorByID[pluginID]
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
        onEnable: (@MainActor () -> Void)? = nil,
        onDisable: (@MainActor () -> Void)? = nil
    ) {
        let id = descriptor.id
        guard !registeredPluginIDs.contains(id) else { return }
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
    }

    @discardableResult
    public func setEnabled(_ enabled: Bool, for pluginID: String) -> Bool {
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

    /// 重新安装官方内置插件并立即启用。
    @discardableResult
    public func reinstallBuiltin(_ pluginID: String) -> Bool {
        guard registeredPluginIDs.contains(pluginID) else { return false }
        let changed = uninstalledPluginIDs.remove(pluginID) != nil || disabledPluginIDs.remove(pluginID) != nil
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
    public func unload(_ pluginID: String) -> Bool {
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
        disabledPluginIDs.remove(pluginID)
        uninstalledPluginIDs.remove(pluginID)
        persistDisabledPluginIDs()
        persistUninstalledPluginIDs()
        NotificationCenter.default.post(name: .oneBoardPluginsDidChange, object: pluginID)
        return true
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

    private func persistDisabledPluginIDs() {
        let sorted = disabledPluginIDs.sorted()
        userDefaults.set(sorted, forKey: disabledStorageKey)
    }

    private func persistUninstalledPluginIDs() {
        let sorted = uninstalledPluginIDs.sorted()
        userDefaults.set(sorted, forKey: uninstalledStorageKey)
    }
}
