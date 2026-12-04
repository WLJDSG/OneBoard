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

    /// 获取所有记录（按时间倒序）
    func fetchAll(limit: Int = 200) async throws -> [ClipboardEntry] {
        let queue = try dbManager.queue
        return try await queue.read { db in
            try ClipboardEntry
                .order(ClipboardEntry.Columns.createdAt.desc)
                .limit(limit)
                .fetchAll(db)
        }
    }

    /// 收藏独立查询，不受普通历史条数限制；搜索在收藏集合内执行。
    func fetchFavorites(query: String = "") async throws -> [ClipboardEntry] {
        let queue = try dbManager.queue
        return try await queue.read { db in
            let plan = ClipboardSearchQuery.plan(for: query)
            let predicate = plan.sqlPredicate.isEmpty ? "" : " AND " + plan.sqlPredicate
            return try ClipboardEntry.fetchAll(db,
                sql: "SELECT * FROM clipboard_history WHERE isPinned = 1" + predicate + " ORDER BY createdAt DESC",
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
                SELECT clipboard_history.*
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
            ScreenMemoryClipboardBridge.recordImageOCR(ocrText: text, sourceAppBundleID: nil)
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
