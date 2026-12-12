import Combine
import Foundation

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
    @Published public private(set) var lastMarketplaceError: String?

    public var hostBridge = OneBoardPluginHostBridge()
    public var officialPublicKeyBase64: String?
    public let pluginsRootURL: URL

    private let registry: FeaturePluginRegistry
    private let userDefaults: UserDefaults
    private let devLinksStorageKey: String
    private let marketplaceURLStorageKey = "oneboard.plugins.marketplace_url"
    private let marketplaceSourcesStorageKey = "oneboard.plugins.marketplace_sources"
    @Published public private(set) var downloadingPluginIDs: Set<String> = []

    private var runtimes: [String: JSPluginRuntime] = [:]
    private var helperRuntimes: [String: HostManagedHelperRuntime] = [:]
    private var nativeRuntimes: [String: NativeBundlePluginRuntime] = [:]
    private var revokedPluginIDs: Set<String>
    private var cachedThirdPartyItemsBySource: [String: [OneBoardMarketplaceItem]] = [:]

    public var marketplaceIndexURLString: String {
        get { userDefaults.string(forKey: marketplaceURLStorageKey) ?? "" }
        set { userDefaults.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: marketplaceURLStorageKey) }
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
           let cached = try? JSONDecoder().decode(OneBoardMarketplaceCatalog.self, from: cachedData),
           !cached.plugins.isEmpty {
            catalog = cached
        } else {
            catalog = Self.defaultMarketplaceCatalog()
        }
        self.marketplaceCatalog = catalog
        self.revokedPluginIDs = Set(catalog.revoked)
        self.marketplaceSources = Self.loadMarketplaceSources(
            from: userDefaults,
            key: marketplaceSourcesStorageKey,
            officialCount: catalog.plugins.count
        )
        self.loadCachedThirdPartySources()
    }

    public func bootstrap(safeMode: Bool = false) {
        self.isSafeMode = safeMode
        try? FileManager.default.createDirectory(at: pluginsRootURL, withIntermediateDirectories: true)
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
                _ = try? loadPlugin(from: dirURL, isDeveloperLink: false)
            }
        }

        let devPaths = userDefaults.stringArray(forKey: devLinksStorageKey) ?? []
        for path in devPaths {
            let dirURL = URL(fileURLWithPath: path, isDirectory: true)
            guard FileManager.default.fileExists(atPath: dirURL.path) else { continue }
            _ = try? loadPlugin(from: dirURL, isDeveloperLink: true)
        }
    }

    public func applyMarketplaceCatalog(_ catalog: OneBoardMarketplaceCatalog, saveCache: Bool = true) {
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
    }

    public func refreshMarketplace(from url: URL) async {
        isRefreshingMarketplace = true
        lastMarketplaceError = nil
        defer { isRefreshingMarketplace = false }
        do {
            let data = try await fetchData(from: url)
            let catalog = try JSONDecoder().decode(OneBoardMarketplaceCatalog.self, from: data)
            applyMarketplaceCatalog(catalog, saveCache: true)
            appendLog(OneBoardPluginLogEntry(pluginID: "marketplace", level: "info", message: "Refreshed catalog (\(catalog.plugins.count) plugins)"))
        } catch {
            lastMarketplaceError = error.localizedDescription
            appendLog(OneBoardPluginLogEntry(pluginID: "marketplace", level: "error", message: "Refresh failed: \(error.localizedDescription)"))
        }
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
        guard !source.isOfficial, let url = URL(string: source.urlString) else { return }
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
                    author: item.author,
                    summary: item.summary,
                    category: item.category,
                    kind: item.kind,
                    icon: item.icon,
                    sizeLabel: item.sizeLabel,
                    verified: false,
                    permissions: item.permissions,
                    bundledScript: item.bundledScript,
                    downloadURL: item.downloadURL,
                    sha256: item.sha256,
                    signature: item.signature,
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
        for source in marketplaceSources where !source.isOfficial && source.isEnabled {
            await refreshMarketplaceSource(id: source.id)
        }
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
            bundledScript: resolvedScript,
            downloadURL: entryURL?.absoluteString ?? url.absoluteString,
            sha256: manifest.sha256,
            signature: manifest.signature,
            sourceID: "thirdparty.direct",
            sourceName: url.host ?? "直链安装"
        )
    }

    /// 统一拉取索引/插件资源：网络地址走 URLSession，本地 file:// 索引直接读盘（便于离线镜像与调试）。
    private func fetchData(from url: URL) async throws -> Data {
        if url.isFileURL {
            return try Data(contentsOf: url)
        }
        let (data, _) = try await URLSession.shared.data(from: url)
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
        officialCount: Int
    ) -> [OneBoardMarketplaceSource] {
        let official = OneBoardMarketplaceSource(
            id: OneBoardMarketplaceSource.officialID,
            name: "OneBoard 官方市场",
            urlString: "builtin://official",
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
        downloadingPluginIDs.insert(item.id)
        defer { downloadingPluginIDs.remove(item.id) }

        if let urlString = item.resolvedDownloadURL, let url = URL(string: urlString), item.bundledScript == nil {
            let data = try await fetchData(from: url)
            let lowerPath = url.path.lowercased()
            if lowerPath.hasSuffix(".zip") || lowerPath.hasSuffix(".obplugin") || item.kind == .nativeBundle || item.kind == .helper {
                return try installPluginArchive(data: data, item: item)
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
    }

    /// 校验并解压 `.obplugin.zip` / `.zip` 官方或三方插件归档包到插件目录并加载。
    @discardableResult
    public func installPluginArchive(data: Data, item: OneBoardMarketplaceItem) throws -> InstalledPluginRecord {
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

        let fm = FileManager.default
        let stagingRoot = fm.temporaryDirectory.appendingPathComponent("oneboard-plugin-stage-\(UUID().uuidString)", isDirectory: true)
        let archiveFile = stagingRoot.appendingPathComponent("package.zip")
        let extractDir = stagingRoot.appendingPathComponent("extracted", isDirectory: true)
        defer { try? fm.removeItem(at: stagingRoot) }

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

        let packageRoot = try locateManifestDirectory(in: extractDir)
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
        if fm.fileExists(atPath: targetURL.path) {
            try fm.removeItem(at: targetURL)
        }
        try fm.moveItem(at: packageRoot, to: targetURL)
        let record = try loadPlugin(from: targetURL, isDeveloperLink: false)
        persistInstalledSnapshot()
        appendLog(OneBoardPluginLogEntry(pluginID: manifest.id, level: "info", message: "Installed archive plugin \(manifest.name) v\(manifest.version)"))
        return record
    }

    private func locateManifestDirectory(in extractDir: URL) throws -> URL {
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
    }

    @discardableResult
    public func installMarketplaceItem(_ item: OneBoardMarketplaceItem) throws -> InstalledPluginRecord {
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
    }

    public func clearLogs() {
        logs.removeAll()
    }

    private func loadPlugin(from directoryURL: URL, isDeveloperLink: Bool) throws -> InstalledPluginRecord {
        let manifest = try OneBoardPluginManifestValidator.loadAndValidate(from: directoryURL)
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

        let entryURL = directoryURL.appendingPathComponent(manifest.entry)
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

    @discardableResult
    private func startNativeBundleIfNeeded(manifest: OneBoardPluginManifest, bundleURL: URL) -> String? {
        guard manifest.kind == .nativeBundle else { return nil }
        let runtime = nativeRuntimes[manifest.id] ?? NativeBundlePluginRuntime(
            manifest: manifest,
            bundleURL: bundleURL,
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
        OneBoardMarketplaceCatalog(
            schemaVersion: 1,
            revoked: [],
            plugins: [
                OneBoardMarketplaceItem(
                    id: "com.oneboard.market.case-converter",
                    name: "命名风格互转",
                    version: "1.0.0",
                    author: "OneBoard Official",
                    summary: "在 camelCase、snake_case 与 kebab-case 之间快速转换文本。",
                    category: .developer,
                    kind: .js,
                    icon: "textformat.abc",
                    sizeLabel: "4 KB",
                    verified: true,
                    permissions: [.launcherCommands, .clipboardRead, .clipboardWrite],
                    bundledScript: """
                    oneboard.registerCommand("to_snake", "转为 snake_case", function(input) {
                        const src = input || oneboard.clipboard.read() || "helloWorld";
                        const out = src.replace(/([a-z0-9])([A-Z])/g, "$1_$2").replace(/[-\\s]+/g, "_").toLowerCase();
                        oneboard.log("info", "Converted to snake_case: " + out);
                        return out;
                    });
                    """
                ),
                OneBoardMarketplaceItem(
                    id: "com.oneboard.market.timestamp-helper",
                    name: "时间戳速算",
                    version: "1.0.0",
                    author: "OneBoard Official",
                    summary: "返回当前秒/毫秒 Unix 时间戳或将输入时间戳格式化为 ISO 时间。",
                    category: .developer,
                    kind: .js,
                    icon: "clock.badge.checkmark",
                    sizeLabel: "3 KB",
                    verified: true,
                    permissions: [.launcherCommands],
                    bundledScript: """
                    oneboard.registerCommand("now", "当前时间戳", function(input) {
                        const trimmed = (input || "").trim();
                        if (/^\\d{10,13}$/.test(trimmed)) {
                            const ms = trimmed.length === 10 ? Number(trimmed) * 1000 : Number(trimmed);
                            const iso = new Date(ms).toISOString();
                            oneboard.log("info", "Parsed timestamp: " + iso);
                            return iso;
                        }
                        const sec = Math.floor(Date.now() / 1000);
                        oneboard.log("info", "Current unix seconds: " + sec);
                        return String(sec);
                    });
                    """
                ),
                OneBoardMarketplaceItem(
                    id: "com.oneboard.market.text-redact",
                    name: "快捷文本脱敏",
                    version: "1.0.0",
                    author: "OneBoard Official",
                    summary: "一键遮蔽文本中的手机号、邮箱和常见 API Key 前缀。",
                    category: .dailyTools,
                    kind: .js,
                    icon: "eye.slash.fill",
                    sizeLabel: "4 KB",
                    verified: true,
                    permissions: [.launcherCommands, .clipboardRead, .clipboardWrite],
                    bundledScript: """
                    oneboard.registerCommand("redact", "脱敏敏感文本", function(input) {
                        const src = input || oneboard.clipboard.read() || "";
                        const out = src
                            .replace(/\\b1[3-9]\\d{9}\\b/g, "1**********")
                            .replace(/[\\w.+-]+@[\\w-]+\\.[\\w.-]+/g, "***@***")
                            .replace(/sk-[A-Za-z0-9_-]{8,}/g, "sk-********");
                        oneboard.log("info", "Redacted text length=" + out.length);
                        return out;
                    });
                    """
                ),
            ]
        )
    }
}
