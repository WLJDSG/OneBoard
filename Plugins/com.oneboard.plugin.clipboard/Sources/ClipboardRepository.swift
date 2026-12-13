import Foundation
import SQLite3

/// 剪贴板搜索 SQL 片段生成。
enum ClipboardSearchQuery {
    struct Plan {
        let sqlPredicate: String
        let arguments: [String]
    }

    static func plan(for query: String) -> Plan {
        let terms = query
            .split(whereSeparator: { $0.isWhitespace || $0.isNewline })
            .map(String.init)
            .filter { !$0.isEmpty }

        let predicates = terms.map { _ in
            "(clipboard_history.plainText LIKE ? COLLATE NOCASE OR clipboard_history.ocrText LIKE ? COLLATE NOCASE)"
        }
        let arguments = terms.flatMap { ["%\($0)%", "%\($0)%"] }

        return Plan(
            sqlPredicate: predicates.joined(separator: " AND "),
            arguments: arguments
        )
    }
}

/// 剪贴板数据库操作
final class ClipboardRepository: @unchecked Sendable {
    private static let sharedDatabase = PluginSQLiteDatabase(queueLabel: "com.oneboard.plugin.clipboard.sqlite")
    private let database: PluginSQLiteDatabase

    init(database: PluginSQLiteDatabase = ClipboardRepository.sharedDatabase) {
        self.database = database
    }

    private static let schemaSQL = """
        CREATE TABLE IF NOT EXISTS clipboard_history (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            contentType TEXT NOT NULL,
            plainText TEXT,
            data BLOB NOT NULL,
            sourceAppBundleId TEXT,
            isPinned INTEGER NOT NULL DEFAULT 0,
            createdAt DATETIME NOT NULL,
            ocrText TEXT,
            ocrStatus INTEGER NOT NULL DEFAULT 0
        );
        CREATE INDEX IF NOT EXISTS idx_clipboard_createdAt ON clipboard_history(createdAt DESC);
        """

    private func ensureSchema(_ db: OpaquePointer) throws {
        try database.execute(db, sql: Self.schemaSQL)
    }

    private static func sqliteError(_ db: OpaquePointer) -> NSError {
        NSError(domain: "PluginSQLiteDatabase", code: -1, userInfo: [NSLocalizedDescriptionKey: String(cString: sqlite3_errmsg(db))])
    }

    // MARK: - 插入

    /// 插入一条剪贴板记录
    func insert(_ entry: ClipboardEntry) async throws -> Int64 {
        try await database.perform(setup: { try self.ensureSchema($0) }) { db in
            let sql = """
                INSERT INTO clipboard_history (contentType, plainText, data, sourceAppBundleId, isPinned, createdAt, ocrText, ocrStatus)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?)
                """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
                throw Self.sqliteError(db)
            }
            defer { sqlite3_finalize(stmt) }
            PluginSQLiteDatabase.bindText(stmt, index: 1, value: entry.contentType)
            PluginSQLiteDatabase.bindText(stmt, index: 2, value: entry.plainText)
            entry.data.withUnsafeBytes { raw in
                let ptr = raw.baseAddress ?? UnsafeRawPointer(bitPattern: 1)!
                _ = sqlite3_bind_blob(stmt, 3, ptr, Int32(entry.data.count), PLUGIN_SQLITE_TRANSIENT)
            }
            PluginSQLiteDatabase.bindText(stmt, index: 4, value: entry.sourceAppBundleId)
            sqlite3_bind_int(stmt, 5, entry.isPinned ? 1 : 0)
            PluginSQLiteDatabase.bindDate(stmt, index: 6, value: entry.createdAt)
            PluginSQLiteDatabase.bindText(stmt, index: 7, value: entry.ocrText)
            sqlite3_bind_int(stmt, 8, Int32(entry.ocrStatus))
            guard sqlite3_step(stmt) == SQLITE_DONE else {
                throw Self.sqliteError(db)
            }
            return sqlite3_last_insert_rowid(db)
        }
    }

    // MARK: - 查询

    private static let lightweightColumnsSQL = """
        clipboard_history.id,
        clipboard_history.contentType,
        clipboard_history.plainText,
        CASE WHEN clipboard_history.contentType = 'image' OR length(clipboard_history.data) > 65536 THEN X'' ELSE clipboard_history.data END AS data,
        clipboard_history.sourceAppBundleId,
        clipboard_history.isPinned,
        clipboard_history.createdAt,
        clipboard_history.ocrText,
        clipboard_history.ocrStatus
        """

    private func decodeEntry(_ stmt: OpaquePointer) -> ClipboardEntry {
        let id = sqlite3_column_type(stmt, 0) == SQLITE_NULL ? nil : sqlite3_column_int64(stmt, 0)
        let contentType = PluginSQLiteDatabase.columnText(stmt, index: 1) ?? "text"
        let plainText = PluginSQLiteDatabase.columnText(stmt, index: 2)
        let blobBytes = sqlite3_column_bytes(stmt, 3)
        let data: Data
        if blobBytes > 0, let blobPtr = sqlite3_column_blob(stmt, 3) {
            data = Data(bytes: blobPtr, count: Int(blobBytes))
        } else {
            data = Data()
        }
        let sourceAppBundleId = PluginSQLiteDatabase.columnText(stmt, index: 4)
        let isPinned = sqlite3_column_int(stmt, 5) != 0
        let createdAt = PluginSQLiteDatabase.decodeDate(stmt: stmt, index: 6) ?? Date()
        let ocrText = PluginSQLiteDatabase.columnText(stmt, index: 7)
        let ocrStatus = Int(sqlite3_column_int(stmt, 8))
        return ClipboardEntry(
            id: id,
            contentType: contentType,
            plainText: plainText,
            data: data,
            sourceAppBundleId: sourceAppBundleId,
            isPinned: isPinned,
            createdAt: createdAt,
            ocrText: ocrText,
            ocrStatus: ocrStatus
        )
    }

    /// 获取所有记录（按时间倒序，图片与超大二进制按需懒加载）
    func fetchAll(limit: Int = 200) async throws -> [ClipboardEntry] {
        try await database.perform(setup: { try self.ensureSchema($0) }) { db in
            try self.fetchAllRows(db: db, limit: limit)
        }
    }

    func fetchAllSync(limit: Int = 200) -> [ClipboardEntry] {
        (try? database.performSync({ db in
            try self.fetchAllRows(db: db, limit: limit)
        }, setup: { try self.ensureSchema($0) })) ?? []
    }

    private func fetchAllRows(db: OpaquePointer, limit: Int) throws -> [ClipboardEntry] {
        let sql = "SELECT \(Self.lightweightColumnsSQL) FROM clipboard_history ORDER BY clipboard_history.createdAt DESC LIMIT ?"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw Self.sqliteError(db)
        }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int(stmt, 1, Int32(limit))
        var entries: [ClipboardEntry] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            entries.append(self.decodeEntry(stmt))
        }
        return entries
    }

    /// 收藏独立查询，不受普通历史条数限制；搜索在收藏集合内执行。
    func fetchFavorites(query: String = "") async throws -> [ClipboardEntry] {
        try await database.perform(setup: { try self.ensureSchema($0) }) { db in
            let plan = ClipboardSearchQuery.plan(for: query)
            let predicate = plan.sqlPredicate.isEmpty ? "" : " AND " + plan.sqlPredicate
            let sql = "SELECT \(Self.lightweightColumnsSQL) FROM clipboard_history WHERE isPinned = 1\(predicate) ORDER BY createdAt DESC"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
                throw Self.sqliteError(db)
            }
            defer { sqlite3_finalize(stmt) }
            for (idx, arg) in plan.arguments.enumerated() {
                PluginSQLiteDatabase.bindText(stmt, index: Int32(idx + 1), value: arg)
            }
            var entries: [ClipboardEntry] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                entries.append(self.decodeEntry(stmt))
            }
            return entries
        }
    }

    /// 按关键词子串检索（兼容中文分词场景）
    func search(query: String, limit: Int = 50) async throws -> [ClipboardEntry] {
        try await database.perform(setup: { try self.ensureSchema($0) }) { db in
            try self.searchRows(db: db, query: query, limit: limit)
        }
    }

    func searchSync(query: String, limit: Int = 50) -> [ClipboardEntry] {
        (try? database.performSync({ db in
            try self.searchRows(db: db, query: query, limit: limit)
        }, setup: { try self.ensureSchema($0) })) ?? []
    }

    private func searchRows(db: OpaquePointer, query: String, limit: Int) throws -> [ClipboardEntry] {
        let plan = ClipboardSearchQuery.plan(for: query)
        guard !plan.sqlPredicate.isEmpty else { return [] }
        let sql = """
            SELECT \(Self.lightweightColumnsSQL)
            FROM clipboard_history
            WHERE \(plan.sqlPredicate)
            ORDER BY clipboard_history.createdAt DESC
            LIMIT ?
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw Self.sqliteError(db)
        }
        defer { sqlite3_finalize(stmt) }
        for (idx, arg) in plan.arguments.enumerated() {
            PluginSQLiteDatabase.bindText(stmt, index: Int32(idx + 1), value: arg)
        }
        sqlite3_bind_int(stmt, Int32(plan.arguments.count + 1), Int32(limit))
        var entries: [ClipboardEntry] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            entries.append(self.decodeEntry(stmt))
        }
        return entries
    }

    /// 按主键异步读取单条记录的原始二进制数据（用于缩略图解码、QuickLook 预览等）。
    func fetchData(id: Int64) async -> Data? {
        try? await database.perform(setup: { try self.ensureSchema($0) }) { db in
            Self.readData(db: db, id: id)
        }
    }

    /// 按主键同步读取单条记录的原始二进制数据（用于粘贴等主线程瞬时操作，主键查询 <1ms）。
    func fetchDataSync(id: Int64) -> Data? {
        try? database.performSync({ db in
            Self.readData(db: db, id: id)
        }, setup: { try self.ensureSchema($0) })
    }

    private static func readData(db: OpaquePointer, id: Int64) -> Data? {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT data FROM clipboard_history WHERE id = ?", -1, &stmt, nil) == SQLITE_OK, let stmt else {
            return nil
        }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int64(stmt, 1, id)
        guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
        let bytes = sqlite3_column_bytes(stmt, 0)
        guard bytes > 0, let ptr = sqlite3_column_blob(stmt, 0) else { return Data() }
        return Data(bytes: ptr, count: Int(bytes))
    }

    /// 解析条目的完整二进制：已有则直接返回，否则按 ID 懒加载。
    func resolveData(for entry: ClipboardEntry) async -> Data {
        if !entry.data.isEmpty { return entry.data }
        guard let id = entry.id else { return entry.data }
        return await fetchData(id: id) ?? entry.data
    }

    /// 同步解析条目的完整二进制：已有则直接返回，否则按 ID 懒加载。
    func resolveDataSync(for entry: ClipboardEntry) -> Data {
        if !entry.data.isEmpty { return entry.data }
        guard let id = entry.id else { return entry.data }
        return fetchDataSync(id: id) ?? entry.data
    }

    // MARK: - 更新

    /// 切换置顶状态
    func togglePin(id: Int64) async throws {
        try await database.perform(setup: { try self.ensureSchema($0) }) { db in
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, "UPDATE clipboard_history SET isPinned = NOT isPinned WHERE id = ?", -1, &stmt, nil) == SQLITE_OK, let stmt else {
                throw Self.sqliteError(db)
            }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_int64(stmt, 1, id)
            guard sqlite3_step(stmt) == SQLITE_DONE else {
                throw Self.sqliteError(db)
            }
        }
    }

    /// 更新剪贴板图片条目的后台 OCR 文本与状态，并同步镜像进回想库。
    func updateOCRResult(id: Int64, ocrText: String?, status: Int) async throws {
        try await database.perform(setup: { try self.ensureSchema($0) }) { db in
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, "UPDATE clipboard_history SET ocrText = ?, ocrStatus = ? WHERE id = ?", -1, &stmt, nil) == SQLITE_OK, let stmt else {
                throw Self.sqliteError(db)
            }
            defer { sqlite3_finalize(stmt) }
            PluginSQLiteDatabase.bindText(stmt, index: 1, value: ocrText)
            sqlite3_bind_int(stmt, 2, Int32(status))
            sqlite3_bind_int64(stmt, 3, id)
            guard sqlite3_step(stmt) == SQLITE_DONE else {
                throw Self.sqliteError(db)
            }
        }
        if status == 1, let text = ocrText, !text.isEmpty {
            let payload: [String: Any] = ["ocrText": text]
            if let data = try? JSONSerialization.data(withJSONObject: payload),
               let json = String(data: data, encoding: .utf8) {
                await MainActor.run {
                    PluginHostBridge.publishEvent(topic: "clipboard.imageOCR", payloadJSON: json)
                }
            }
        }
    }

    // MARK: - 删除

    /// 删除单条记录
    func delete(id: Int64) async throws {
        try await database.perform(setup: { try self.ensureSchema($0) }) { db in
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, "DELETE FROM clipboard_history WHERE id = ?", -1, &stmt, nil) == SQLITE_OK, let stmt else {
                throw Self.sqliteError(db)
            }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_int64(stmt, 1, id)
            guard sqlite3_step(stmt) == SQLITE_DONE else {
                throw Self.sqliteError(db)
            }
        }
    }

    /// 删除超过保留天数的记录
    func deleteOlderThan(days: Int) async throws -> Int {
        guard days > 0 else { return 0 }
        return try await database.perform(setup: { try self.ensureSchema($0) }) { db in
            let cutoffDate = Calendar.current.date(byAdding: .day, value: -days, to: Date()) ?? Date()
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, "DELETE FROM clipboard_history WHERE isPinned = 0 AND createdAt < ?", -1, &stmt, nil) == SQLITE_OK, let stmt else {
                throw Self.sqliteError(db)
            }
            defer { sqlite3_finalize(stmt) }
            PluginSQLiteDatabase.bindDate(stmt, index: 1, value: cutoffDate)
            guard sqlite3_step(stmt) == SQLITE_DONE else {
                throw Self.sqliteError(db)
            }
            return Int(sqlite3_changes(db))
        }
    }

    /// 删除超出数量限制的记录（保留最新的 N 条 + 所有置顶记录）
    func deleteExcess(keepingCount: Int) async throws -> Int {
        try await database.perform(setup: { try self.ensureSchema($0) }) { db in
            let thresholdSQL = """
                SELECT id FROM clipboard_history
                WHERE isPinned = 0
                ORDER BY createdAt DESC
                LIMIT 1 OFFSET ?
                """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, thresholdSQL, -1, &stmt, nil) == SQLITE_OK, let stmt else {
                throw Self.sqliteError(db)
            }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_int(stmt, 1, Int32(keepingCount))
            guard sqlite3_step(stmt) == SQLITE_ROW else { return 0 }
            let thresholdId = sqlite3_column_int64(stmt, 0)

            var delStmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, "DELETE FROM clipboard_history WHERE isPinned = 0 AND id < ?", -1, &delStmt, nil) == SQLITE_OK, let delStmt else {
                throw Self.sqliteError(db)
            }
            defer { sqlite3_finalize(delStmt) }
            sqlite3_bind_int64(delStmt, 1, thresholdId)
            guard sqlite3_step(delStmt) == SQLITE_DONE else {
                throw Self.sqliteError(db)
            }
            return Int(sqlite3_changes(db))
        }
    }

    /// 清空所有非置顶记录
    func clearAll() async throws -> Int {
        try await database.perform(setup: { try self.ensureSchema($0) }) { db in
            try self.database.execute(db, sql: "DELETE FROM clipboard_history WHERE isPinned = 0")
            return Int(sqlite3_changes(db))
        }
    }

    // MARK: - 保留策略

    /// 应用保留策略（按条数 + 按天数）
    func applyRetentionPolicy() async {
        let maxItems = UserDefaults.standard.integer(forKey: Constants.UserDefaultsKeys.maxClipboardItems)
        let retentionDays = UserDefaults.standard.integer(forKey: Constants.UserDefaultsKeys.retentionDays)

        let maxCount = maxItems > 0 ? maxItems : Constants.defaultMaxClipboardItems
        let days = retentionDays != 0 ? retentionDays : Constants.defaultRetentionDays

        do {
            let deletedByDays = days > 0 ? try await deleteOlderThan(days: days) : 0
            let deletedByCount = try await deleteExcess(keepingCount: maxCount)
            if deletedByDays > 0 || deletedByCount > 0 {
                AppLogger.clipboard.info("[ClipboardRepository] 保留策略清理: 按天数删除 \(deletedByDays) 条, 按数量删除 \(deletedByCount) 条")
            }
        } catch {
            AppLogger.clipboard.error("[ClipboardRepository] 保留策略执行失败: \(error)")
        }
    }
}
