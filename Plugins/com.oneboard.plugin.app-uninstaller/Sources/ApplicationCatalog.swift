import AppKit
import SQLite3

struct ManagedApplication: Identifiable, Sendable, Equatable {
    let url: URL
    let bundleID: String
    let title: String
    let version: String
    let removable: Bool
    var removed = false
    var id: String { removed ? "removed:" + bundleID : url.path }
    var system: Bool { url.path.hasPrefix("/System/") || bundleID.hasPrefix("com.apple.") }
}

/// 只在管理窗口打开时工作。串行读取磁盘，切换选择时取消旧任务。
actor ApplicationCatalog {
    static let shared = ApplicationCatalog()
    private let files = FileManager.default

    static func app(at url: URL) -> ManagedApplication? {
        guard url.pathExtension.lowercased() == "app",
              let data = try? Data(contentsOf: url.appendingPathComponent("Contents/Info.plist")),
              let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let id = info["CFBundleIdentifier"] as? String, !id.isEmpty else { return nil }
        let name = FileManager.default.displayName(atPath: url.path)
        return ManagedApplication(url: url, bundleID: id, title: name.hasSuffix(".app") ? String(name.dropLast(4)) : name,
            version: info["CFBundleShortVersionString"] as? String ?? "", removable: PluginApplicationPolicy.canTrash(url, id: id))
    }

    func icon(at url: URL) -> NSImage? {
        guard !Task.isCancelled else { return nil }
        return NSWorkspace.shared.icon(forFile: url.path)
    }

    func applications() -> [ManagedApplication] {
        var seen = Set<String>()
        var result: [ManagedApplication] = []
        let roots = ["/Applications", files.homeDirectoryForCurrentUser.path + "/Applications",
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
    func removedCandidates(installed: Set<String>) -> [ManagedApplication] {
        let home = files.homeDirectoryForCurrentUser
        let trash = home.appendingPathComponent(".Trash")
        let library = home.appendingPathComponent("Library")
        var known: [String: ManagedApplication] = [:]
        for url in (try? files.contentsOfDirectory(at: trash, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? [] {
            if Task.isCancelled { return [] }
            guard var app = Self.app(at: url), !PluginApplicationPolicy.protectedID(app.bundleID),
                  !installed.contains(app.bundleID), !inUse(app.bundleID) else { continue }
            app.removed = true
            known[app.bundleID] = app
        }
        let prefs = library.appendingPathComponent("Preferences")
        let ids = Set(((try? files.contentsOfDirectory(atPath: prefs.path)) ?? []).filter { $0.hasSuffix(".plist") }.map { String($0.dropLast(6)) })
        var candidates = Set<String>()
        for dir in ["Caches", "HTTPStorages", "Application Support", "Containers"] {
            let entries = (try? files.contentsOfDirectory(atPath: library.appendingPathComponent(dir).path)) ?? []
            candidates.formUnion(ids.intersection(entries))
        }
        #if !ONEBOARD_MAC_APP_STORE
        if PluginHostBridge.hasFullDiskAccess() {
            candidates.formUnion(Self.permissionClients(at: library.appendingPathComponent("Application Support/com.apple.TCC/TCC.db")))
        }
        #endif
        for id in candidates.sorted() {
            if Task.isCancelled { return [] }
            guard !PluginApplicationPolicy.protectedID(id), id.split(separator: ".").count >= 3,
                  id.utf8.count < 256, !installed.contains(id), known[id] == nil,
                  !installed.contains(where: { id.hasPrefix($0 + ".") || $0.hasPrefix(id + ".") }),
                  !inUse(id) else { continue }
            known[id] = ManagedApplication(url: prefs.appendingPathComponent(id + ".plist"), bundleID: id,
                title: id, version: "", removable: false, removed: true)
        }
        return known.values.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    static func permissionClients(at url: URL) -> [String] {
        #if ONEBOARD_MAC_APP_STORE
        return []
        #else
        var handle: OpaquePointer?
        defer { if let handle { sqlite3_close(handle) } }
        guard sqlite3_open_v2(url.path, &handle, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { return [] }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(handle, "SELECT DISTINCT client FROM access WHERE client_type = 0 AND auth_value > 0 LIMIT 2048", -1, &stmt, nil) == SQLITE_OK else { return [] }
        var result = [String]()
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let client = sqlite3_column_text(stmt, 0) { result.append(String(cString: client)) }
        }
        return result
        #endif
    }

    func scan(_ row: ManagedApplication, includeSystem: Bool) -> (AppUninstallScanResult?, Int64) {
        let bytes = row.removed ? 0 : AppLeftoverScanner.directoryOrFileSize(at: row.url, fileManager: files)
        guard !Task.isCancelled, !PluginApplicationPolicy.protectedID(row.bundleID) else { return (nil, bytes) }
        let info = AppLeftoverScanner.inspectAppBundle(at: row.url) ?? TrashedAppInfo(bundleURL: row.url,
            bundleID: row.bundleID, appName: "", displayName: "", embeddedBundleIDs: [], appGroupIDs: [])
        guard info.bundleID == row.bundleID, row.removed || Self.app(at: row.url)?.bundleID == row.bundleID else { return (nil, bytes) }
        var result = AppLeftoverScanner.scan(app: info, includeSystemLibrary: includeSystem && !row.removed)
        if row.removed && row.url.pathExtension == "plist" {
            let allowed = [row.bundleID, row.bundleID + ".plist", row.bundleID + ".savedState"]
            result.leftovers.removeAll { !allowed.contains($0.url.lastPathComponent) }
        }
        for i in result.leftovers.indices { result.leftovers[i].isSelected = false }
        for i in result.permissions.indices { result.permissions[i].isSelected = false }
        return (result, bytes)
    }

    func uninstall(_ row: ManagedApplication) throws {
        #if ONEBOARD_MAC_APP_STORE
        throw CocoaError(.featureUnsupported)
        #else
        guard row.removable, !row.removed, let actual = Self.app(at: row.url), actual == row,
              actual.removable, NSRunningApplication.runningApplications(withBundleIdentifier: row.bundleID).isEmpty
        else { throw CocoaError(.fileWriteNoPermission) }
        try files.trashItem(at: row.url, resultingItemURL: nil)
        #endif
    }

    func clean(_ result: AppUninstallScanResult, row: ManagedApplication) throws -> AppCleanupReport {
        #if ONEBOARD_MAC_APP_STORE
        throw CocoaError(.featureUnsupported)
        #else
        guard row.bundleID == result.app.bundleID, !PluginApplicationPolicy.protectedID(row.bundleID),
              row.removed ? !inUse(row.bundleID) : Self.app(at: row.url)?.bundleID == row.bundleID else {
            throw CocoaError(.fileWriteNoPermission)
        }
        return AppLeftoverCleaner.clean(result: result)
        #endif
    }
}
