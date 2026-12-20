import AppKit
import Combine
import Foundation

/// 可更新插件描述：记录当前已安装版本与市场最新版本。
public struct AvailablePluginUpdate: Identifiable, Equatable, Sendable {
    public var id: String { item.id }
    public let installedVersion: String
    public let item: OneBoardMarketplaceItem

    public init(installedVersion: String, item: OneBoardMarketplaceItem) {
        self.installedVersion = installedVersion
        self.item = item
    }
}

/// 批量插件更新结果。
public struct BatchPluginUpdateResult: Sendable {
    public let updatedNames: [String]
    public let failed: [(name: String, error: String)]
    public let requiresRestart: Bool
}

/// 外部插件安装、开发者热重载、运行时日志、安全模式与市场索引管理器。
@MainActor
public final class InstalledPluginStore: ObservableObject {
    public static let shared = InstalledPluginStore()

    @Published public private(set) var installedPlugins: [InstalledPluginRecord] = []
    @Published public private(set) var logs: [OneBoardPluginLogEntry] = []
    @Published public private(set) var marketplaceCatalog: OneBoardMarketplaceCatalog
    @Published public private(set) var marketplaceSources: [OneBoardMarketplaceSource] = []
    @Published public private(set) var thirdPartyCatalogItems: [OneBoardMarketplaceItem] = []
    @Published public private(set) var isSafeMode = false
    @Published public private(set) var isRefreshingMarketplace = false
    @Published public private(set) var hasAttemptedOfficialRefresh = false
    @Published public private(set) var lastMarketplaceError: String?

    public var hostBridge = OneBoardPluginHostBridge()
    public var nativeHostContext: OneBoardPluginHostContext?
    public var officialPublicKeyBase64: String?
    public let pluginsRootURL: URL

    private let registry: FeaturePluginRegistry
    private let userDefaults: UserDefaults
    private let devLinksStorageKey: String
    private let marketplaceURLStorageKey = "oneboard.plugins.marketplace_url"
    private let marketplaceSourcesStorageKey = "oneboard.plugins.marketplace_sources"
    private let defaultStarterSeededKey = "oneboard.plugins.default_starter_seeded_v1"
    private var isSeedingDefaultStarterPlugins = false
    @Published public private(set) var downloadingPluginIDs: Set<String> = []
    @Published public private(set) var pendingRestartPluginIDs: Set<String> = []
    @Published public private(set) var isUpdatingAllPlugins = false
    @Published public private(set) var starterSeedingActive = false
    @Published public private(set) var starterSeedingTotal = 0
    @Published public private(set) var starterSeedingCompleted = 0
    @Published public private(set) var starterSeedingError: String? = nil

    /// 首次安装默认预装的基础效率外部插件（不含始终内置的访达增强）。
    public static let defaultStarterPluginIDs: [String] = [
        OneBoardPluginID.screenshot,
        OneBoardPluginID.clipboard,
        OneBoardPluginID.fileStaging,
        OneBoardPluginID.launcher,
        OneBoardPluginID.appUninstaller,
    ]

    private var runtimes: [String: JSPluginRuntime] = [:]
    private var helperRuntimes: [String: HostManagedHelperRuntime] = [:]
    private var nativeRuntimes: [String: NativeBundlePluginRuntime] = [:]
    private var revokedPluginIDs: Set<String>
    private var cachedThirdPartyItemsBySource: [String: [OneBoardMarketplaceItem]] = [:]

    public static let officialMarketplaceRepo = "WLJDSG/OneBoard-Plugins"

    public static var defaultOfficialMarketplaceURLString: String {
        if let configured = Bundle.main.infoDictionary?["OneBoardPluginMarketplaceURL"] as? String,
           !configured.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return configured.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        var components = URLComponents()
        components.scheme = "https"
        components.host = "github.com"
        components.path = "/\(officialMarketplaceRepo)/releases/latest/download/catalog.json"
        return components.string ?? ""
    }

    public var marketplaceIndexURLString: String {
        get {
            let saved = userDefaults.string(forKey: marketplaceURLStorageKey)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return saved.isEmpty ? Self.defaultOfficialMarketplaceURLString : saved
        }
        set {
            let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            userDefaults.set(trimmed, forKey: marketplaceURLStorageKey)
            if let idx = marketplaceSources.firstIndex(where: { $0.isOfficial }) {
                marketplaceSources[idx].urlString = trimmed.isEmpty ? Self.defaultOfficialMarketplaceURLString : trimmed
            }
        }
    }

    public init(
        pluginsRootURL: URL? = nil,
        registry: FeaturePluginRegistry? = nil,
        userDefaults: UserDefaults = .standard,
        devLinksStorageKey: String = "oneboard.plugins.developer_links",
        officialPublicKeyBase64: String? = Bundle.main.infoDictionary?["OneBoardPluginMarketplacePublicKey"] as? String
    ) {
        #if ONEBOARD_MAC_APP_STORE
        self.pluginsRootURL = Bundle.main.bundleURL.appendingPathComponent("Contents/PlugIns", isDirectory: true)
        #else
        if let pluginsRootURL {
            self.pluginsRootURL = pluginsRootURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSTemporaryDirectory())
            self.pluginsRootURL = appSupport.appendingPathComponent("OneBoard/Plugins", isDirectory: true)
        }
        #endif
        self.registry = registry ?? .shared
        self.userDefaults = userDefaults
        self.devLinksStorageKey = devLinksStorageKey
        self.officialPublicKeyBase64 = officialPublicKeyBase64
        #if ONEBOARD_MAC_APP_STORE
        self.marketplaceCatalog = Self.defaultMarketplaceCatalog()
        self.revokedPluginIDs = []
        self.marketplaceSources = []
        #else
        let cacheURL = self.pluginsRootURL.appendingPathComponent("marketplace-cache.json")
        let catalog: OneBoardMarketplaceCatalog
        if let cachedData = try? Data(contentsOf: cacheURL),
           let cached = try? JSONDecoder().decode(OneBoardMarketplaceCatalog.self, from: cachedData) {
            catalog = cached
        } else {
            catalog = Self.defaultMarketplaceCatalog()
        }
        self.marketplaceCatalog = catalog
        self.revokedPluginIDs = Set(catalog.revoked)
        let savedOfficialURL = userDefaults.string(forKey: marketplaceURLStorageKey)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let officialURLString = savedOfficialURL.isEmpty ? Self.defaultOfficialMarketplaceURLString : savedOfficialURL
        self.marketplaceSources = Self.loadMarketplaceSources(
            from: userDefaults,
            key: marketplaceSourcesStorageKey,
            officialURLString: officialURLString,
            officialCount: catalog.plugins.count
        )
        self.loadCachedThirdPartySources()
        #endif
    }

    public func bootstrap(safeMode: Bool = false) {
        self.isSafeMode = safeMode
        #if !ONEBOARD_MAC_APP_STORE
        try? FileManager.default.createDirectory(at: pluginsRootURL, withIntermediateDirectories: true)
        #endif
        installedPlugins.removeAll()

        if safeMode {
            appendLog(OneBoardPluginLogEntry(pluginID: "host", level: "warn", message: "Safe mode active: skipped external plugins"))
            return
        }

        if let contents = try? FileManager.default.contentsOfDirectory(
            at: pluginsRootURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) {
            for dirURL in contents {
                var isDir: ObjCBool = false
                guard FileManager.default.fileExists(atPath: dirURL.path, isDirectory: &isDir), isDir.boolValue else { continue }
                guard dirURL.lastPathComponent != "sources" else { continue }
                _ = try? loadPlugin(from: dirURL, isDeveloperLink: false, notifyChange: false)
            }
        }

        #if !ONEBOARD_MAC_APP_STORE
        let devPaths = userDefaults.stringArray(forKey: devLinksStorageKey) ?? []
        for path in devPaths {
            let dirURL = URL(fileURLWithPath: path, isDirectory: true)
            guard FileManager.default.fileExists(atPath: dirURL.path) else { continue }
            _ = try? loadPlugin(from: dirURL, isDeveloperLink: true, notifyChange: false)
        }
        #endif
    }

    /// 首次启动按需从官方市场自动下载安装基础效率插件（用户卸载后不会重复强制安装）。
    public func seedDefaultStarterPluginsIfNeeded(forceRetry: Bool = false) {
        #if ONEBOARD_MAC_APP_STORE
        return
        #else
        guard !isSafeMode, !isSeedingDefaultStarterPlugins else { return }
        if !forceRetry {
            guard !userDefaults.bool(forKey: defaultStarterSeededKey) else { return }
        }
        let missing = Self.defaultStarterPluginIDs.filter { pluginID in
            !registry.uninstalledPluginIDs.contains(pluginID)
                && !installedPlugins.contains(where: { $0.id == pluginID })
        }
        if missing.isEmpty {
            userDefaults.set(true, forKey: defaultStarterSeededKey)
            starterSeedingActive = false
            starterSeedingError = nil
            return
        }

        isSeedingDefaultStarterPlugins = true
        starterSeedingActive = true
        starterSeedingTotal = missing.count
        starterSeedingCompleted = 0
        starterSeedingError = nil

        Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                self.isSeedingDefaultStarterPlugins = false
                self.starterSeedingActive = false
            }
            await self.refreshOfficialMarketplace()
            var installedAll = true
            var lastError: String?
            for pluginID in missing {
                guard !self.registry.uninstalledPluginIDs.contains(pluginID),
                      !self.installedPlugins.contains(where: { $0.id == pluginID }) else {
                    self.starterSeedingCompleted += 1
                    continue
                }
                guard let item = self.marketplaceCatalog.plugins.first(where: { $0.id == pluginID }) else {
                    installedAll = false
                    lastError = lastError ?? self.lastMarketplaceError ?? "未在官方市场找到基础插件"
                    continue
                }
                do {
                    _ = try await self.installMarketplaceItemAsync(item)
                    self.starterSeedingCompleted += 1
                } catch {
                    installedAll = false
                    lastError = lastError ?? error.localizedDescription
                }
            }
            if installedAll {
                self.userDefaults.set(true, forKey: self.defaultStarterSeededKey)
                self.starterSeedingError = nil
            } else {
                self.starterSeedingError = lastError ?? "部分基础插件安装失败"
            }
        }
        #endif
    }

    public func dismissStarterSeedingError() {
        starterSeedingError = nil
    }

    /// 轻量引导：仅加载指定插件 ID（用于独立截图子进程等低内存运行时按需挂载原生插件）。
    public func bootstrapOnly(pluginIDs: Set<String>) {
        guard !pluginIDs.isEmpty else { return }
        #if !ONEBOARD_MAC_APP_STORE
        try? FileManager.default.createDirectory(at: pluginsRootURL, withIntermediateDirectories: true)
        #endif

        func loadIfTargeted(from dirURL: URL, isDeveloperLink: Bool) {
            #if ONEBOARD_MAC_APP_STORE
            let manifestURL = dirURL.appendingPathComponent("Contents/Resources/manifest.json")
            #else
            let manifestURL = dirURL.appendingPathComponent("manifest.json")
            #endif
            guard let data = try? Data(contentsOf: manifestURL),
                  let manifest = try? JSONDecoder().decode(OneBoardPluginManifest.self, from: data),
                  pluginIDs.contains(manifest.id) else {
                return
            }
            _ = try? loadPlugin(from: dirURL, isDeveloperLink: isDeveloperLink, notifyChange: false)
        }

        if let contents = try? FileManager.default.contentsOfDirectory(
            at: pluginsRootURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) {
            for dirURL in contents {
                var isDir: ObjCBool = false
                guard FileManager.default.fileExists(atPath: dirURL.path, isDirectory: &isDir), isDir.boolValue else { continue }
                guard dirURL.lastPathComponent != "sources" else { continue }
                loadIfTargeted(from: dirURL, isDeveloperLink: false)
            }
        }

        #if !ONEBOARD_MAC_APP_STORE
        let devPaths = userDefaults.stringArray(forKey: devLinksStorageKey) ?? []
        for path in devPaths {
            let dirURL = URL(fileURLWithPath: path, isDirectory: true)
            guard FileManager.default.fileExists(atPath: dirURL.path) else { continue }
            loadIfTargeted(from: dirURL, isDeveloperLink: true)
        }
        #endif
    }

    public func applyMarketplaceCatalog(_ catalog: OneBoardMarketplaceCatalog, saveCache: Bool = true) {
        #if !ONEBOARD_MAC_APP_STORE
        marketplaceCatalog = catalog
        revokedPluginIDs = Set(catalog.revoked)
        lastMarketplaceError = nil
        if let idx = marketplaceSources.firstIndex(where: { $0.isOfficial }) {
            marketplaceSources[idx].pluginCount = catalog.plugins.count
            marketplaceSources[idx].lastUpdatedAt = Date()
            marketplaceSources[idx].lastError = nil
        }
        for revokedID in revokedPluginIDs where isInstalled(revokedID) {
            registry.disable(revokedID)
            runtimes[revokedID]?.dispose()
            runtimes.removeValue(forKey: revokedID)
            helperRuntimes[revokedID]?.stop()
            helperRuntimes.removeValue(forKey: revokedID)
            appendLog(OneBoardPluginLogEntry(pluginID: revokedID, level: "warn", message: "Auto-disabled revoked plugin \(revokedID)"))
        }
        if saveCache {
            try? FileManager.default.createDirectory(at: pluginsRootURL, withIntermediateDirectories: true)
            if let data = try? JSONEncoder().encode(catalog) {
                try? data.write(to: pluginsRootURL.appendingPathComponent("marketplace-cache.json"), options: .atomic)
            }
        }
        #endif
    }

    public func refreshMarketplace(from url: URL) async {
        #if ONEBOARD_MAC_APP_STORE
        return
        #else
        isRefreshingMarketplace = true
        hasAttemptedOfficialRefresh = true
        lastMarketplaceError = nil
        defer { isRefreshingMarketplace = false }
        do {
            let data = try await fetchData(from: url)
            let catalog = try JSONDecoder().decode(OneBoardMarketplaceCatalog.self, from: data)
            applyMarketplaceCatalog(catalog, saveCache: true)
            rebuildThirdPartyCatalogItems()
            appendLog(OneBoardPluginLogEntry(pluginID: "marketplace", level: "info", message: "Refreshed official catalog (\(catalog.plugins.count) plugins)"))
        } catch {
            if let idx = marketplaceSources.firstIndex(where: { $0.isOfficial }) {
                marketplaceSources[idx].lastError = error.localizedDescription
            }
            lastMarketplaceError = error.localizedDescription
            appendLog(OneBoardPluginLogEntry(pluginID: "marketplace", level: "error", message: "Refresh failed: \(error.localizedDescription)"))
        }
        #endif
    }

    public func refreshOfficialMarketplace() async {
        #if ONEBOARD_MAC_APP_STORE
        return
        #else
        guard let url = URL(string: marketplaceIndexURLString) else {
            let err = OneBoardPluginValidationError.emptyField("marketplace_url").localizedDescription
            if let idx = marketplaceSources.firstIndex(where: { $0.isOfficial }) {
                marketplaceSources[idx].lastError = err
            }
            lastMarketplaceError = err
            return
        }
        await refreshMarketplace(from: url)
        #endif
    }

    /// 添加自定义三方插件市场源并立即拉取索引。
    @discardableResult
    public func addMarketplaceSource(name: String, urlString: String) async throws -> OneBoardMarketplaceSource {
        #if ONEBOARD_MAC_APP_STORE
        throw CocoaError(.featureUnsupported)
        #else
        let trimmedURL = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmedURL), ["https", "http", "file"].contains(url.scheme?.lowercased() ?? "") else {
            throw OneBoardPluginValidationError.emptyField("marketplace_url")
        }
        let resolvedName = name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? (url.host ?? "三方插件市场")
            : name.trimmingCharacters(in: .whitespacesAndNewlines)
        var source = OneBoardMarketplaceSource(name: resolvedName, urlString: trimmedURL, isOfficial: false, isEnabled: true)
        if let existingIdx = marketplaceSources.firstIndex(where: { !$0.isOfficial && $0.urlString == trimmedURL }) {
            source = marketplaceSources[existingIdx]
            source.name = resolvedName
            source.isEnabled = true
            marketplaceSources[existingIdx] = source
        } else {
            marketplaceSources.append(source)
        }
        persistMarketplaceSources()
        await refreshMarketplaceSource(id: source.id)
        if let updated = marketplaceSources.first(where: { $0.id == source.id }) {
            return updated
        }
        return source
        #endif
    }

    public func removeMarketplaceSource(id: String) {
        guard id != OneBoardMarketplaceSource.officialID else { return }
        marketplaceSources.removeAll { $0.id == id }
        cachedThirdPartyItemsBySource.removeValue(forKey: id)
        let cacheFile = sourceCacheURL(for: id)
        try? FileManager.default.removeItem(at: cacheFile)
        persistMarketplaceSources()
        rebuildThirdPartyCatalogItems()
    }

    public func setMarketplaceSourceEnabled(id: String, enabled: Bool) {
        guard id != OneBoardMarketplaceSource.officialID,
              let idx = marketplaceSources.firstIndex(where: { $0.id == id }) else { return }
        marketplaceSources[idx].isEnabled = enabled
        persistMarketplaceSources()
        rebuildThirdPartyCatalogItems()
    }

    public func refreshMarketplaceSource(id: String) async {
        #if ONEBOARD_MAC_APP_STORE
        return
        #else
        guard let idx = marketplaceSources.firstIndex(where: { $0.id == id }) else { return }
        let source = marketplaceSources[idx]
        if source.isOfficial {
            await refreshOfficialMarketplace()
            return
        }
        guard let url = URL(string: source.urlString) else { return }
        isRefreshingMarketplace = true
        defer { isRefreshingMarketplace = false }
        do {
            let data = try await fetchData(from: url)
            let catalog = try JSONDecoder().decode(OneBoardMarketplaceCatalog.self, from: data)
            let tagged: [OneBoardMarketplaceItem] = catalog.plugins.map { item in
                OneBoardMarketplaceItem(
                    id: item.id,
                    name: item.name,
                    version: item.version,
                    pluginApiVersion: item.pluginApiVersion,
                    author: item.author,
                    summary: item.summary,
                    category: item.category,
                    categoryName: item.categoryName,
                    kind: item.kind,
                    icon: item.icon,
                    sizeLabel: item.sizeLabel,
                    verified: false,
                    permissions: item.permissions,
                    requiredPluginIDs: item.requiredPluginIDs,
                    systemPermissions: item.systemPermissions,
                    providedCapabilities: item.providedCapabilities,
                    optionalCapabilities: item.optionalCapabilities,
                    bundledScript: item.bundledScript,
                    downloadURL: item.downloadURL,
                    arm64DownloadURL: item.arm64DownloadURL,
                    x86_64DownloadURL: item.x86_64DownloadURL,
                    sha256: item.sha256,
                    arm64Sha256: item.arm64Sha256,
                    x86_64Sha256: item.x86_64Sha256,
                    signature: item.signature,
                    expectedTeamID: item.expectedTeamID,
                    sourceID: source.id,
                    sourceName: source.name
                )
            }
            cachedThirdPartyItemsBySource[source.id] = tagged
            saveThirdPartySourceCache(tagged, for: source.id)
            if let currentIdx = marketplaceSources.firstIndex(where: { $0.id == source.id }) {
                marketplaceSources[currentIdx].pluginCount = tagged.count
                marketplaceSources[currentIdx].lastUpdatedAt = Date()
                marketplaceSources[currentIdx].lastError = nil
            }
            persistMarketplaceSources()
            rebuildThirdPartyCatalogItems()
            appendLog(OneBoardPluginLogEntry(pluginID: "marketplace", level: "info", message: "Refreshed source \(source.name) (\(tagged.count) plugins)"))
        } catch {
            if let currentIdx = marketplaceSources.firstIndex(where: { $0.id == source.id }) {
                marketplaceSources[currentIdx].lastError = error.localizedDescription
            }
            persistMarketplaceSources()
            lastMarketplaceError = error.localizedDescription
            appendLog(OneBoardPluginLogEntry(pluginID: "marketplace", level: "error", message: "Source \(source.name) failed: \(error.localizedDescription)"))
        }
        #endif
    }

    public func refreshAllMarketplaceSources() async {
        #if ONEBOARD_MAC_APP_STORE
        return
        #else
        for source in marketplaceSources where source.isEnabled {
            await refreshMarketplaceSource(id: source.id)
        }
        #endif
    }

    /// 首次进入插件市场或本地索引为空时自动拉取启用的市场源，避免重复请求。
    public func refreshOfficialMarketplaceIfNeeded() async {
        #if ONEBOARD_MAC_APP_STORE
        return
        #else
        guard !isRefreshingMarketplace else { return }
        guard !hasAttemptedOfficialRefresh || marketplaceCatalog.plugins.isEmpty else { return }
        hasAttemptedOfficialRefresh = true
        await refreshAllMarketplaceSources()
        #endif
    }

    /// 比较版本号大小（忽略前导 `v`/`V` 与预发布后缀）。
    public static func isVersion(_ candidate: String, newerThan current: String) -> Bool {
        func segments(_ raw: String) -> [Int] {
            var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if s.hasPrefix("v") || s.hasPrefix("V") {
                s.removeFirst()
            }
            if let dash = s.firstIndex(of: "-") {
                s = String(s[..<dash])
            }
            if let plus = s.firstIndex(of: "+") {
                s = String(s[..<plus])
            }
            return s.split(separator: ".").map { Int($0) ?? 0 }
        }
        let lhs = segments(candidate)
        let rhs = segments(current)
        let count = max(lhs.count, rhs.count)
        for idx in 0..<count {
            let l = idx < lhs.count ? lhs[idx] : 0
            let r = idx < rhs.count ? rhs[idx] : 0
            if l != r {
                return l > r
            }
        }
        return false
    }

    /// 查询指定插件是否有可用更新（排除本地开发者链接插件）。
    public func availableUpdate(for pluginID: String) -> AvailablePluginUpdate? {
        guard let record = installedPlugins.first(where: { $0.id == pluginID && !$0.isDeveloperLink }) else {
            return nil
        }
        let item = marketplaceCatalog.plugins.first(where: { $0.id == pluginID })
            ?? thirdPartyCatalogItems.first(where: { $0.id == pluginID })
        guard let item, Self.isVersion(item.version, newerThan: record.manifest.version) else {
            return nil
        }
        return AvailablePluginUpdate(installedVersion: record.manifest.version, item: item)
    }

    /// 返回所有可更新的已安装插件列表。
    public var availableUpdates: [AvailablePluginUpdate] {
        installedPlugins
            .compactMap { availableUpdate(for: $0.id) }
            .sorted { $0.item.name.localizedStandardCompare($1.item.name) == .orderedAscending }
    }

    /// 一键更新全部有新版本的已安装插件。
    public func updateAllAvailablePlugins() async -> BatchPluginUpdateResult {
        guard !isUpdatingAllPlugins else {
            return BatchPluginUpdateResult(updatedNames: [], failed: [], requiresRestart: !pendingRestartPluginIDs.isEmpty)
        }
        isUpdatingAllPlugins = true
        defer { isUpdatingAllPlugins = false }

        let updates = availableUpdates
        var updatedNames: [String] = []
        var failed: [(name: String, error: String)] = []
        for update in updates {
            do {
                let record = try await installMarketplaceItemAsync(update.item)
                updatedNames.append(record.manifest.name)
            } catch {
                failed.append((name: update.item.name, error: error.localizedDescription))
            }
        }
        return BatchPluginUpdateResult(
            updatedNames: updatedNames,
            failed: failed,
            requiresRestart: !pendingRestartPluginIDs.isEmpty
        )
    }

    /// 按市场源 ID 返回对应的插件列表，供界面按源独立展示与动态提取分类。
    public func items(forSourceID sourceID: String) -> [OneBoardMarketplaceItem] {
        if sourceID == OneBoardMarketplaceSource.officialID {
            return marketplaceCatalog.plugins
        }
        return cachedThirdPartyItemsBySource[sourceID] ?? []
    }

    /// 解析单个三方插件的远端 manifest.json 或 .js 脚本地址，返回待确认安装的市场条目。
    public func fetchRemotePluginPreview(from url: URL) async throws -> OneBoardMarketplaceItem {
        #if ONEBOARD_MAC_APP_STORE
        throw CocoaError(.featureUnsupported)
        #else
        let data = try await fetchData(from: url)
        if url.pathExtension.lowercased() == "js" {
            let script = String(data: data, encoding: .utf8) ?? ""
            let baseName = url.deletingPathExtension().lastPathComponent
            let sanitized = baseName.lowercased().replacingOccurrences(of: "[^a-z0-9-]", with: "-", options: .regularExpression)
            let pluginID = "thirdparty.url.\(sanitized.isEmpty ? "plugin" : sanitized)"
            return OneBoardMarketplaceItem(
                id: pluginID,
                name: baseName.isEmpty ? "三方脚本插件" : baseName,
                version: "1.0.0",
                author: url.host ?? "第三方来源",
                summary: url.absoluteString,
                category: .developer,
                kind: .js,
                icon: "puzzlepiece.extension.fill",
                sizeLabel: "\(max(1, data.count / 1024)) KB",
                verified: false,
                permissions: [.launcherCommands],
                bundledScript: script,
                downloadURL: url.absoluteString,
                sourceID: "thirdparty.direct",
                sourceName: url.host ?? "直链安装"
            )
        }
        let manifest = try JSONDecoder().decode(OneBoardPluginManifest.self, from: data)
        try OneBoardPluginManifestValidator.validate(manifest)
        let entryURL = URL(string: manifest.entry, relativeTo: url.deletingLastPathComponent())?.absoluteURL
        var resolvedScript: String?
        var sizeBytes = data.count
        if let entryURL {
            let entryData = try await fetchData(from: entryURL)
            resolvedScript = String(data: entryData, encoding: .utf8)
            sizeBytes = entryData.count
        }
        return OneBoardMarketplaceItem(
            id: manifest.id,
            name: manifest.name,
            version: manifest.version,
            author: manifest.author ?? (url.host ?? "第三方开发者"),
            summary: manifest.summary ?? url.absoluteString,
            category: manifest.category ?? .developer,
            kind: manifest.kind,
            icon: manifest.icon ?? "puzzlepiece.extension.fill",
            sizeLabel: "\(max(1, sizeBytes / 1024)) KB",
            verified: false,
            permissions: manifest.permissions,
            bundledScript: resolvedScript,
            downloadURL: entryURL?.absoluteString ?? url.absoluteString,
            sha256: manifest.sha256,
            signature: manifest.signature,
            sourceID: "thirdparty.direct",
            sourceName: url.host ?? "直链安装"
        )
        #endif
    }

    /// 统一拉取索引/插件资源：网络地址走 URLSession 并禁用本地缓存校验 HTTP 状态码，本地 file:// 索引直接读盘。
    private func fetchData(from url: URL) async throws -> Data {
        if url.isFileURL {
            return try Data(contentsOf: url)
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60)
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw NSError(
                domain: "OneBoardMarketplace",
                code: http.statusCode,
                userInfo: [NSLocalizedDescriptionKey: "HTTP \(http.statusCode)"]
            )
        }
        return data
    }

    private func sourceCacheURL(for sourceID: String) -> URL {
        let dir = pluginsRootURL.appendingPathComponent("sources", isDirectory: true)
        return dir.appendingPathComponent("\(sourceID).json")
    }

    private func saveThirdPartySourceCache(_ items: [OneBoardMarketplaceItem], for sourceID: String) {
        let dir = pluginsRootURL.appendingPathComponent("sources", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(items) {
            try? data.write(to: sourceCacheURL(for: sourceID), options: .atomic)
        }
    }

    private func loadCachedThirdPartySources() {
        for source in marketplaceSources where !source.isOfficial {
            let url = sourceCacheURL(for: source.id)
            if let data = try? Data(contentsOf: url),
               let items = try? JSONDecoder().decode([OneBoardMarketplaceItem].self, from: data) {
                cachedThirdPartyItemsBySource[source.id] = items
            }
        }
        rebuildThirdPartyCatalogItems()
    }

    private func rebuildThirdPartyCatalogItems() {
        var merged: [OneBoardMarketplaceItem] = []
        var seen = Set(marketplaceCatalog.plugins.map(\.id))
        for source in marketplaceSources where !source.isOfficial && source.isEnabled {
            for item in cachedThirdPartyItemsBySource[source.id] ?? [] {
                if seen.insert(item.id).inserted {
                    merged.append(item)
                }
            }
        }
        thirdPartyCatalogItems = merged
    }

    private func persistMarketplaceSources() {
        let customOnly = marketplaceSources.filter { !$0.isOfficial }
        if let data = try? JSONEncoder().encode(customOnly) {
            userDefaults.set(data, forKey: marketplaceSourcesStorageKey)
        }
    }

    private static func loadMarketplaceSources(
        from defaults: UserDefaults,
        key: String,
        officialURLString: String,
        officialCount: Int
    ) -> [OneBoardMarketplaceSource] {
        let official = OneBoardMarketplaceSource(
            id: OneBoardMarketplaceSource.officialID,
            name: "OneBoard 官方市场",
            urlString: officialURLString,
            isOfficial: true,
            isEnabled: true,
            pluginCount: officialCount
        )
        guard let data = defaults.data(forKey: key),
              let saved = try? JSONDecoder().decode([OneBoardMarketplaceSource].self, from: data) else {
            return [official]
        }
        return [official] + saved.filter { !$0.isOfficial }
    }

    @discardableResult
    public func installMarketplaceItemAsync(_ item: OneBoardMarketplaceItem) async throws -> InstalledPluginRecord {
        #if ONEBOARD_MAC_APP_STORE
        throw CocoaError(.featureUnsupported)
        #else
        downloadingPluginIDs.insert(item.id)
        defer { downloadingPluginIDs.remove(item.id) }

        if let urlString = item.resolvedDownloadURL, let url = URL(string: urlString), item.bundledScript == nil {
            let data = try await fetchData(from: url)
            let lowerPath = url.path.lowercased()
            if lowerPath.hasSuffix(".zip") || lowerPath.hasSuffix(".obplugin") || item.kind == .nativeBundle || item.kind == .helper {
                try verifyArchivePackage(data: data, item: item)
                let (stagingRoot, packageRoot) = try await Self.extractArchiveOffMainActor(data: data)
                defer { try? FileManager.default.removeItem(at: stagingRoot) }
                return try finalizeExtractedArchive(packageRoot: packageRoot, item: item)
            }
            let script = String(data: data, encoding: .utf8) ?? ""
            let resolved = OneBoardMarketplaceItem(
                id: item.id,
                name: item.name,
                version: item.version,
                pluginApiVersion: item.pluginApiVersion,
                author: item.author,
                summary: item.summary,
                category: item.category,
                kind: item.kind,
                icon: item.icon,
                sizeLabel: item.sizeLabel,
                verified: item.verified,
                permissions: item.permissions,
                requiredPluginIDs: item.requiredPluginIDs,
                systemPermissions: item.systemPermissions,
                providedCapabilities: item.providedCapabilities,
                optionalCapabilities: item.optionalCapabilities,
                bundledScript: script,
                downloadURL: item.resolvedDownloadURL,
                sha256: item.resolvedSHA256,
                signature: item.signature,
                expectedTeamID: item.expectedTeamID,
                sourceID: item.sourceID,
                sourceName: item.sourceName
            )
            return try installMarketplaceItem(resolved)
        }
        return try installMarketplaceItem(item)
        #endif
    }

    private func verifyArchivePackage(data: Data, item: OneBoardMarketplaceItem) throws {
        let requiredPublicKey: String?
        if let configuredKey = officialPublicKeyBase64, !configuredKey.isEmpty {
            requiredPublicKey = (item.signature != nil || item.verified) ? configuredKey : nil
        } else {
            requiredPublicKey = nil
        }
        try OneBoardPluginSignatureVerifier.verifyPackage(
            pluginID: item.id,
            payload: data,
            expectedSHA256: item.resolvedSHA256,
            signatureBase64: item.signature,
            publicKeyBase64: requiredPublicKey,
            revokedPluginIDs: revokedPluginIDs
        )
    }

    private nonisolated static func extractArchiveOffMainActor(data: Data) async throws -> (stagingRoot: URL, packageRoot: URL) {
        try await Task.detached(priority: .userInitiated) {
            try Self.extractArchiveSync(data: data)
        }.value
    }

    private nonisolated static func extractArchiveSync(data: Data) throws -> (stagingRoot: URL, packageRoot: URL) {
        #if ONEBOARD_MAC_APP_STORE
        throw CocoaError(.featureUnsupported)
        #else
        let fm = FileManager.default
        let stagingRoot = fm.temporaryDirectory.appendingPathComponent("oneboard-plugin-stage-\(UUID().uuidString)", isDirectory: true)
        let archiveFile = stagingRoot.appendingPathComponent("package.zip")
        let extractDir = stagingRoot.appendingPathComponent("extracted", isDirectory: true)
        do {
            try fm.createDirectory(at: extractDir, withIntermediateDirectories: true)
            try data.write(to: archiveFile, options: .atomic)

            let ditto = Process()
            ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            ditto.arguments = ["-xk", archiveFile.path, extractDir.path]
            let errPipe = Pipe()
            ditto.standardError = errPipe
            try ditto.run()
            ditto.waitUntilExit()
            guard ditto.terminationStatus == 0 else {
                let errMsg = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? "ditto exit \(ditto.terminationStatus)"
                throw OneBoardPluginValidationError.archiveExtractionFailed(errMsg.trimmingCharacters(in: .whitespacesAndNewlines))
            }
            let packageRoot = try locateManifestDirectoryStatic(in: extractDir)
            return (stagingRoot, packageRoot)
        } catch {
            try? fm.removeItem(at: stagingRoot)
            throw error
        }
        #endif
    }

    private func finalizeExtractedArchive(packageRoot: URL, item: OneBoardMarketplaceItem) throws -> InstalledPluginRecord {
        let fm = FileManager.default
        let manifest = try OneBoardPluginManifestValidator.loadAndValidate(from: packageRoot)
        if revokedPluginIDs.contains(manifest.id) {
            throw OneBoardPluginValidationError.revokedPlugin(manifest.id)
        }
        if manifest.kind == .nativeBundle {
            let bundleURL = packageRoot.appendingPathComponent(manifest.entry)
            try OneBoardNativeCodeSignatureVerifier.verifyCodeSignature(
                at: bundleURL,
                expectedTeamID: manifest.expectedTeamID ?? item.expectedTeamID
            )
        }

        try fm.createDirectory(at: pluginsRootURL, withIntermediateDirectories: true)
        let targetURL = pluginsRootURL.appendingPathComponent(manifest.id, isDirectory: true)
        let wasNativeLoaded = (nativeRuntimes[manifest.id]?.isLoaded == true)
        if !wasNativeLoaded {
            runtimes[manifest.id]?.dispose()
            runtimes.removeValue(forKey: manifest.id)
            helperRuntimes[manifest.id]?.stop()
            helperRuntimes.removeValue(forKey: manifest.id)
        }
        if fm.fileExists(atPath: targetURL.path) {
            try fm.removeItem(at: targetURL)
        }
        try fm.moveItem(at: packageRoot, to: targetURL)
        if manifest.kind == .nativeBundle && wasNativeLoaded {
            let record = InstalledPluginRecord(
                manifest: manifest,
                directoryURL: targetURL,
                isDeveloperLink: false,
                commands: manifest.commands ?? [],
                lastError: nil
            )
            installedPlugins.removeAll { $0.id == manifest.id }
            installedPlugins.append(record)
            pendingRestartPluginIDs.insert(manifest.id)
            persistInstalledSnapshot()
            registry.syncEnabledPluginIDsToAppGroup()
            NotificationCenter.default.post(name: .oneBoardPluginsDidChange, object: manifest.id)
            appendLog(OneBoardPluginLogEntry(pluginID: manifest.id, level: "info", message: "Updated native plugin \(manifest.name) to v\(manifest.version) (restart required)"))
            return record
        }
        let record = try loadPlugin(from: targetURL, isDeveloperLink: false)
        pendingRestartPluginIDs.remove(manifest.id)
        persistInstalledSnapshot()
        appendLog(OneBoardPluginLogEntry(pluginID: manifest.id, level: "info", message: "Installed archive plugin \(manifest.name) v\(manifest.version)"))
        return record
    }

    /// 校验并解压 `.obplugin.zip` / `.zip` 官方或三方插件归档包到插件目录并加载。
    @discardableResult
    public func installPluginArchive(data: Data, item: OneBoardMarketplaceItem) throws -> InstalledPluginRecord {
        #if ONEBOARD_MAC_APP_STORE
        throw CocoaError(.featureUnsupported)
        #else
        try verifyArchivePackage(data: data, item: item)
        let (stagingRoot, packageRoot) = try Self.extractArchiveSync(data: data)
        defer { try? FileManager.default.removeItem(at: stagingRoot) }
        return try finalizeExtractedArchive(packageRoot: packageRoot, item: item)
        #endif
    }

    private nonisolated static func locateManifestDirectoryStatic(in extractDir: URL) throws -> URL {
        let fm = FileManager.default
        if fm.fileExists(atPath: extractDir.appendingPathComponent("manifest.json").path) {
            return extractDir
        }
        let children = (try? fm.contentsOfDirectory(at: extractDir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
        for child in children {
            if fm.fileExists(atPath: child.appendingPathComponent("manifest.json").path) {
                return child
            }
        }
        throw OneBoardPluginValidationError.missingEntryFile("manifest.json")
    }

    public func shutdownAllHelpers() {
        for helper in helperRuntimes.values {
            helper.stop()
        }
        helperRuntimes.removeAll()
        for native in nativeRuntimes.values {
            native.unload()
        }
        nativeRuntimes.removeAll()
    }

    public func isHelperRunning(_ pluginID: String) -> Bool {
        helperRuntimes[pluginID]?.isRunning == true
    }

    public func isInstalled(_ pluginID: String) -> Bool {
        installedPlugins.contains { $0.id == pluginID }
    }

    @discardableResult
    public func installLocalPlugin(from sourceDirectoryURL: URL) throws -> InstalledPluginRecord {
        #if ONEBOARD_MAC_APP_STORE
        throw CocoaError(.featureUnsupported)
        #else
        let manifest = try OneBoardPluginManifestValidator.loadAndValidate(from: sourceDirectoryURL)
        if revokedPluginIDs.contains(manifest.id) {
            throw OneBoardPluginValidationError.revokedPlugin(manifest.id)
        }
        try FileManager.default.createDirectory(at: pluginsRootURL, withIntermediateDirectories: true)
        let targetURL = pluginsRootURL.appendingPathComponent(manifest.id, isDirectory: true)
        if FileManager.default.fileExists(atPath: targetURL.path) {
            try FileManager.default.removeItem(at: targetURL)
        }
        try FileManager.default.copyItem(at: sourceDirectoryURL, to: targetURL)
        return try loadPlugin(from: targetURL, isDeveloperLink: false)
        #endif
    }

    @discardableResult
    public func installMarketplaceItem(_ item: OneBoardMarketplaceItem) throws -> InstalledPluginRecord {
        #if ONEBOARD_MAC_APP_STORE
        throw CocoaError(.featureUnsupported)
        #else
        if revokedPluginIDs.contains(item.id) {
            throw OneBoardPluginValidationError.revokedPlugin(item.id)
        }
        let scriptSource = item.bundledScript ?? """
        oneboard.registerCommand("run", \(Self.jsonLiteral(item.name)), function(input) {
            oneboard.log("info", "Executed " + oneboard.pluginID);
            return input || "OK";
        });
        """
        let scriptData = Data(scriptSource.utf8)
        let requiredPublicKey: String?
        if let configuredKey = officialPublicKeyBase64, !configuredKey.isEmpty {
            requiredPublicKey = (item.signature != nil || item.downloadURL != nil) ? configuredKey : nil
        } else {
            requiredPublicKey = nil
        }
        try OneBoardPluginSignatureVerifier.verifyPackage(
            pluginID: item.id,
            payload: scriptData,
            expectedSHA256: item.sha256,
            signatureBase64: item.signature,
            publicKeyBase64: requiredPublicKey,
            revokedPluginIDs: revokedPluginIDs
        )

        let manifest = OneBoardPluginManifest(
            id: item.id,
            name: item.name,
            version: item.version,
            kind: item.kind,
            entry: "main.js",
            author: item.author,
            summary: item.summary,
            category: item.category,
            icon: item.icon,
            permissions: item.permissions,
            sha256: item.sha256,
            signature: item.signature
        )
        try OneBoardPluginManifestValidator.validate(manifest)

        try FileManager.default.createDirectory(at: pluginsRootURL, withIntermediateDirectories: true)
        let targetURL = pluginsRootURL.appendingPathComponent(item.id, isDirectory: true)
        runtimes[item.id]?.dispose()
        runtimes.removeValue(forKey: item.id)
        if FileManager.default.fileExists(atPath: targetURL.path) {
            try FileManager.default.removeItem(at: targetURL)
        }
        try FileManager.default.createDirectory(at: targetURL, withIntermediateDirectories: true)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let manifestData = try encoder.encode(manifest)
        try manifestData.write(to: targetURL.appendingPathComponent("manifest.json"), options: .atomic)
        try scriptData.write(to: targetURL.appendingPathComponent("main.js"), options: .atomic)

        return try loadPlugin(from: targetURL, isDeveloperLink: false)
        #endif
    }

    @discardableResult
    public func linkDeveloperPlugin(at directoryURL: URL) throws -> InstalledPluginRecord {
        #if ONEBOARD_MAC_APP_STORE
        throw CocoaError(.featureUnsupported)
        #else
        let record = try loadPlugin(from: directoryURL, isDeveloperLink: true)
        var paths = userDefaults.stringArray(forKey: devLinksStorageKey) ?? []
        let standardized = directoryURL.standardizedFileURL.path
        if !paths.contains(standardized) {
            paths.append(standardized)
            userDefaults.set(paths, forKey: devLinksStorageKey)
        }
        return record
        #endif
    }

    @discardableResult
    public func reloadPlugin(id: String) throws -> InstalledPluginRecord {
        guard let existing = installedPlugins.first(where: { $0.id == id }) else {
            throw OneBoardPluginValidationError.missingEntryFile(id)
        }
        runtimes[id]?.dispose()
        runtimes.removeValue(forKey: id)
        helperRuntimes[id]?.stop()
        helperRuntimes.removeValue(forKey: id)
        nativeRuntimes[id]?.unload()
        nativeRuntimes.removeValue(forKey: id)
        return try loadPlugin(from: existing.directoryURL, isDeveloperLink: existing.isDeveloperLink)
    }

    /// 彻底卸载插件：停止所有运行时、从注册表注销、物理删除本地插件包目录；可选清理本地插件数据目录（绝不触碰 iCloud 备份）。
    public func uninstallPlugin(id: String, removeLocalData: Bool = false) throws {
        #if ONEBOARD_MAC_APP_STORE
        throw CocoaError(.featureUnsupported)
        #else
        guard let existing = installedPlugins.first(where: { $0.id == id }) else { return }
        runtimes[id]?.dispose()
        runtimes.removeValue(forKey: id)
        helperRuntimes[id]?.stop()
        helperRuntimes.removeValue(forKey: id)
        nativeRuntimes[id]?.unload()
        nativeRuntimes.removeValue(forKey: id)
        registry.unload(id)
        JSPluginRuntime.clearKVStorage(for: id, userDefaults: userDefaults)
        installedPlugins.removeAll { $0.id == id }

        if existing.isDeveloperLink {
            var paths = userDefaults.stringArray(forKey: devLinksStorageKey) ?? []
            paths.removeAll { $0 == existing.directoryURL.standardizedFileURL.path }
            userDefaults.set(paths, forKey: devLinksStorageKey)
        } else if FileManager.default.fileExists(atPath: existing.directoryURL.path) {
            try FileManager.default.removeItem(at: existing.directoryURL)
        }

        if removeLocalData, let dataSubdirs = existing.manifest.dataSubdirectories, !dataSubdirs.isEmpty {
            let appDataRoot = pluginsRootURL.deletingLastPathComponent().standardizedFileURL
            for subdir in dataSubdirs {
                guard (try? OneBoardPluginManifestValidator.validateRelativePath(subdir)) != nil else { continue }
                let target = appDataRoot.appendingPathComponent(subdir).standardizedFileURL
                guard target.path.hasPrefix(appDataRoot.path + "/"),
                      FileManager.default.fileExists(atPath: target.path) else { continue }
                try? FileManager.default.removeItem(at: target)
            }
        }
        persistInstalledSnapshot()
        appendLog(OneBoardPluginLogEntry(pluginID: id, level: "info", message: "Uninstalled plugin \(id) (removeLocalData=\(removeLocalData))"))
        #endif
    }

    private func persistInstalledSnapshot() {
        #if !ONEBOARD_MAC_APP_STORE
        let snapshot = registry.exportStateSnapshot()
        try? FileManager.default.createDirectory(at: pluginsRootURL, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(snapshot) {
            try? data.write(to: pluginsRootURL.appendingPathComponent("installedPlugins.json"), options: .atomic)
        }
        #endif
    }

    public func invokeCommand(pluginID: String, commandID: String, input: String = "") throws -> String {
        guard let runtime = runtimes[pluginID] else {
            throw OneBoardPluginValidationError.commandNotFound(commandID)
        }
        return try runtime.invokeCommand(commandID, input: input)
    }

    public func invokeCommandAsync(pluginID: String, commandID: String, input: String = "") async throws -> String {
        guard let runtime = runtimes[pluginID] else {
            throw OneBoardPluginValidationError.commandNotFound(commandID)
        }
        return try await runtime.invokeCommandAsync(commandID, input: input)
    }

    @discardableResult
    public func createSampleDeveloperPlugin(
        in parentDirectory: URL,
        pluginID: String = "dev.oneboard.sample-hello",
        name: String = "Hello Plugin"
    ) throws -> URL {
        #if ONEBOARD_MAC_APP_STORE
        throw CocoaError(.featureUnsupported)
        #else
        let dirURL = parentDirectory.appendingPathComponent(pluginID, isDirectory: true)
        try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)

        let manifest = OneBoardPluginManifest(
            id: pluginID,
            name: name,
            version: "0.1.0",
            kind: .js,
            entry: "main.js",
            author: "Local Developer",
            summary: "Sample OneBoard JS plugin",
            category: .developer,
            icon: "hammer.fill",
            permissions: [.launcherCommands, .notifications],
            commands: [OneBoardPluginCommandManifest(id: "greet", title: "Say Hello", keyword: "hello")]
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(manifest).write(to: dirURL.appendingPathComponent("manifest.json"), options: .atomic)

        let sampleJS = """
        oneboard.log("info", "Hello Plugin initialized!");
        oneboard.registerCommand("greet", "Say Hello", function(input) {
            const count = Number(oneboard.kv.get("runs") || "0") + 1;
            oneboard.kv.set("runs", String(count));
            const text = "Hello, " + (input || "OneBoard") + " (#" + count + ")";
            oneboard.log("info", text);
            return text;
        });
        """
        try Data(sampleJS.utf8).write(to: dirURL.appendingPathComponent("main.js"), options: .atomic)
        return dirURL
        #endif
    }

    public func clearLogs() {
        logs.removeAll()
    }

    private func loadPlugin(from directoryURL: URL, isDeveloperLink: Bool, notifyChange: Bool = true) throws -> InstalledPluginRecord {
        #if ONEBOARD_MAC_APP_STORE
        guard !isDeveloperLink, directoryURL.pathExtension == "bundle",
              directoryURL.resolvingSymlinksInPath().path == pluginsRootURL.path + "/" + directoryURL.lastPathComponent,
              let bundle = Bundle(url: directoryURL) else { throw CocoaError(.fileReadNoPermission) }
        let data = try Data(contentsOf: directoryURL.appendingPathComponent("Contents/Resources/manifest.json"))
        let manifest = try JSONDecoder().decode(OneBoardPluginManifest.self, from: data)
        try OneBoardPluginManifestValidator.validate(manifest)
        guard manifest.kind == .nativeBundle, manifest.helperEntry == nil,
              manifest.id == bundle.bundleIdentifier, manifest.entry == directoryURL.lastPathComponent else {
            throw CocoaError(.fileReadNoPermission)
        }
        let entryURL = directoryURL
        #else
        let manifest = try OneBoardPluginManifestValidator.loadAndValidate(from: directoryURL)
        let entryURL = directoryURL.appendingPathComponent(manifest.entry)
        #endif
        if revokedPluginIDs.contains(manifest.id) {
            registry.disable(manifest.id)
            throw OneBoardPluginValidationError.revokedPlugin(manifest.id)
        }

        let descriptor = OneBoardPluginDescriptor(
            id: manifest.id,
            displayName: manifest.name,
            summary: manifest.summary ?? "",
            category: manifest.category ?? .developer,
            systemImage: manifest.icon ?? "puzzlepiece.extension.fill",
            isCore: false,
            requiredPluginIDs: manifest.requiredPluginIDs ?? [],
            systemPermissions: manifest.systemPermissions ?? [],
            providedCapabilities: manifest.providedCapabilities ?? [],
            optionalCapabilities: manifest.optionalCapabilities ?? []
        )

        let companionHelperURL = manifest.helperEntry.map { directoryURL.appendingPathComponent($0) }
        let pluginID = manifest.id

        registry.registerDescriptor(
            descriptor,
            onEnable: { [weak self] in
                switch manifest.kind {
                case .js:
                    self?.startJSRuntimeIfNeeded(manifest: manifest, entryURL: entryURL)
                case .helper:
                    self?.startHelperRuntimeIfNeeded(manifest: manifest, entryURL: entryURL)
                case .nativeBundle:
                    self?.startNativeBundleIfNeeded(manifest: manifest, bundleURL: entryURL)
                    if let helperURL = companionHelperURL {
                        self?.startHelperRuntimeIfNeeded(manifest: manifest, entryURL: helperURL)
                    }
                case .theme:
                    NotificationCenter.default.post(
                        name: Notification.Name("OneBoardExternalThemePluginDidChange"),
                        object: nil,
                        userInfo: [
                            "pluginID": pluginID,
                            "directoryURL": directoryURL.path,
                            "themeEntry": manifest.themeEntry ?? manifest.entry,
                            "active": true
                        ]
                    )
                case .builtin:
                    break
                }
            },
            onDisable: { [weak self] in
                self?.runtimes[pluginID]?.dispose()
                self?.runtimes.removeValue(forKey: pluginID)
                self?.helperRuntimes[pluginID]?.stop()
                self?.helperRuntimes.removeValue(forKey: pluginID)
                self?.nativeRuntimes[pluginID]?.deactivate()
                if manifest.kind == .theme {
                    NotificationCenter.default.post(
                        name: Notification.Name("OneBoardExternalThemePluginDidChange"),
                        object: nil,
                        userInfo: ["pluginID": pluginID, "active": false]
                    )
                }
            }
        )

        var lastError: String?
        if registry.isEnabled(pluginID) {
            switch manifest.kind {
            case .js:
                lastError = startJSRuntimeIfNeeded(manifest: manifest, entryURL: entryURL)
            case .helper:
                lastError = startHelperRuntimeIfNeeded(manifest: manifest, entryURL: entryURL)
            case .nativeBundle:
                lastError = startNativeBundleIfNeeded(manifest: manifest, bundleURL: entryURL)
                if lastError == nil, let helperURL = companionHelperURL {
                    lastError = startHelperRuntimeIfNeeded(manifest: manifest, entryURL: helperURL)
                }
            case .theme:
                NotificationCenter.default.post(
                    name: Notification.Name("OneBoardExternalThemePluginDidChange"),
                    object: nil,
                    userInfo: [
                        "pluginID": pluginID,
                        "directoryURL": directoryURL.path,
                        "themeEntry": manifest.themeEntry ?? manifest.entry,
                        "active": true
                    ]
                )
            case .builtin:
                break
            }
        }

        let commands = runtimes[pluginID]?.registeredCommands ?? manifest.commands ?? []
        let record = InstalledPluginRecord(
            manifest: manifest,
            directoryURL: directoryURL,
            isDeveloperLink: isDeveloperLink,
            commands: commands,
            lastError: lastError
        )
        installedPlugins.removeAll { $0.id == manifest.id }
        installedPlugins.append(record)
        if notifyChange {
            registry.syncEnabledPluginIDsToAppGroup()
            NotificationCenter.default.post(name: .oneBoardPluginsDidChange, object: manifest.id)
        }
        return record
    }

    @discardableResult
    private func startJSRuntimeIfNeeded(manifest: OneBoardPluginManifest, entryURL: URL) -> String? {
        guard manifest.kind == .js else { return nil }
        do {
            let source = try String(contentsOf: entryURL, encoding: .utf8)
            let runtime = JSPluginRuntime(
                manifest: manifest,
                userDefaults: userDefaults,
                hostBridge: hostBridge,
                onLog: { [weak self] entry in
                    self?.appendLog(entry)
                }
            )
            try runtime.loadScript(source)
            runtimes[manifest.id] = runtime
            return nil
        } catch {
            let msg = error.localizedDescription
            appendLog(OneBoardPluginLogEntry(pluginID: manifest.id, level: "error", message: msg))
            return msg
        }
    }

    @discardableResult
    private func startHelperRuntimeIfNeeded(manifest: OneBoardPluginManifest, entryURL: URL) -> String? {
        guard manifest.kind == .helper || manifest.helperEntry != nil else { return nil }
        helperRuntimes[manifest.id]?.stop()
        let runtime = HostManagedHelperRuntime(
            manifest: manifest,
            executableURL: entryURL,
            onLog: { [weak self] entry in
                self?.appendLog(entry)
            }
        )
        do {
            try runtime.start()
            helperRuntimes[manifest.id] = runtime
            return nil
        } catch {
            let msg = error.localizedDescription
            appendLog(OneBoardPluginLogEntry(pluginID: manifest.id, level: "error", message: msg))
            return msg
        }
    }

    public func makeSettingsViewController(forPluginID pluginID: String, slot: String) -> NSViewController? {
        nativeRuntimes[pluginID]?.makeSettingsViewController(forSlot: slot)
    }

    /// 汇总当前已安装且已启用的外部插件声明式设置页。
    public func activePluginSettingsPages() -> [(pluginID: String, kind: OneBoardPluginKind, page: OneBoardPluginSettingsPageManifest)] {
        var result: [(pluginID: String, kind: OneBoardPluginKind, page: OneBoardPluginSettingsPageManifest)] = []
        for record in installedPlugins where registry.isActive(record.id) {
            guard let pages = record.manifest.settingsPages, !pages.isEmpty else { continue }
            for page in pages {
                result.append((pluginID: record.id, kind: record.manifest.kind, page: page))
            }
        }
        return result
    }

    public func readJSPluginConfig(pluginID: String, key: String) -> String? {
        userDefaults.string(forKey: JSPluginRuntime.configPrefix(for: pluginID) + key)
    }

    public func writeJSPluginConfig(pluginID: String, key: String, value: String) {
        userDefaults.set(value, forKey: JSPluginRuntime.configPrefix(for: pluginID) + key)
        runtimes[pluginID]?.notifyConfigChanged(key: key, value: value)
    }

    public func invokeJSPluginAction(pluginID: String, actionID: String) async throws -> String {
        guard let runtime = runtimes[pluginID] else {
            throw OneBoardPluginValidationError.commandNotFound(actionID)
        }
        return try await runtime.invokeAction(actionID)
    }

    @discardableResult
    public func performAction(forPluginID pluginID: String, action: String, payloadJSON: String? = nil) -> String? {
        nativeRuntimes[pluginID]?.performAction(action, payloadJSON: payloadJSON)
    }

    @MainActor
    public func broadcastEvent(topic: String, payloadJSON: String? = nil) {
        for runtime in nativeRuntimes.values where runtime.isActive {
            runtime.receiveEvent(topic: topic, payloadJSON: payloadJSON)
        }
    }

    @MainActor
    public func completeAIAsync(
        forPluginID pluginID: String,
        selection: String,
        prompt: String,
        attachmentsJSON: String? = nil,
        bypassProxy: Bool = false,
        completion: @escaping @Sendable (String?, String?) -> Void
    ) -> Bool {
        guard let runtime = nativeRuntimes[pluginID] else { return false }
        return runtime.completeAIAsync(
            selection: selection,
            prompt: prompt,
            attachmentsJSON: attachmentsJSON,
            bypassProxy: bypassProxy,
            completion: completion
        )
    }

    @discardableResult
    private func startNativeBundleIfNeeded(manifest: OneBoardPluginManifest, bundleURL: URL) -> String? {
        guard manifest.kind == .nativeBundle else { return nil }
        let runtime = nativeRuntimes[manifest.id] ?? NativeBundlePluginRuntime(
            manifest: manifest,
            bundleURL: bundleURL,
            hostContext: nativeHostContext,
            onLog: { [weak self] entry in
                self?.appendLog(entry)
            }
        )
        do {
            try runtime.activate(verifySignature: true)
            nativeRuntimes[manifest.id] = runtime
            return nil
        } catch {
            let msg = error.localizedDescription
            appendLog(OneBoardPluginLogEntry(pluginID: manifest.id, level: "error", message: msg))
            return msg
        }
    }

    private func appendLog(_ entry: OneBoardPluginLogEntry) {
        logs.append(entry)
        if logs.count > 200 {
            logs.removeFirst(logs.count - 200)
        }
    }

    private static func jsonLiteral(_ value: String) -> String {
        if let data = try? JSONEncoder().encode(value),
           let str = String(data: data, encoding: .utf8) {
            return str
        }
        return "\"\""
    }

    private static func defaultMarketplaceCatalog() -> OneBoardMarketplaceCatalog {
        OneBoardMarketplaceCatalog(schemaVersion: 2, revoked: [], plugins: [])
    }
}
