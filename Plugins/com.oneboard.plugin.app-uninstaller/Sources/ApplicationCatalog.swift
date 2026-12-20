import AppKit

struct ManagedApplication: Identifiable, Sendable, Equatable {
    var url: URL
    let bundleID: String
    let title: String
    let version: String
    let removable: Bool
    var removed = false
    // 管理窗口主动卸载后原路径已失效，保留本次扫描识别到的扩展和共享容器。
    var removedInfo: TrashedAppInfo?
    var id: String { removed ? "removed:" + bundleID : url.path }
    // 仅用于显示与搜索，推断的名称不参与文件匹配。
    static func residualTitle(for id: String) -> String {
        var parts = id.split(separator: ".")
        let suffixes = ["app", "mac", "macos", "osx", "desktop", "client"]
        while parts.count > 2, let last = parts.last, suffixes.contains(last.lowercased()) {
            parts.removeLast()
        }
        guard let last = parts.last, last.contains(where: \.isLetter) else { return id }
        let name = String(last)
            .replacingOccurrences(of: #"[-_]+"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"([a-z0-9])([A-Z])"#, with: "$1 $2", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        return name == name.lowercased() ? name.prefix(1).uppercased() + name.dropFirst() : name
    }

    var subtitle: String {
        [version, bundleID == title ? "" : bundleID].filter { !$0.isEmpty }.joined(separator: " · ")
    }
    var system: Bool { url.path.hasPrefix("/System/") || bundleID.hasPrefix("com.apple.") }
}

/// 管理窗口和卸载监听共用。串行读取磁盘，切换选择时取消旧任务。
actor ApplicationCatalog {
    static let shared = ApplicationCatalog()
    private let files: FileManager
    private let home: URL
    private let identities: ApplicationIdentityCache

    // 短时间切换详情复用一次发现结果。刷新与实际删除均重新读取，卸载立即失效。
    private var componentSnapshot: (expires: ContinuousClock.Instant, value: InstalledComponents)?

    private func componentsForDisplay(refresh: Bool = false) -> InstalledComponents {
        if !refresh, let snapshot = componentSnapshot, snapshot.expires > .now { return snapshot.value }
        let value = InstalledComponents(home: home, files: files)
        componentSnapshot = !Task.isCancelled && value.canCache ? (.now + .seconds(10), value) : nil
        return value
    }

    private let isRegistered: @Sendable (String) -> Bool

    init(home: URL = FileManager.default.homeDirectoryForCurrentUser, files: FileManager = .default,
         isRegistered: @escaping @Sendable (String) -> Bool = { AppLeftoverScanner.registeredClient($0) }) {
        self.isRegistered = isRegistered
        self.files = files
        self.home = home
        identities = ApplicationIdentityCache(home: home)
    }

    static func app(at url: URL, files: FileManager = .default) -> ManagedApplication? {
        guard url.pathExtension.lowercased() == "app",
              let data = try? Data(contentsOf: url.appendingPathComponent("Contents/Info.plist")),
              let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let id = info["CFBundleIdentifier"] as? String, !id.isEmpty else { return nil }
        let name = FileManager.default.displayName(atPath: url.path)
        return ManagedApplication(url: url, bundleID: id, title: name.hasSuffix(".app") ? String(name.dropLast(4)) : name,
            version: info["CFBundleShortVersionString"] as? String ?? "", removable: PluginApplicationPolicy.canTrash(url, id: id, files: files))
    }

    func icon(for row: ManagedApplication) -> NSImage? {
        guard !Task.isCancelled else { return nil }
        if row.url.pathExtension.lowercased() == "app", !row.removed || Self.app(at: row.url)?.bundleID == row.bundleID {
            return NSWorkspace.shared.icon(forFile: row.url.path)
        }
        guard row.removed, let data = identities.read(row.bundleID)?.icon else { return nil }
        return NSImage(data: data)
    }

    func rememberInstalled(_ urls: [URL]) async {
        defer { identities.prune() }
        for url in urls.prefix(ApplicationIdentityCache.limit) {
            guard !Task.isCancelled else { return }
            autoreleasepool {
                // 每次让出执行权后复核本体，避免延迟的索引任务写回已清理的缓存。
                if let row = Self.app(at: url) { identities.save(row) }
            }
            await Task.yield()
        }
    }

    func applications() -> [ManagedApplication] {
        var seen = Set<String>()
        var result: [ManagedApplication] = []
        let roots = ["/Applications", home.path + "/Applications",
                     "/System/Applications", "/System/Cryptexes/App/System/Applications", "/System/Library/CoreServices/Applications"]
        for path in roots {
            guard let iterator = files.enumerator(at: URL(fileURLWithPath: path), includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsPackageDescendants, .skipsHiddenFiles]) else { continue }
            for case let url as URL in iterator {
                if Task.isCancelled { return [] }
                if iterator.level >= 3 { iterator.skipDescendants() }
                guard url.pathExtension.lowercased() == "app" else { continue }
                iterator.skipDescendants()
                guard seen.insert(url.resolvingSymlinksInPath().path).inserted, let row = Self.app(at: url) else { continue }
                result.append(row)
            }
        }
        return result.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    private func inUse(_ id: String) -> Bool {
        if !NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty { return true }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return false }
        return !url.path.contains("/.Trash/") && files.fileExists(atPath: url.path)
    }

    // 仅列出待核实的标识。不能把未注册的组件或偏好文件直接判作垃圾。
    func removedCandidates(
        installed: Set<String>,
        knownNames: [String: String] = [:],
        systemTCC: URL = URL(fileURLWithPath: "/Library/Application Support/com.apple.TCC/TCC.db")
    ) -> [ManagedApplication] {
        let active = Set(installed.map { $0.lowercased() })
        let components = componentsForDisplay(refresh: true)
        let trash = home.appendingPathComponent(".Trash")
        let library = home.appendingPathComponent("Library")
        var known: [String: ManagedApplication] = [:]
        for url in (try? files.contentsOfDirectory(at: trash, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? [] {
            if Task.isCancelled { return [] }
            guard var app = Self.app(at: url), !PluginApplicationPolicy.protectedID(app.bundleID),
                  !active.contains(app.bundleID.lowercased()), !components.contains(app.bundleID), !inUse(app.bundleID) else { continue }
            app.removed = true
            known[app.bundleID.lowercased()] = app
        }
        var associated = Set<String>()
        for app in known.values {
            if Task.isCancelled { return [] }
            associated.formUnion(InstalledComponents.embeddedIDs(in: app.url, id: app.bundleID, files: files))
        }
        let shared = AppLeftoverScanner.SharedContainers(library: library, files: files)
        let prefs = library.appendingPathComponent("Preferences")
        let ids = Set(((try? files.contentsOfDirectory(atPath: prefs.path)) ?? []).filter { $0.hasSuffix(".plist") }.map { String($0.dropLast(6)) })
        let cached = identities.prune()
        var candidates = AppLeftoverScanner.integrationCandidates(in: library)
        // 已知应用仍须有真实文件或授权作为证据，缓存本身不能生成残留。
        candidates.formUnion(ids.filter { cached.contains($0.lowercased()) })
        for dir in ["Caches", "HTTPStorages", "Application Support", "Containers", "WebKit", "Application Scripts", "Logs", "Saved Application State", "LaunchAgents", "Cookies"] {
            let entries = (try? files.contentsOfDirectory(atPath: library.appendingPathComponent(dir).path)) ?? []
            let suffix = ["Saved Application State": ".savedState", "LaunchAgents": ".plist", "Cookies": ".binarycookies", "Logs": ".log"][dir]
            let names = entries.map { name in
                guard let suffix, name.hasSuffix(suffix) else { return name }
                return String(name.dropLast(suffix.count))
            }
            candidates.formUnion(names.filter { ids.contains($0) || cached.contains($0.lowercased()) })
        }
        var permissionClients = Set<String>()
        let isRealHome = home.standardizedFileURL.path == FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
        if !isRealHome || PluginHostBridge.hasFullDiskAccess() {
            permissionClients.formUnion(AppLeftoverScanner.activeGrants(at: library.appendingPathComponent("Application Support/com.apple.TCC/TCC.db"), system: false).map(\.0))
            permissionClients.formUnion(AppLeftoverScanner.activeGrants(at: systemTCC, system: true).map(\.0))
            // 文件候选不依赖应用注册状态，只有授权的候选须先确认能定位应用。
            permissionClients = permissionClients.filter { id in
                !Task.isCancelled && !active.contains(id.lowercased()) && isRegistered(id)
            }
            candidates.formUnion(permissionClients)
        }
        for id in candidates.sorted() {
            let key = id.lowercased()
            if Task.isCancelled { return [] }
            guard !PluginApplicationPolicy.protectedID(id), id.contains("."),
                  !AppLeftoverScanner.SharedContainers.isProtected(id), !shared.isGroup(id),
                  (id.split(separator: ".").count >= 3 || cached.contains(key) || permissionClients.contains(id)),
                  id.utf8.count < 256, !active.contains(key), !components.contains(key), !associated.contains(key), known[key] == nil,
                  !active.contains(where: { key.hasPrefix($0 + ".") || $0.hasPrefix(key + ".") }),
                  !inUse(id) else { continue }
            known[key] = ManagedApplication(url: prefs.appendingPathComponent(id + ".plist"), bundleID: id,
                title: identities.read(id)?.title ?? knownNames[key] ?? ManagedApplication.residualTitle(for: id), version: "", removable: false, removed: true)
        }
        return known.values.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    func scan(_ row: ManagedApplication, includeSystem: Bool) -> (AppUninstallScanResult?, Int64) {
        let bytes = row.removed ? 0 : AppLeftoverScanner.directoryOrFileSize(at: row.url, fileManager: files)
        guard !Task.isCancelled, !PluginApplicationPolicy.protectedID(row.bundleID) else { return (nil, bytes) }
        if row.removed && row.url.pathExtension == "plist" {
            let shared = AppLeftoverScanner.SharedContainers(library: home.appendingPathComponent("Library"), files: files)
            guard !shared.isGroup(row.bundleID), !AppLeftoverScanner.SharedContainers.isProtected(row.bundleID) else { return (nil, bytes) }
        }
        let info = row.removedInfo ?? AppLeftoverScanner.inspectAppBundle(at: row.url) ?? TrashedAppInfo(bundleURL: row.url,
            bundleID: row.bundleID, appName: "", displayName: "", embeddedBundleIDs: [], appGroupIDs: [])
        guard info.bundleID == row.bundleID, row.removed || Self.app(at: row.url)?.bundleID == row.bundleID else { return (nil, bytes) }
        let installed = componentsForDisplay()
        guard !row.removed || !installed.contains(row.bundleID) else { return (nil, bytes) }
        var result = AppLeftoverScanner.scan(app: info, includeSystemLibrary: includeSystem && (!row.removed || row.removedInfo != nil || row.url.pathExtension.lowercased() == "app"),
            homeDirectory: home, isRegistered: isRegistered)
        result.leftovers.removeAll { installed.protects($0.url, excluding: row.removed ? nil : row.url) }
        if row.removed && row.url.pathExtension == "plist" {
            result.leftovers.removeAll { !AppLeftoverScanner.exactResidue($0.url, id: row.bundleID) }
        }
        if row.removed && !Task.isCancelled && !result.missingFullDiskAccess { discardIfEmpty(result) }
        for i in result.leftovers.indices { result.leftovers[i].isSelected = false }
        for i in result.permissions.indices { result.permissions[i].isSelected = false }
        return (result, bytes)
    }

    enum UninstallIssue: LocalizedError {
        case changed
        case manual([String])
        case reset([String])

        var errorDescription: String? {
            switch self {
            case .changed:
                return UninstallText.localized("无法确认当前授权，已暂停卸载。请复查权限后重试。",
                    english: "Could not verify permissions. Review them and try uninstalling again.")
            case .manual(let names):
                return PluginHostBridge.localize("打开设置") + " · " + names.joined(separator: "、")
            case .reset(let names):
                return UninstallText.localized("权限重置未完成，已暂停卸载", english: "Permission reset incomplete. Uninstall paused")
                    + " · " + names.joined(separator: "、")
            }
        }
    }

    // 只处理确认框列出的权限。文件留给卸载后的独立清理流程。
    static func resetBeforeUninstall(
        confirmed: AppUninstallScanResult,
        review: () throws -> AppLeftoverScanner.PermissionReview,
        reset: (AppUninstallScanResult) -> AppCleanupReport
    ) throws {
        let current = try review()
        let approved = Set(confirmed.permissions.map(\.id))
        guard current.unreadable.isSubset(of: confirmed.unreadablePermissionSources),
              current.items.allSatisfy({ approved.contains($0.id) }) else { throw UninstallIssue.changed }
        let manual = current.items.filter { !$0.canAutoReset }
        guard manual.isEmpty else { throw UninstallIssue.manual(manual.map(\.displayName)) }
        guard !current.items.isEmpty else { return }
        var batch = AppUninstallScanResult(app: confirmed.app, leftovers: [], permissions: current.items)
        for i in batch.permissions.indices { batch.permissions[i].isSelected = true }
        let report = reset(batch)
        guard report.failedPaths.isEmpty else { throw UninstallIssue.reset(report.failedPaths) }
        guard report.resetPermissionsCount == batch.permissions.count else { throw UninstallIssue.changed }
        let remaining = try review()
        guard remaining.unreadable.isSubset(of: current.unreadable) else { throw UninstallIssue.changed }
        guard remaining.items.isEmpty else { throw UninstallIssue.reset(remaining.items.map(\.displayName)) }
    }

    private func validateUninstall(_ row: ManagedApplication) throws {
        try Task.checkCancellation()
        guard row.removable, !row.removed, Self.app(at: row.url, files: files) == row,
              NSRunningApplication.runningApplications(withBundleIdentifier: row.bundleID).isEmpty
        else { throw CocoaError(.fileWriteNoPermission) }
    }

    func uninstall(_ row: ManagedApplication, confirmed: AppUninstallScanResult,
                   reset: @Sendable (AppUninstallScanResult) -> AppCleanupReport = { AppLeftoverCleaner.clean(result: $0) }) async throws -> URL? {
        try validateUninstall(row)
        guard confirmed.app.bundleID == row.bundleID, confirmed.app.bundleURL.standardizedFileURL == row.url.standardizedFileURL
        else { throw CocoaError(.fileWriteNoPermission) }
        try Self.resetBeforeUninstall(confirmed: confirmed, review: {
            try validateUninstall(row)
            guard isRegistered(row.bundleID) else { throw UninstallIssue.changed }
            return AppLeftoverScanner.permissionReview(for: row.bundleID, homeDirectory: home, isRegistered: isRegistered)
        }, reset: reset)
        identities.save(row, force: true)
        identities.prune()
        // 管理员验证可能耗时超过监听去重窗口，临近移动时才标记。
        await AppTrashSentinel.shared.markManaged(row.bundleID)
        try validateUninstall(row)
        var destination: NSURL?
        try files.trashItem(at: row.url, resultingItemURL: &destination)
        componentSnapshot = nil
        return destination as URL?
    }

    func clean(_ result: AppUninstallScanResult, row: ManagedApplication) throws -> AppCleanupReport {
        guard row.bundleID == result.app.bundleID, !PluginApplicationPolicy.protectedID(row.bundleID),
              row.removed ? !inUse(row.bundleID) : Self.app(at: row.url)?.bundleID == row.bundleID else {
            throw CocoaError(.fileWriteNoPermission)
        }
        let report = AppLeftoverCleaner.clean(result: result, fileManager: files,
            removedHome: row.removed ? home : nil, isRegistered: isRegistered)
        if row.removed { finishCleanup(result, report: report, includeSystem: result.leftovers.contains(where: \.isSystemLevel)) }
        return report
    }

    func finishCleanup(_ result: AppUninstallScanResult, report: AppCleanupReport, includeSystem: Bool) {
        guard report.failedPaths.isEmpty, report.trashedCount == result.leftovers.count,
              report.resetPermissionsCount == result.permissions.count,
              !inUse(result.app.bundleID) else { return }
        var remaining = AppLeftoverScanner.scan(app: result.app, includeSystemLibrary: includeSystem,
            homeDirectory: home, isRegistered: isRegistered)
        let installed = componentsForDisplay(refresh: true)
        remaining.leftovers.removeAll { installed.protects($0.url) }
        if !Task.isCancelled && !remaining.missingFullDiskAccess { discardIfEmpty(remaining) }
    }

    func discardIfEmpty(_ result: AppUninstallScanResult) {
        if result.isEmpty && !inUse(result.app.bundleID) { identities.remove(result.app.bundleID) }
    }
}
