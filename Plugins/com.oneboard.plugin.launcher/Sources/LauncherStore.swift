import Foundation
import SQLite3

/// 启动台布局与命令面板使用频次持久化，同时将布局同步镜像至 `application_state` 以便 iCloud 配置备份。
final class LauncherStore: @unchecked Sendable {
    static let shared = LauncherStore()
    static let cloudStateKey = "launcher.layout"

    private let database: PluginSQLiteDatabase
    private let persistQueue = DispatchQueue(label: "com.oneboard.launcher.persist", qos: .utility)

    init(database: PluginSQLiteDatabase = PluginSQLiteDatabase(queueLabel: "com.oneboard.plugin.launcher.sqlite")) {
        self.database = database
    }

    private func ensureSchema(_ db: OpaquePointer) throws {
        try database.execute(db, sql: """
            CREATE TABLE IF NOT EXISTS launcher_layout_state (
                id INTEGER PRIMARY KEY,
                payload_json TEXT NOT NULL,
                updated_at REAL NOT NULL
            );
            CREATE TABLE IF NOT EXISTS launcher_usage_stats (
                item_id TEXT PRIMARY KEY,
                use_count INTEGER NOT NULL,
                last_used_at REAL NOT NULL
            );
            """)
    }

    private static func sqliteError(_ db: OpaquePointer) -> NSError {
        NSError(domain: "PluginSQLiteDatabase", code: -1, userInfo: [NSLocalizedDescriptionKey: String(cString: sqlite3_errmsg(db))])
    }

    func loadLayout() throws -> LaunchpadLayoutState? {
        let jsonString: String? = try database.performSync({ db in
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, "SELECT payload_json FROM launcher_layout_state WHERE id = 1", -1, &stmt, nil) == SQLITE_OK, let stmt else {
                throw Self.sqliteError(db)
            }
            defer { sqlite3_finalize(stmt) }
            guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
            return PluginSQLiteDatabase.columnText(stmt, index: 0)
        }, setup: { try self.ensureSchema($0) })
        if let jsonString,
           let data = jsonString.data(using: .utf8),
           let decoded = try? JSONDecoder().decode(LaunchpadLayoutState.self, from: data) {
            return decoded
        }
        if let cloudData = loadCloudState(),
           let decoded = try? JSONDecoder().decode(LaunchpadLayoutState.self, from: cloudData) {
            return decoded
        }
        return nil
    }

    func saveLayout(_ layout: LaunchpadLayoutState, syncToCloud: Bool = true) throws {
        let data = try JSONEncoder().encode(layout)
        guard let jsonString = String(data: data, encoding: .utf8) else { return }
        let now = Date().timeIntervalSince1970
        try database.performSync({ db in
            let sql = """
                INSERT INTO launcher_layout_state (id, payload_json, updated_at)
                VALUES (1, ?, ?)
                ON CONFLICT(id) DO UPDATE SET
                    payload_json = excluded.payload_json,
                    updated_at = excluded.updated_at
                """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
                throw Self.sqliteError(db)
            }
            defer { sqlite3_finalize(stmt) }
            PluginSQLiteDatabase.bindText(stmt, index: 1, value: jsonString)
            sqlite3_bind_double(stmt, 2, now)
            guard sqlite3_step(stmt) == SQLITE_DONE else {
                throw Self.sqliteError(db)
            }
            if syncToCloud {
                Self.saveCloudState(db: db, data: data)
            }
        }, setup: { try self.ensureSchema($0) })
        if syncToCloud {
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: Notification.Name("OneBoardPrivateConfigurationDidChange"), object: nil)
            }
        }
    }

    func saveLayoutAsync(
        _ layout: LaunchpadLayoutState,
        syncToCloud: Bool = true,
        completion: (@Sendable () -> Void)? = nil
    ) {
        persistQueue.async { [self] in
            try? self.saveLayout(layout, syncToCloud: syncToCloud)
            completion?()
        }
    }

    func restoreLayoutFromCloudIfAvailable() throws -> LaunchpadLayoutState? {
        guard let cloudData = loadCloudState(),
              let decoded = try? JSONDecoder().decode(LaunchpadLayoutState.self, from: cloudData) else {
            return nil
        }
        try saveLayout(decoded, syncToCloud: false)
        return decoded
    }

    func recordUsage(itemID: String, at date: Date = Date()) {
        let timestamp = date.timeIntervalSince1970
        try? database.performSync({ db in
            let sql = """
                INSERT INTO launcher_usage_stats (item_id, use_count, last_used_at)
                VALUES (?, 1, ?)
                ON CONFLICT(item_id) DO UPDATE SET
                    use_count = launcher_usage_stats.use_count + 1,
                    last_used_at = excluded.last_used_at
                """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
                throw Self.sqliteError(db)
            }
            defer { sqlite3_finalize(stmt) }
            PluginSQLiteDatabase.bindText(stmt, index: 1, value: itemID)
            sqlite3_bind_double(stmt, 2, timestamp)
            guard sqlite3_step(stmt) == SQLITE_DONE else {
                throw Self.sqliteError(db)
            }
        }, setup: { try self.ensureSchema($0) })
    }

    func usageMap() -> [String: LauncherUsageRecord] {
        (try? database.performSync({ db in
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, "SELECT item_id, use_count, last_used_at FROM launcher_usage_stats", -1, &stmt, nil) == SQLITE_OK, let stmt else {
                throw Self.sqliteError(db)
            }
            defer { sqlite3_finalize(stmt) }
            var result: [String: LauncherUsageRecord] = [:]
            while sqlite3_step(stmt) == SQLITE_ROW {
                guard let id = PluginSQLiteDatabase.columnText(stmt, index: 0) else { continue }
                let count = Int(sqlite3_column_int64(stmt, 1))
                let ts = sqlite3_column_double(stmt, 2)
                result[id] = LauncherUsageRecord(itemID: id, useCount: count, lastUsedAt: Date(timeIntervalSince1970: ts))
            }
            return result
        }, setup: { try self.ensureSchema($0) })) ?? [:]
    }

    private func loadCloudState() -> Data? {
        try? database.performSync({ db in
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, "SELECT value FROM application_state WHERE key = ?", -1, &stmt, nil) == SQLITE_OK, let stmt else {
                return nil
            }
            defer { sqlite3_finalize(stmt) }
            PluginSQLiteDatabase.bindText(stmt, index: 1, value: Self.cloudStateKey)
            guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
            let bytes = sqlite3_column_bytes(stmt, 0)
            guard bytes > 0, let ptr = sqlite3_column_blob(stmt, 0) else { return Data() }
            return Data(bytes: ptr, count: Int(bytes))
        }, setup: { try self.ensureSchema($0) })
    }

    private static func saveCloudState(db: OpaquePointer, data: Data) {
        let sql = """
            CREATE TABLE IF NOT EXISTS application_state (
                key TEXT PRIMARY KEY,
                value BLOB NOT NULL,
                updated_at DATETIME NOT NULL
            )
            """
        _ = sqlite3_exec(db, sql, nil, nil, nil)
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, """
            INSERT INTO application_state (key, value, updated_at)
            VALUES (?, ?, ?)
            ON CONFLICT(key) DO UPDATE SET value = excluded.value, updated_at = excluded.updated_at
            """, -1, &stmt, nil) == SQLITE_OK, let stmt else { return }
        defer { sqlite3_finalize(stmt) }
        PluginSQLiteDatabase.bindText(stmt, index: 1, value: cloudStateKey)
        data.withUnsafeBytes { raw in
            let ptr = raw.baseAddress ?? UnsafeRawPointer(bitPattern: 1)!
            _ = sqlite3_bind_blob(stmt, 2, ptr, Int32(data.count), PLUGIN_SQLITE_TRANSIENT)
        }
        PluginSQLiteDatabase.bindDate(stmt, index: 3, value: Date())
        _ = sqlite3_step(stmt)
    }

    /// 协调磁盘扫描到的本机应用与已保存的启动台分页布局：
    /// - 首次初始化：自动将「实用工具」应用归入默认文件夹，其余按每页容量分页；
    /// - 增量同步：移除已卸载应用（空文件夹自动解散），新安装应用追加到末页（满则新开页）。
    static func reconcileLayout(
        _ existing: LaunchpadLayoutState?,
        apps: [InstalledAppEntry],
        columns: Int = LaunchpadLayoutState.defaultColumns,
        rows: Int = LaunchpadLayoutState.defaultRows
    ) -> LaunchpadLayoutState {
        let availableIDs = Set(apps.map(\.bundleID))

        guard var state = existing else {
            let utilities = apps.filter(\.isUtility).map(\.bundleID)
            let regular = apps.filter { !$0.isUtility }.map { LaunchpadItem.app(bundleID: $0.bundleID) }
            var allItems = regular
            if !utilities.isEmpty {
                allItems.append(.folder(LaunchpadFolder(name: L10n.tr("实用工具"), appBundleIDs: utilities)))
            }
            var initial = LaunchpadLayoutState(pages: [], hiddenBundleIDs: [], columns: columns, rows: rows)
            initial.pages = paginate(items: allItems, perPage: initial.itemsPerPage)
            return initial
        }

        state.columns = columns
        state.rows = rows
        state.hiddenBundleIDs = state.hiddenBundleIDs.intersection(availableIDs)
        state.aliases = state.aliases?.filter { availableIDs.contains($0.key) }

        var placedIDs = Set<String>()
        var cleanedPages: [[LaunchpadItem]] = []

        for page in state.pages {
            var cleanedPage: [LaunchpadItem] = []
            for item in page {
                switch item {
                case .app(let bundleID):
                    guard availableIDs.contains(bundleID),
                          !state.hiddenBundleIDs.contains(bundleID),
                          placedIDs.insert(bundleID).inserted else { continue }
                    cleanedPage.append(.app(bundleID: bundleID))
                case .folder(var folder):
                    folder.appBundleIDs = folder.appBundleIDs.filter {
                        availableIDs.contains($0) && !state.hiddenBundleIDs.contains($0) && placedIDs.insert($0).inserted
                    }
                    if folder.appBundleIDs.count == 1, let single = folder.appBundleIDs.first {
                        cleanedPage.append(.app(bundleID: single))
                    } else if !folder.appBundleIDs.isEmpty {
                        cleanedPage.append(.folder(folder))
                    }
                }
            }
            if !cleanedPage.isEmpty {
                cleanedPages.append(cleanedPage)
            }
        }

        let newApps = apps
            .filter { !placedIDs.contains($0.bundleID) && !state.hiddenBundleIDs.contains($0.bundleID) }
            .map { LaunchpadItem.app(bundleID: $0.bundleID) }

        let perPage = state.itemsPerPage
        for item in newApps {
            if let lastIndex = cleanedPages.indices.last, cleanedPages[lastIndex].count < perPage {
                cleanedPages[lastIndex].append(item)
            } else {
                cleanedPages.append([item])
            }
        }

        if cleanedPages.isEmpty {
            cleanedPages = [[]]
        }
        state.pages = cleanedPages
        return state
    }

    static func paginate(items: [LaunchpadItem], perPage: Int) -> [[LaunchpadItem]] {
        let cap = max(1, perPage)
        guard !items.isEmpty else { return [[]] }
        var pages: [[LaunchpadItem]] = []
        var idx = 0
        while idx < items.count {
            let end = min(items.count, idx + cap)
            pages.append(Array(items[idx..<end]))
            idx = end
        }
        return pages
    }
}
