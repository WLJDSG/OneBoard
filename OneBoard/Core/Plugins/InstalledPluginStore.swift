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
    // 归档展开与共享引擎快照使用同一个宿主工作目录，不采信插件传入的路径。
    var stagingDirectory = FileManager.default.temporaryDirectory

    private let registry: FeaturePluginRegistry
    private let userDefaults: UserDefaults
    private let devLinksStorageKey: String
    private let marketplaceURLStorageKey = "oneboard.plugins.marketplace_url"
    private let marketplaceSourcesStorageKey = "oneboard.plugins.marketplace_sources"
    private let stagingRemovedKey = "oneboard.plugins.fileStaging.explicitlyRemoved"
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
        if let pluginsRootURL {
            self.pluginsRootURL = pluginsRootURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSTemporaryDirectory())
            self.pluginsRootURL = appSupport.appendingPathComponent("OneBoard/Plugins", isDirectory: true)
        }
        self.registry = registry ?? .shared
        self.userDefaults = userDefaults
        self.devLinksStorageKey = devLinksStorageKey
        self.officialPublicKeyBase64 = officialPublicKeyBase64
        let cacheURL = self.pluginsRootURL.appendingPathComponent("marketplace-cache.json")
        let catalog: OneBoardMarketplaceCatalog
        if let cachedData = try? Data(contentsOf: cacheURL),
           let cached = try? JSONDecoder().decode(OneBoardMarketplaceCatalog.self, from: cachedData) {
            catalog = cached
        } else {
            catalog = Self.defaultMarketplaceCatalog()
        }
        self.marketplaceCatalog = Self.resolveComponents(catalog)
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
    }

    public func bootstrap(safeMode: Bool = false) {
        guard !intelligenceTransitionPending else { return }
        automationBroker?.disconnectAll()
        self.isSafeMode = safeMode
        try? FileManager.default.createDirectory(at: pluginsRootURL, withIntermediateDirectories: true)
        installedPlugins.removeAll()

        if safeMode {
            appendLog(OneBoardPluginLogEntry(pluginID: "host", level: "warn", message: "Safe mode active: skipped external plugins"))
            return
        }

        let devPaths = userDefaults.stringArray(forKey: devLinksStorageKey) ?? []
        var packages: [(URL, Bool, OneBoardPluginManifest)] = []
        func prepare(_ directory: URL, developer: Bool) {
            guard let manifest = try? OneBoardPluginManifestValidator.loadAndValidate(from: directory) else { return }
            packages.append((directory, developer, manifest))
        }
        if let contents = try? FileManager.default.contentsOfDirectory(
            at: pluginsRootURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) {
            // A legacy combined installation owns both services until it has been upgraded.
            for dirURL in contents.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                var isDir: ObjCBool = false
                guard FileManager.default.fileExists(atPath: dirURL.path, isDirectory: &isDir), isDir.boolValue else { continue }
                guard dirURL.lastPathComponent != "sources", !devPaths.contains(dirURL.standardizedFileURL.path) else { continue }
                prepare(dirURL, developer: false)
            }
        }

        for path in devPaths {
            let dirURL = URL(fileURLWithPath: path, isDirectory: true)
            guard FileManager.default.fileExists(atPath: dirURL.path) else { continue }
            prepare(dirURL, developer: true)
        }
        let scripts = Set(packages.compactMap { $0.2.kind == .js ? $0.2.id : nil })
        JSPluginRuntime.migrateLegacyStorage(for: scripts, userDefaults: userDefaults)
        for (url, developer, manifest) in packages {
            _ = try? loadPlugin(from: url, isDeveloperLink: developer, notifyChange: false, manifest: manifest)
        }
    }

    func shouldSeedStarter(_ id: String) -> Bool {
        Self.defaultStarterPluginIDs.contains(id) && !registry.uninstalledPluginIDs.contains(id)
            && !isInstalled(id) && !(id == OneBoardPluginID.fileStaging && userDefaults.bool(forKey: stagingRemovedKey))
    }

    /// 首次启动按需从官方市场自动下载安装基础效率插件（用户卸载后不会重复强制安装）。
    public func seedDefaultStarterPluginsIfNeeded(forceRetry: Bool = false) {
        guard !isSafeMode, !isSeedingDefaultStarterPlugins else { return }
        if !forceRetry {
            guard !userDefaults.bool(forKey: defaultStarterSeededKey) else { return }
        }
        let missing = Self.defaultStarterPluginIDs.filter { shouldSeedStarter($0) }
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
                guard self.shouldSeedStarter(pluginID) else {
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
    }

    public func dismissStarterSeedingError() {
        starterSeedingError = nil
    }

    /// 轻量引导：仅加载指定插件 ID（用于独立截图子进程等低内存运行时按需挂载原生插件）。
    public func bootstrapOnly(pluginIDs: Set<String>) {
        guard !isSafeMode else { return }
        let eligible = pluginIDs.filter { registry.isPackageEnabled($0) && !revokedPluginIDs.contains($0) }
        guard !eligible.isEmpty else { return }
        try? FileManager.default.createDirectory(at: pluginsRootURL, withIntermediateDirectories: true)

        func loadIfTargeted(from dirURL: URL, isDeveloperLink: Bool) {
            let manifestURL = dirURL.appendingPathComponent("manifest.json")
            guard let data = try? Data(contentsOf: manifestURL),
                  let manifest = try? JSONDecoder().decode(OneBoardPluginManifest.self, from: data),
                  eligible.contains(manifest.id) else {
                return
            }
            _ = try? loadPlugin(from: dirURL, isDeveloperLink: isDeveloperLink, notifyChange: false)
        }

        let devPaths = userDefaults.stringArray(forKey: devLinksStorageKey) ?? []
        if let contents = try? FileManager.default.contentsOfDirectory(
            at: pluginsRootURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) {
            for dirURL in contents {
                var isDir: ObjCBool = false
                guard FileManager.default.fileExists(atPath: dirURL.path, isDirectory: &isDir), isDir.boolValue else { continue }
                guard dirURL.lastPathComponent != "sources", !devPaths.contains(dirURL.standardizedFileURL.path) else { continue }
                loadIfTargeted(from: dirURL, isDeveloperLink: false)
            }
        }

        for path in devPaths {
            let dirURL = URL(fileURLWithPath: path, isDirectory: true)
            guard FileManager.default.fileExists(atPath: dirURL.path) else { continue }
            loadIfTargeted(from: dirURL, isDeveloperLink: true)
        }
    }

    private struct Component: Sendable {
        let folder: String
        let id: String
        let entry: String
    }

    private nonisolated static func component(_ id: String) -> Component? {
        switch id {
        case OneBoardPluginID.fileStaging: return Component(folder: "OneBoardFiles", id: id, entry: "FileStaging.bundle")
        case OneBoardPluginID.finderEnhancements: return Component(folder: "OneBoardFiles", id: id, entry: "FinderEnhancements.bundle")
        case OneBoardPluginID.calendar: return Component(folder: "OneBoardSchedule", id: id, entry: "Calendar.bundle")
        case OneBoardPluginID.todo: return Component(folder: "OneBoardSchedule", id: id, entry: "Todo.bundle")
        default: return nil
        }
    }

    private static func member(_ id: String, in catalog: OneBoardMarketplaceCatalog) -> OneBoardMarketplaceItem? {
        guard let component = component(id) else { return nil }
        let group = component.folder == "OneBoardFiles" ? catalog.fileComponents : catalog.scheduleComponents
        return group?.first { $0.id == id }
    }

    // Resolve only official records. The cache retains the original v2 links for host downgrades.
    private static func resolveComponents(_ catalog: OneBoardMarketplaceCatalog) -> OneBoardMarketplaceCatalog {
        let items = catalog.plugins.map { legacy in
            guard legacy.kind == .nativeBundle, let member = member(legacy.id, in: catalog),
                  member.kind == .nativeBundle, member.version == legacy.version,
                  member.resolvedDownloadURL != nil, member.signature?.isEmpty == false,
                  member.resolvedSHA256?.isEmpty == false, member.bundledScript == nil else { return legacy }
            return member
        }
        return OneBoardMarketplaceCatalog(schemaVersion: catalog.schemaVersion, revoked: catalog.revoked,
                                         plugins: items, fileComponents: catalog.fileComponents,
                                         scheduleComponents: catalog.scheduleComponents)
    }

    public func applyMarketplaceCatalog(_ catalog: OneBoardMarketplaceCatalog, saveCache: Bool = true) {
        marketplaceCatalog = Self.resolveComponents(catalog)
        rebuildThirdPartyCatalogItems()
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
    }

    public func refreshMarketplace(from url: URL) async {
        isRefreshingMarketplace = true
        hasAttemptedOfficialRefresh = true
        lastMarketplaceError = nil
        defer { isRefreshingMarketplace = false }
        do {
            let data = try await fetchData(from: url)
            let catalog = try JSONDecoder().decode(OneBoardMarketplaceCatalog.self, from: data)
            applyMarketplaceCatalog(catalog, saveCache: true)
            appendLog(OneBoardPluginLogEntry(pluginID: "marketplace", level: "info", message: "Refreshed official catalog (\(catalog.plugins.count) plugins)"))
        } catch {
            if let idx = marketplaceSources.firstIndex(where: { $0.isOfficial }) {
                marketplaceSources[idx].lastError = error.localizedDescription
            }
            lastMarketplaceError = error.localizedDescription
            appendLog(OneBoardPluginLogEntry(pluginID: "marketplace", level: "error", message: "Refresh failed: \(error.localizedDescription)"))
        }
    }

    public func refreshOfficialMarketplace() async {
        guard let url = URL(string: marketplaceIndexURLString) else {
            let err = OneBoardPluginValidationError.emptyField("marketplace_url").localizedDescription
            if let idx = marketplaceSources.firstIndex(where: { $0.isOfficial }) {
                marketplaceSources[idx].lastError = err
            }
            lastMarketplaceError = err
            return
        }
        await refreshMarketplace(from: url)
    }

    /// 添加自定义三方插件市场源并立即拉取索引。
    @discardableResult
    public func addMarketplaceSource(name: String, urlString: String) async throws -> OneBoardMarketplaceSource {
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
                    commands: item.commands,
                    features: item.features,
                    settingsPages: item.settingsPages,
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
    }

    public func refreshAllMarketplaceSources() async {
        for source in marketplaceSources where source.isEnabled {
            await refreshMarketplaceSource(id: source.id)
        }
    }

    /// 首次进入插件市场或本地索引为空时自动拉取启用的市场源，避免重复请求。
    public func refreshOfficialMarketplaceIfNeeded() async {
        guard !isRefreshingMarketplace else { return }
        guard !hasAttemptedOfficialRefresh || marketplaceCatalog.plugins.isEmpty else { return }
        hasAttemptedOfficialRefresh = true
        await refreshAllMarketplaceSources()
    }

    /// 比较版本号大小（忽略前导 `v`/`V` 与预发布后缀）。
    nonisolated public static func isVersion(_ candidate: String, newerThan current: String) -> Bool {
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

    // Store receipts outside the plugin directory. Never persist a download URL or developer path here.
    private func receiptKey(_ id: String) -> String {
        "oneboard.plugins.source.v1." + fingerprint(pluginsRootURL.standardizedFileURL.path) + "." + id
    }

    private func fingerprint(_ value: String) -> String {
        OneBoardPluginSignatureVerifier.sha256Hex(of: Data(value.utf8))
    }

    private func origin(of item: OneBoardMarketplaceItem) throws -> String {
        let id = item.id
        let official = marketplaceCatalog.plugins.contains(item)
        if official {
            if marketplaceIndexURLString == Self.defaultOfficialMarketplaceURLString { return "market" }
            // An alternate index cannot take over a reserved ID by claiming to be official.
            if id.hasPrefix("com.oneboard.plugin.") {
                guard item.signature != nil, officialPublicKeyBase64?.isEmpty == false else {
                    throw OneBoardPluginValidationError.sourceConflict(id)
                }
                return "market"
            }
            return "index." + fingerprint(marketplaceIndexURLString)
        }
        guard !id.hasPrefix("com.oneboard.plugin."), !marketplaceCatalog.plugins.contains(where: { $0.id == id }) else {
            throw OneBoardPluginValidationError.sourceConflict(id)
        }
        // Host-created inline marketplace entries have no download location.
        if item.sourceID == nil && item.resolvedDownloadURL == nil { return "market" }
        if let sourceID = item.sourceID, sourceID != "thirdparty.direct" {
            guard let source = marketplaceSources.first(where: { !$0.isOfficial && $0.id == sourceID && $0.isEnabled }),
                  cachedThirdPartyItemsBySource[sourceID]?.contains(item) == true else { throw OneBoardPluginValidationError.sourceConflict(id) }
            return "catalog." + fingerprint(source.urlString)
        }
        guard let url = item.resolvedDownloadURL else { throw OneBoardPluginValidationError.sourceConflict(id) }
        return "direct." + fingerprint(url)
    }

    // On disk the pair has switched roles, but the native image and permission owners
    // still belong to the current process. Do not mix those generations before restart.
    private var intelligenceTransitionPending: Bool {
        let id = OneBoardPluginID.localIntelligence
        guard pendingRestartPluginIDs.contains(id), let runtime = nativeRuntimes[id],
              let installed = installedPlugins.first(where: { $0.id == id }) else { return false }
        return runtime.manifest.isCombinedIntelligence != installed.manifest.isCombinedIntelligence
    }

    private func checkIntelligenceTransition(_ id: String) throws {
        if (id == OneBoardPluginID.localIntelligence || id == OneBoardPluginID.screenMemory),
           intelligenceTransitionPending {
            throw OneBoardPluginValidationError.intelligenceRestartRequired
        }
    }

    private func checkOrigin(_ id: String, _ source: String, kind: OneBoardPluginKind, installing: Bool = true) throws {
        if installing { try checkIntelligenceTransition(id) }
        let conflict = OneBoardPluginValidationError.sourceConflict(id)
        let existing = installedPlugins.first { $0.id == id }
        if source != "market" && id.hasPrefix("com.oneboard.plugin.") { throw conflict }
        if source.hasPrefix("local.") && marketplaceCatalog.plugins.contains(where: { $0.id == id }) { throw conflict }
        if registry.descriptor(for: id)?.isCore == true { throw conflict }
        if let existing, existing.isDeveloperLink || existing.manifest.kind != kind || existing.directoryURL.lastPathComponent != id { throw conflict }
        if let previous = userDefaults.string(forKey: receiptKey(id)) {
            guard previous == source else { throw conflict }
        } else if existing != nil || (installing && FileManager.default.fileExists(atPath: pluginsRootURL.appendingPathComponent(id).path)) {
            // Old official installs predate receipts. Never infer a community source from an ID alone.
            guard source == "market", id.hasPrefix("com.oneboard.plugin.") else { throw conflict }
        }
    }

    private func validateLoad(_ manifest: OneBoardPluginManifest, at url: URL, developer: Bool) throws {
        let id = manifest.id
        try checkIntelligenceTransition(id)
        let conflict = OneBoardPluginValidationError.sourceConflict(id)
        let path = url.standardizedFileURL.path
        if let existing = installedPlugins.first(where: { $0.id == id || $0.directoryURL.standardizedFileURL.path == path }) {
            guard existing.id == id, existing.isDeveloperLink == developer,
                  existing.directoryURL.standardizedFileURL.path == path else { throw conflict }
        }
        guard registry.descriptor(for: id)?.isCore != true else { throw conflict }
        if developer {
            let canonical = pluginsRootURL.appendingPathComponent(id).standardizedFileURL.path
            guard !id.hasPrefix("com.oneboard.plugin."),
                  !marketplaceCatalog.plugins.contains(where: { $0.id == id }),
                  path == canonical || !FileManager.default.fileExists(atPath: canonical),
                  userDefaults.string(forKey: receiptKey(id)) == nil else { throw conflict }
        } else if url.lastPathComponent != id {
            // Keep legacy directories readable, but always prefer the canonical installation.
            guard !FileManager.default.fileExists(atPath: pluginsRootURL.appendingPathComponent(id).path),
                  registry.descriptor(for: id) == nil else { throw conflict }
        }
    }

    public func isOfficialInstallation(_ record: InstalledPluginRecord) -> Bool {
        guard !record.isDeveloperLink, let item = marketplaceCatalog.plugins.first(where: { $0.id == record.id }),
              (try? origin(of: item)) == "market" else { return false }
        if let source = userDefaults.string(forKey: receiptKey(record.id)) { return source == "market" }
        return record.id.hasPrefix("com.oneboard.plugin.")
    }

    /// 查询指定插件是否有可用更新（排除本地开发者链接插件）。
    public func availableUpdate(for pluginID: String) -> AvailablePluginUpdate? {
        guard let record = installedPlugins.first(where: { $0.id == pluginID && !$0.isDeveloperLink }) else {
            return nil
        }
        let item = marketplaceCatalog.plugins.first(where: { $0.id == pluginID })
            ?? thirdPartyCatalogItems.first(where: { $0.id == pluginID })
        guard let item, let source = try? origin(of: item),
              (try? checkOrigin(item.id, source, kind: item.kind, installing: false)) != nil,
              Self.isVersion(item.version, newerThan: record.manifest.version) else {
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
        // Retain at most one shared download, only for this batch. Each member
        // still performs its own origin, revocation, signature and version checks.
        var shared: (url: URL, data: Data)?
        for update in updates {
            do {
                let item = update.item
                let record = try await installMarketplaceItem(item) { url in
                    guard try self.packageComponent(for: item) != nil else { return try await self.fetchData(from: url) }
                    if let shared, shared.url == url { return shared.data }
                    let data = try await self.fetchData(from: url)
                    shared = (url, data)
                    return data
                }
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
            commands: manifest.commands,
            features: manifest.features,
            settingsPages: manifest.settingsPages,
            bundledScript: resolvedScript,
            downloadURL: url.absoluteString,
            sha256: manifest.sha256,
            signature: manifest.signature,
            sourceID: "thirdparty.direct",
            sourceName: url.host ?? "直链安装"
        )
    }

    /// 统一拉取索引/插件资源：网络地址走 URLSession 并禁用本地缓存校验 HTTP 状态码，本地 file:// 索引直接读盘。
    private nonisolated func fetchData(from url: URL) async throws -> Data {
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
                guard let source = try? origin(of: item),
                      (try? checkOrigin(item.id, source, kind: item.kind, installing: false)) != nil else { continue }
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
        try await installMarketplaceItem(item, download: fetchData)
    }

    private func installMarketplaceItem(
        _ item: OneBoardMarketplaceItem,
        download: (URL) async throws -> Data
    ) async throws -> InstalledPluginRecord {
        try checkOrigin(item.id, origin(of: item), kind: item.kind)
        guard downloadingPluginIDs.insert(item.id).inserted else {
            throw OneBoardPluginValidationError.sourceConflict(item.id)
        }
        defer { downloadingPluginIDs.remove(item.id) }

        if let urlString = item.resolvedDownloadURL, let url = URL(string: urlString), item.bundledScript == nil {
            let data = try await download(url)
            let lowerPath = url.path.lowercased()
            if lowerPath.hasSuffix(".zip") || lowerPath.hasSuffix(".obplugin") || item.kind == .nativeBundle || item.kind == .helper {
                try verifyArchivePackage(data: data, item: item)
                let component = try packageComponent(for: item)
                let (stagingRoot, packageRoot) = try await Self.extractArchiveOffMainActor(
                    data: data, component: component, stagingDirectory: stagingDirectory)
                defer { try? FileManager.default.removeItem(at: stagingRoot) }
                return try finalizeExtractedArchive(packageRoot: packageRoot, item: item)
            }
            let script = String(data: data, encoding: .utf8) ?? ""
            return try installScript(item, script: script)
        }
        return try installMarketplaceItem(item)
    }

    private func packageComponent(for item: OneBoardMarketplaceItem) throws -> Component? {
        guard Self.member(item.id, in: marketplaceCatalog) == item else { return nil }
        guard item.kind == .nativeBundle,
              marketplaceCatalog.plugins.contains(item), officialPublicKeyBase64?.isEmpty == false,
              item.signature?.isEmpty == false, item.resolvedSHA256?.isEmpty == false else {
            throw OneBoardPluginValidationError.sourceConflict(item.id)
        }
        return Self.component(item.id)
    }

    private func verifyArchivePackage(data: Data, item: OneBoardMarketplaceItem) throws {
        let requiredPublicKey: String?
        if let configuredKey = officialPublicKeyBase64, !configuredKey.isEmpty {
            requiredPublicKey = (item.signature != nil || item.verified || item.id.hasPrefix("com.oneboard.plugin.")) ? configuredKey : nil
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

    private nonisolated static func extractArchiveOffMainActor(
        data: Data, component: Component?, stagingDirectory: URL
    ) async throws -> (stagingRoot: URL, packageRoot: URL) {
        try await Task.detached(priority: .userInitiated) {
            try Self.extractArchiveSync(data: data, component: component, stagingDirectory: stagingDirectory)
        }.value
    }

    private nonisolated static func extractArchiveSync(
        data: Data, component: Component?, stagingDirectory: URL
    ) throws -> (stagingRoot: URL, packageRoot: URL) {
        let fm = FileManager.default
        let stagingRoot = stagingDirectory.appendingPathComponent("oneboard-plugin-stage-\(UUID().uuidString)", isDirectory: true)
        let archiveFile = stagingRoot.appendingPathComponent("package.zip")
        let extractDir = stagingRoot.appendingPathComponent("extracted", isDirectory: true)
        do {
            try fm.createDirectory(at: extractDir, withIntermediateDirectories: true)
            try data.write(to: archiveFile, options: .atomic)

            let result = ProcessRunner.run(executablePath: "/usr/bin/ditto",
                                           arguments: ["-xk", archiveFile.path, extractDir.path], timeout: 60)
            guard result.exitCode == 0 else {
                throw OneBoardPluginValidationError.archiveExtractionFailed(result.stderrString)
            }
            if let component {
                let root = extractDir.appendingPathComponent(component.folder, isDirectory: true)
                let member = root.appendingPathComponent(component.id, isDirectory: true)
                for url in [root, member, member.appendingPathComponent("manifest.json")] {
                    guard try url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false else {
                        throw OneBoardPluginValidationError.sourceConflict(component.id)
                    }
                }
                return (stagingRoot, member)
            }
            let packageRoot = try locateManifestDirectoryStatic(in: extractDir)
            return (stagingRoot, packageRoot)
        } catch {
            try? fm.removeItem(at: stagingRoot)
            throw error
        }
    }

    private func finalizeExtractedArchive(packageRoot: URL, item: OneBoardMarketplaceItem) throws -> InstalledPluginRecord {
        let manifest = try OneBoardPluginManifestValidator.loadAndValidate(from: packageRoot)
        guard manifest.id == item.id, manifest.kind == item.kind, manifest.version == item.version else {
            throw OneBoardPluginValidationError.sourceConflict(item.id)
        }
        let source = try origin(of: item)
        try checkOrigin(item.id, source, kind: manifest.kind)
        if let expectedEntry = Self.component(item.id)?.entry {
            guard manifest.kind == .nativeBundle,
                  manifest.entry == expectedEntry, manifest.helperEntry == nil,
                  try packageRoot.appendingPathComponent(expectedEntry).resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false else {
                throw OneBoardPluginValidationError.sourceConflict(item.id)
            }
        }
        return try installStagedPackage(at: packageRoot, manifest: manifest, source: source,
                                        catalogTeam: item.expectedTeamID)
    }

    /// The staging directory belongs to the caller and receives the previous package on update.
    private func installStagedPackage(at packageRoot: URL, manifest: OneBoardPluginManifest,
                                      source: String, catalogTeam: String? = nil) throws -> InstalledPluginRecord {
        let fm = FileManager.default
        if revokedPluginIDs.contains(manifest.id) {
            throw OneBoardPluginValidationError.revokedPlugin(manifest.id)
        }
        if manifest.kind == .nativeBundle {
            let bundleURL = packageRoot.appendingPathComponent(manifest.entry)
            try OneBoardNativeCodeSignatureVerifier.verifyInProcess(
                at: bundleURL, manifestTeam: manifest.expectedTeamID, catalogTeam: catalogTeam
            )
        }

        try fm.createDirectory(at: pluginsRootURL, withIntermediateDirectories: true)
        let targetURL = pluginsRootURL.appendingPathComponent(manifest.id, isDirectory: true)
        let knowledge = OneBoardPluginID.localIntelligence
        let memory = OneBoardPluginID.screenMemory
        if manifest.id == knowledge || manifest.id == memory {
            guard manifest.kind == .nativeBundle,
                  manifest.entry == "LocalIntelligence.bundle", manifest.helperEntry == nil,
                  try packageRoot.appendingPathComponent(manifest.entry).resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false else {
                throw OneBoardPluginValidationError.sourceConflict(manifest.id)
            }
        }
        let previousCombined = installedPlugins.contains { $0.id == knowledge && $0.manifest.isCombinedIntelligence }
        let migrating = previousCombined && manifest.id == knowledge && !manifest.isCombinedIntelligence
        if (manifest.isCombinedIntelligence && isInstalled(memory)) || (manifest.id == memory && previousCombined) {
            throw OneBoardPluginValidationError.sourceConflict(manifest.id)
        }
        var stagedMemory: URL?
        let destination = pluginsRootURL.appendingPathComponent(memory)
        if migrating && !isInstalled(memory) && !userDefaults.bool(forKey: memoryRemovedKey) && !revokedPluginIDs.contains(memory) {
            try checkOrigin(memory, source, kind: .nativeBundle)
            guard source == "market", manifest.entry == "LocalIntelligence.bundle",
                  manifest.kind == .nativeBundle, !fm.fileExists(atPath: destination.path) else {
                throw OneBoardPluginValidationError.sourceConflict(memory)
            }
            // The companion manifest is sealed inside the signed engine. Never use a third-party catalog for migration.
            let directory = packageRoot.deletingLastPathComponent().appendingPathComponent(".memory-" + UUID().uuidString)
            try fm.createDirectory(at: directory, withIntermediateDirectories: false)
            let engine = packageRoot.appendingPathComponent(manifest.entry)
            guard clonefile(engine.path, directory.appendingPathComponent(manifest.entry).path, 0) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            try fm.copyItem(at: engine.appendingPathComponent("Contents/Resources/ScreenMemoryManifest.json"),
                            to: directory.appendingPathComponent("manifest.json"))
            let companion = try OneBoardPluginManifestValidator.loadAndValidate(from: directory)
            guard companion.id == memory, companion.kind == .nativeBundle, companion.entry == manifest.entry,
                  companion.helperEntry == nil else { throw OneBoardPluginValidationError.sourceConflict(memory) }
            stagedMemory = directory
        }
        let wasNativeLoaded = (nativeRuntimes[manifest.id]?.isLoaded == true)
        // 已加载的映像仍为原有界面服务，但旧请求必须在替换文件前失效。
        if wasNativeLoaded {
            replacingNativeIDs.insert(manifest.id)
            automationBroker?.providerDidChange(manifest.id)
        }
        defer { if wasNativeLoaded { replacingNativeIDs.remove(manifest.id) } }
        if fm.fileExists(atPath: targetURL.path) {
            guard renamex_np(packageRoot.path, targetURL.path, UInt32(RENAME_SWAP)) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
        } else {
            try fm.moveItem(at: packageRoot, to: targetURL)
        }
        if let stagedMemory {
            do { try fm.moveItem(at: stagedMemory, to: destination) }
            catch {
                guard renamex_np(packageRoot.path, targetURL.path, UInt32(RENAME_SWAP)) == 0 else {
                    throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
                }
                throw error
            }
            registry.inheritMemoryDisablement()
            userDefaults.set(source, forKey: receiptKey(memory))
            pendingRestartPluginIDs.insert(memory)
        }
        if !wasNativeLoaded {
            runtimes.removeValue(forKey: manifest.id)?.dispose()
            helperRuntimes.removeValue(forKey: manifest.id)?.stop()
        }
        if manifest.id == knowledge, !manifest.isCombinedIntelligence, !isInstalled(knowledge),
           !userDefaults.bool(forKey: knowledgeSeenKey), userDefaults.object(forKey: "screenMemoryFileIndexEnabled") == nil {
            // A fresh standalone install does not inherit the legacy implicit full-home scan.
            userDefaults.set(false, forKey: "screenMemoryFileIndexEnabled")
        }
        if manifest.id == memory { userDefaults.removeObject(forKey: memoryRemovedKey) }
        if manifest.id == OneBoardPluginID.fileStaging { userDefaults.removeObject(forKey: stagingRemovedKey) }
        userDefaults.set(source, forKey: receiptKey(manifest.id))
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
        let record = try loadPlugin(from: targetURL, isDeveloperLink: false, manifest: manifest)
        if stagedMemory != nil {
            _ = try loadPlugin(from: destination, isDeveloperLink: false)
            pendingRestartPluginIDs.remove(memory)
        }
        if manifest.id == OneBoardPluginID.finderEnhancements, registry.uninstalledPluginIDs.contains(manifest.id) {
            _ = registry.reinstallBuiltin(manifest.id)
        }
        pendingRestartPluginIDs.remove(manifest.id)
        persistInstalledSnapshot()
        appendLog(OneBoardPluginLogEntry(pluginID: manifest.id, level: "info", message: "Installed archive plugin \(manifest.name) v\(manifest.version)"))
        return record
    }

    /// 校验并解压 `.obplugin.zip` / `.zip` 官方或三方插件归档包到插件目录并加载。
    @discardableResult
    public func installPluginArchive(data: Data, item: OneBoardMarketplaceItem) throws -> InstalledPluginRecord {
        try verifyArchivePackage(data: data, item: item)
        let (stagingRoot, packageRoot) = try Self.extractArchiveSync(
            data: data, component: packageComponent(for: item), stagingDirectory: stagingDirectory)
        defer { try? FileManager.default.removeItem(at: stagingRoot) }
        return try finalizeExtractedArchive(packageRoot: packageRoot, item: item)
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
        automationBroker?.disconnectAll()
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

    private struct LocalPackage: Sendable {
        let sourcePath: String
        let folder: URL
        let manifest: OneBoardPluginManifest
    }

    private nonisolated static func stageLocal(_ directory: URL, root: URL) throws -> LocalPackage {
        let source = directory.resolvingSymlinksInPath()
        let manifest = try OneBoardPluginManifestValidator.loadAndValidate(from: source)
        let path = source.path + "/"
        let destination = root.appendingPathComponent(manifest.id).resolvingSymlinksInPath().path + "/"
        guard !path.hasPrefix(destination), !destination.hasPrefix(path) else {
            throw OneBoardPluginValidationError.sourceConflict(manifest.id)
        }
        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let staged = root.appendingPathComponent(".install-" + UUID().uuidString)
        do {
            try Task.checkCancellation()
            try fm.copyItem(at: source, to: staged)
            guard try OneBoardPluginManifestValidator.loadAndValidate(from: staged) == manifest else {
                throw OneBoardPluginValidationError.sourceConflict(manifest.id)
            }
            return LocalPackage(sourcePath: source.path, folder: staged, manifest: manifest)
        } catch {
            try? fm.removeItem(at: staged)
            throw error
        }
    }

    private func commitLocal(_ package: LocalPackage) throws -> InstalledPluginRecord {
        defer { try? FileManager.default.removeItem(at: package.folder) }
        try Task.checkCancellation()
        let source = "local." + fingerprint(package.sourcePath)
        try checkOrigin(package.manifest.id, source, kind: package.manifest.kind)
        return try installStagedPackage(at: package.folder, manifest: package.manifest, source: source)
    }

    private let localImport = ResourceManager.BoundedTaskScheduler(capacity: 1)

    @concurrent private static func stageLocalOffMain(_ directory: URL, root: URL) async throws -> LocalPackage {
        try stageLocal(directory, root: root)
    }

    @discardableResult
    public func installLocalPluginAsync(from sourceDirectoryURL: URL) async throws -> InstalledPluginRecord {
        let id = UUID().uuidString
        guard localImport.tryEnqueue(taskId: id) else {
            throw POSIXError(.EBUSY)
        }
        defer { localImport.remove(taskId: id) }
        let package = try await Self.stageLocalOffMain(sourceDirectoryURL, root: pluginsRootURL)
        return try commitLocal(package)
    }

    @discardableResult
    public func installLocalPlugin(from sourceDirectoryURL: URL) throws -> InstalledPluginRecord {
        try commitLocal(Self.stageLocal(sourceDirectoryURL, root: pluginsRootURL))
    }

    @discardableResult
    public func installMarketplaceItem(_ item: OneBoardMarketplaceItem) throws -> InstalledPluginRecord {
        try installScript(item, script: item.bundledScript)
    }

    private func installScript(_ item: OneBoardMarketplaceItem, script: String?) throws -> InstalledPluginRecord {
        if revokedPluginIDs.contains(item.id) {
            throw OneBoardPluginValidationError.revokedPlugin(item.id)
        }
        let scriptSource = script ?? """
        oneboard.registerCommand("run", \(Self.jsonLiteral(item.name)), function(input) {
            oneboard.log("info", "Executed " + oneboard.pluginID);
            return input || "OK";
        });
        """
        let scriptData = Data(scriptSource.utf8)
        let requiredPublicKey: String?
        if let configuredKey = officialPublicKeyBase64, !configuredKey.isEmpty {
            requiredPublicKey = (item.signature != nil || item.resolvedDownloadURL != nil || item.id.hasPrefix("com.oneboard.plugin.")) ? configuredKey : nil
        } else {
            requiredPublicKey = nil
        }
        try OneBoardPluginSignatureVerifier.verifyPackage(
            pluginID: item.id,
            payload: scriptData,
            expectedSHA256: item.resolvedSHA256,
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
            commands: item.commands,
            features: item.features,
            settingsPages: item.settingsPages,
            sha256: item.resolvedSHA256,
            signature: item.signature
        )
        try OneBoardPluginManifestValidator.validate(manifest)

        try FileManager.default.createDirectory(at: pluginsRootURL, withIntermediateDirectories: true)
        let source = try origin(of: item)
        try checkOrigin(item.id, source, kind: item.kind)
        let targetURL = pluginsRootURL.appendingPathComponent(".install-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: targetURL, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: targetURL) }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let manifestData = try encoder.encode(manifest)
        try manifestData.write(to: targetURL.appendingPathComponent("manifest.json"), options: .atomic)
        try scriptData.write(to: targetURL.appendingPathComponent("main.js"), options: .atomic)
        return try installStagedPackage(at: targetURL, manifest: manifest, source: source)
    }

    @discardableResult
    public func linkDeveloperPlugin(at directoryURL: URL) throws -> InstalledPluginRecord {
        let record = try loadPlugin(from: directoryURL, isDeveloperLink: true)
        var paths = userDefaults.stringArray(forKey: devLinksStorageKey) ?? []
        let standardized = directoryURL.standardizedFileURL.path
        if !paths.contains(standardized) {
            paths.append(standardized)
            userDefaults.set(paths, forKey: devLinksStorageKey)
        }
        return record
    }

    @discardableResult
    public func reloadPlugin(id: String) throws -> InstalledPluginRecord {
        guard let existing = installedPlugins.first(where: { $0.id == id }) else {
            throw OneBoardPluginValidationError.missingEntryFile(id)
        }
        let incoming = try OneBoardPluginManifestValidator.loadAndValidate(from: existing.directoryURL)
        guard incoming.id == id else { throw OneBoardPluginValidationError.sourceConflict(id) }
        try validateLoad(incoming, at: existing.directoryURL, developer: existing.isDeveloperLink)
        featureSessions[id] = nil
        automationBroker?.providerDidChange(id)
        runtimes[id]?.dispose()
        runtimes.removeValue(forKey: id)
        helperRuntimes[id]?.stop()
        helperRuntimes.removeValue(forKey: id)
        nativeRuntimes[id]?.unload()
        nativeRuntimes.removeValue(forKey: id)
        return try loadPlugin(from: existing.directoryURL, isDeveloperLink: existing.isDeveloperLink)
    }

    /// 彻底卸载插件：停止所有运行时、从注册表注销、物理删除本地插件包目录；可选清理本地插件数据目录（绝不触碰 iCloud 备份）。
    private let knowledgeSeenKey = "oneboard.plugins.local-intelligence.previously-installed"
    private let memoryRemovedKey = "oneboard.plugins.screen-memory.removed"

    public func uninstallPlugin(id: String, removeLocalData: Bool = false) throws {
        try checkIntelligenceTransition(id)
        guard let existing = installedPlugins.first(where: { $0.id == id }) else { return }
        featureSessions[id] = nil
        automationBroker?.providerDidChange(id)
        runtimes[id]?.dispose()
        runtimes.removeValue(forKey: id)
        helperRuntimes[id]?.stop()
        helperRuntimes.removeValue(forKey: id)
        // Let Todo distinguish an uninstall from ordinary app termination.
        let removedTodo = id == OneBoardPluginID.todo ? nativeRuntimes.removeValue(forKey: id) : nil
        nativeRuntimes[id]?.unload()
        nativeRuntimes.removeValue(forKey: id)
        if id == OneBoardPluginID.finderEnhancements {
            registry.removeFinderBundle(keepData: !removeLocalData)
        } else {
            registry.unload(id, preserveDisabledState: !removeLocalData &&
                (Self.component(id) != nil || id == OneBoardPluginID.localIntelligence || id == OneBoardPluginID.screenMemory))
        }
        removedTodo?.unload()
        JSPluginRuntime.clearKVStorage(for: id, userDefaults: userDefaults)
        installedPlugins.removeAll { $0.id == id }

        if existing.isDeveloperLink {
            var paths = userDefaults.stringArray(forKey: devLinksStorageKey) ?? []
            paths.removeAll { $0 == existing.directoryURL.standardizedFileURL.path }
            userDefaults.set(paths, forKey: devLinksStorageKey)
        } else if FileManager.default.fileExists(atPath: existing.directoryURL.path) {
            try FileManager.default.removeItem(at: existing.directoryURL)
        }

        if id == OneBoardPluginID.fileStaging { userDefaults.set(true, forKey: stagingRemovedKey) }
        if id == OneBoardPluginID.localIntelligence { userDefaults.set(true, forKey: knowledgeSeenKey) }
        if id == OneBoardPluginID.screenMemory { userDefaults.set(true, forKey: memoryRemovedKey) }
        pendingRestartPluginIDs.remove(id)
        userDefaults.removeObject(forKey: receiptKey(id))
        rebuildThirdPartyCatalogItems()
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
    }

    private func persistInstalledSnapshot() {
        let snapshot = registry.exportStateSnapshot()
        try? FileManager.default.createDirectory(at: pluginsRootURL, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(snapshot) {
            try? data.write(to: pluginsRootURL.appendingPathComponent("installedPlugins.json"), options: .atomic)
        }
    }

    // A disabled, reloaded or replaced provider invalidates pending feature requests.
    private var featureSessions: [String: UUID] = [:]

    // 仅在已授权的调用方创建目录后连接。正常启动不初始化自动化服务。
    weak var automationBroker: AutomationBroker?
    private var replacingNativeIDs: Set<String> = []

    func automationProvider(_ id: String) -> (runtime: NativeBundlePluginRuntime, session: UUID)? {
        guard id.hasPrefix("com.oneboard.plugin."),
              let runtime = activeNativeRuntime(id), runtime.hasSignedAutomationEntry,
              let session = featureSessions[id], !pendingRestartPluginIDs.contains(id), !replacingNativeIDs.contains(id),
              let installed = installedPlugins.first(where: { $0.id == id }),
              !installed.isDeveloperLink, installed.lastError == nil, installed.manifest == runtime.manifest,
              installed.directoryURL.standardizedFileURL == pluginsRootURL.appendingPathComponent(id, isDirectory: true).standardizedFileURL,
              userDefaults.string(forKey: receiptKey(id)).map({ $0 == "market" }) ?? true else { return nil }
        return (runtime, session)
    }

    public func featureRuntimeID(_ id: String) -> UUID? {
        guard canRunFeature(id) else { return nil }
        return featureSessions[id]
    }

    public func canRunFeature(_ id: String, command: String? = nil) -> Bool {
        // 更新后磁盘清单可能已指向新版。旧映像保留给已有界面，不接收新清单的动作。
        guard !isSafeMode, !revokedPluginIDs.contains(id), registry.isActive(id),
              !replacingNativeIDs.contains(id), !pendingRestartPluginIDs.contains(id) else { return false }
        guard let runtime = runtimes[id] else { return command == nil && activeNativeRuntime(id) != nil }
        guard !runtime.isFaulted else { return false }
        guard let command else { return true }
        return runtime.registeredCommands.contains { $0.id == command }
    }

    public func activeFeatureManifests() -> [OneBoardPluginManifest] {
        installedPlugins.compactMap { record in
            guard record.manifest.features?.isEmpty == false, record.lastError == nil,
                  canRunFeature(record.id) else { return nil }
            return record.manifest
        }
    }

    public func invokeCommand(pluginID: String, commandID: String, input: String = "") throws -> String {
        guard canRunFeature(pluginID, command: commandID), let runtime = runtimes[pluginID] else {
            throw OneBoardPluginValidationError.commandNotFound(commandID)
        }
        return try runtime.invokeCommand(commandID, input: input)
    }

    public func invokeCommandAsync(pluginID: String, commandID: String, input: String = "") async throws -> String {
        guard canRunFeature(pluginID, command: commandID), let runtime = runtimes[pluginID] else {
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
            commands: [OneBoardPluginCommandManifest(id: "greet", title: "Say Hello", keyword: "hello")],
            features: [.init(id: "greet", title: "Say Hello", command: "greet", menu: true, shortcut: true)]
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
    }

    public func clearLogs() {
        logs.removeAll()
    }

    private func loadPlugin(from directoryURL: URL, isDeveloperLink: Bool, notifyChange: Bool = true,
                            manifest prepared: OneBoardPluginManifest? = nil) throws -> InstalledPluginRecord {
        let manifest = try prepared ?? OneBoardPluginManifestValidator.loadAndValidate(from: directoryURL)
        try validateLoad(manifest, at: directoryURL, developer: isDeveloperLink)
        if (manifest.id == OneBoardPluginID.screenMemory && installedPlugins.contains(where: { $0.manifest.isCombinedIntelligence })) ||
            (manifest.isCombinedIntelligence && isInstalled(OneBoardPluginID.screenMemory)) {
            throw OneBoardPluginValidationError.sourceConflict(manifest.id)
        }
        if revokedPluginIDs.contains(manifest.id) {
            if registry.canonicalID(manifest.id) == manifest.id { registry.disable(manifest.id) }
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

        let entryURL = directoryURL.appendingPathComponent(manifest.entry)
        let companionHelperURL = manifest.helperEntry.map { directoryURL.appendingPathComponent($0) }
        let pluginID = manifest.id

        registry.registerDescriptor(
            descriptor,
            replacingExternal: installedPlugins.contains { $0.id == pluginID },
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
                self?.featureSessions[pluginID] = nil
                self?.automationBroker?.providerDidChange(pluginID)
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
        automationBroker?.providerDidChange(pluginID)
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
            featureSessions[manifest.id] = UUID()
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

    private func activeNativeRuntime(_ id: String) -> NativeBundlePluginRuntime? {
        guard !isSafeMode, !revokedPluginIDs.contains(id), registry.isActive(id),
              let runtime = nativeRuntimes[id], runtime.isActive else { return nil }
        return runtime
    }

    /// 返回指定原生插件当前是否已有活跃的进程内运行时（含待重启期间继续服务旧界面的映像）。
    public func hasActiveNativeRuntime(_ pluginID: String) -> Bool {
        activeNativeRuntime(pluginID) != nil
    }

    public func makeSettingsViewController(forPluginID pluginID: String, slot: String) -> NSViewController? {
        activeNativeRuntime(pluginID)?.makeSettingsViewController(forSlot: slot)
    }

    /// 汇总当前已安装且已启用的外部插件声明式设置页。
    public func activePluginSettingsPages() -> [(pluginID: String, kind: OneBoardPluginKind, page: OneBoardPluginSettingsPageManifest)] {
        var result: [(pluginID: String, kind: OneBoardPluginKind, page: OneBoardPluginSettingsPageManifest)] = []
        for record in installedPlugins where registry.isActive(record.id) {
            let manifest = nativeRuntimes[record.id]?.manifest ?? record.manifest
            guard let pages = manifest.settingsPages, !pages.isEmpty else { continue }
            for page in pages {
                result.append((pluginID: record.id, kind: record.manifest.kind, page: page))
            }
        }
        return result
    }

    public func readJSPluginConfig(pluginID: String, key: String) -> String? {
        userDefaults.string(forKey: JSPluginRuntime.Storage(pluginID, configuration: true).key(key))
    }

    public func writeJSPluginConfig(pluginID: String, key: String, value: String) {
        userDefaults.set(value, forKey: JSPluginRuntime.Storage(pluginID, configuration: true).key(key))
        runtimes[pluginID]?.notifyConfigChanged(key: key, value: value)
    }

    public func invokeJSPluginAction(pluginID: String, actionID: String) async throws -> String {
        guard canRunFeature(pluginID), let runtime = runtimes[pluginID] else {
            throw OneBoardPluginValidationError.commandNotFound(actionID)
        }
        return try await runtime.invokeAction(actionID)
    }

    @discardableResult
    public func performAction(forPluginID pluginID: String, action: String, payloadJSON: String? = nil) -> String? {
        guard !revokedPluginIDs.contains(pluginID) else { return nil }
        let requested = pluginID == OneBoardPluginID.localIntelligence && action == "searchMemory"
            ? OneBoardPluginID.screenMemory : pluginID
        let owner = registry.canonicalID(requested)
        guard let runtime = activeNativeRuntime(owner) else {
            if owner != pluginID { AppLogger.app.debug("[PluginRoute] Legacy provider unavailable") }
            return nil
        }
        return runtime.performAction(action, payloadJSON: payloadJSON)
    }

    @MainActor
    public func broadcastEvent(topic: String, payloadJSON: String? = nil) {
        for id in nativeRuntimes.keys {
            activeNativeRuntime(id)?.receiveEvent(topic: topic, payloadJSON: payloadJSON)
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
        guard let runtime = activeNativeRuntime(pluginID) else { return false }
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
            stagingDirectory: stagingDirectory,
            onLog: { [weak self] entry in
                self?.appendLog(entry)
            }
        )
        do {
            try runtime.activate(verifySignature: true)
            nativeRuntimes[manifest.id] = runtime
            featureSessions[manifest.id] = UUID()
            automationBroker?.providerDidChange(manifest.id)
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

private extension OneBoardPluginManifest {
    var isCombinedIntelligence: Bool {
        id == OneBoardPluginID.localIntelligence && systemPermissions?.contains { $0.kind == .screenRecording } == true
    }
}
