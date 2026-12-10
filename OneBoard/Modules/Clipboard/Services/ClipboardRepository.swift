import Foundation
import GRDB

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
final class ClipboardRepository {
    private let dbManager: DatabaseManager

    init(dbManager: DatabaseManager = .shared) {
        self.dbManager = dbManager
    }

    // MARK: - 插入

    /// 插入一条剪贴板记录
    func insert(_ entry: ClipboardEntry) async throws -> Int64 {
        let queue = try dbManager.queue
        return try await queue.write { db in
            try entry.insert(db)
            return db.lastInsertedRowID
        }
    }

    // MARK: - 查询

    /// 列表轻量投影：跳过图片及超大富文本（>64KB）的原始 BLOB，避免 200 条剪贴板历史把数百 MB 原图常驻内存。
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

    /// 获取所有记录（按时间倒序，图片与超大二进制按需懒加载）
    func fetchAll(limit: Int = 200) async throws -> [ClipboardEntry] {
        let queue = try dbManager.queue
        return try await queue.read { db in
            try ClipboardEntry.fetchAll(
                db,
                sql: "SELECT \(Self.lightweightColumnsSQL) FROM clipboard_history ORDER BY clipboard_history.createdAt DESC LIMIT ?",
                arguments: [limit]
            )
        }
    }

    /// 收藏独立查询，不受普通历史条数限制；搜索在收藏集合内执行。
    func fetchFavorites(query: String = "") async throws -> [ClipboardEntry] {
        let queue = try dbManager.queue
        return try await queue.read { db in
            let plan = ClipboardSearchQuery.plan(for: query)
            let predicate = plan.sqlPredicate.isEmpty ? "" : " AND " + plan.sqlPredicate
            return try ClipboardEntry.fetchAll(db,
                sql: "SELECT \(Self.lightweightColumnsSQL) FROM clipboard_history WHERE isPinned = 1" + predicate + " ORDER BY createdAt DESC",
                arguments: StatementArguments(plan.arguments))
        }
    }

    /// 按关键词子串检索（兼容中文分词场景）
    func search(query: String, limit: Int = 50) async throws -> [ClipboardEntry] {
        let queue = try dbManager.queue
        return try await queue.read { db in
            let plan = ClipboardSearchQuery.plan(for: query)
            guard !plan.sqlPredicate.isEmpty else { return [] }

            let sql = """
                SELECT \(Self.lightweightColumnsSQL)
                FROM clipboard_history
                WHERE \(plan.sqlPredicate)
                ORDER BY clipboard_history.createdAt DESC
                LIMIT ?
                """
            var arguments = StatementArguments(plan.arguments)
            arguments += [limit]
            return try ClipboardEntry.fetchAll(db, sql: sql, arguments: arguments)
        }
    }

    /// 按主键异步读取单条记录的原始二进制数据（用于缩略图解码、QuickLook 预览等）。
    func fetchData(id: Int64) async -> Data? {
        guard let queue = try? dbManager.queue else { return nil }
        return try? await queue.read { db in
            try Data.fetchOne(db, sql: "SELECT data FROM clipboard_history WHERE id = ?", arguments: [id])
        }
    }

    /// 按主键同步读取单条记录的原始二进制数据（用于粘贴等主线程瞬时操作，主键查询 <1ms）。
    func fetchDataSync(id: Int64) -> Data? {
        guard let queue = try? dbManager.queue else { return nil }
        return try? queue.read { db in
            try Data.fetchOne(db, sql: "SELECT data FROM clipboard_history WHERE id = ?", arguments: [id])
        }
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
        let queue = try dbManager.queue
        try await queue.write { db in
            try db.execute(
                sql: "UPDATE clipboard_history SET isPinned = NOT isPinned WHERE id = ?",
                arguments: [id]
            )
        }
    }

    /// 更新剪贴板图片条目的后台 OCR 文本与状态，并同步镜像进回想库。
    func updateOCRResult(id: Int64, ocrText: String?, status: Int) async throws {
        let queue = try dbManager.queue
        try await queue.write { db in
            try db.execute(
                sql: "UPDATE clipboard_history SET ocrText = ?, ocrStatus = ? WHERE id = ?",
                arguments: [ocrText, status, id]
            )
        }
        if status == 1, let text = ocrText, !text.isEmpty {
            DomainEventBus.shared.publish(
                ClipboardImageOCRCompletedEvent(ocrText: text, sourceAppBundleID: nil)
            )
        }
    }

    // MARK: - 删除

    /// 删除单条记录
    func delete(id: Int64) async throws {
        let queue = try dbManager.queue
        try await queue.write { db in
            try db.execute(sql: "DELETE FROM clipboard_history WHERE id = ?", arguments: [id])
        }
    }

    /// 删除超过保留天数的记录
    func deleteOlderThan(days: Int) async throws -> Int {
        let queue = try dbManager.queue
        return try await queue.write { db in
            let cutoffDate = Calendar.current.date(byAdding: .day, value: -days, to: Date())!
            try db.execute(
                sql: """
                    DELETE FROM clipboard_history
                    WHERE isPinned = 0 AND createdAt < ?
                    """,
                arguments: [cutoffDate]
            )
            return db.changesCount
        }
    }

    /// 删除超出数量限制的记录（保留最新的 N 条 + 所有置顶记录）
    func deleteExcess(keepingCount: Int) async throws -> Int {
        let queue = try dbManager.queue
        return try await queue.write { db in
            // 获取需要保留的最小 ID
            let thresholdSQL = """
                SELECT id FROM clipboard_history
                WHERE isPinned = 0
                ORDER BY createdAt DESC
                LIMIT 1 OFFSET ?
                """
            guard let thresholdRow = try Row.fetchOne(db, sql: thresholdSQL, arguments: [keepingCount]),
                  let thresholdId: Int64 = thresholdRow["id"] else {
                return 0
            }

            try db.execute(
                sql: """
                    DELETE FROM clipboard_history
                    WHERE isPinned = 0 AND id < ?
                    """,
                arguments: [thresholdId]
            )
            return db.changesCount
        }
    }

    /// 清空所有非置顶记录
    func clearAll() async throws -> Int {
        let queue = try dbManager.queue
        return try await queue.write { db in
            try db.execute(
                sql: "DELETE FROM clipboard_history WHERE isPinned = 0"
            )
            return db.changesCount
        }
    }

    // MARK: - 保留策略

    /// 应用保留策略（按条数 + 按天数）
    func applyRetentionPolicy() async {
        let maxItems = UserDefaults.standard.integer(forKey: Constants.UserDefaultsKeys.maxClipboardItems)
        let retentionDays = UserDefaults.standard.integer(forKey: Constants.UserDefaultsKeys.retentionDays)

        let maxCount = maxItems > 0 ? maxItems : Constants.defaultMaxClipboardItems
        let days = retentionDays > 0 ? retentionDays : Constants.defaultRetentionDays

        do {
            let deletedByDays = try await deleteOlderThan(days: days)
            let deletedByCount = try await deleteExcess(keepingCount: maxCount)
            if deletedByDays > 0 || deletedByCount > 0 {
                AppLogger.clipboard.info("[ClipboardRepository] 保留策略清理: 按天数删除 \(deletedByDays) 条, 按数量删除 \(deletedByCount) 条")
            }
        } catch {
            AppLogger.clipboard.error("[ClipboardRepository] 保留策略执行失败: \(error)")
        }
    }
}
