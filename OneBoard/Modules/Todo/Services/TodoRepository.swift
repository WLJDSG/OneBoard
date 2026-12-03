import Foundation
import GRDB

/// 待办事项数据库操作
final class TodoRepository {
    private let dbManager: DatabaseManager

    init(dbManager: DatabaseManager = .shared) {
        self.dbManager = dbManager
    }

    // MARK: - 插入

    /// 插入一条待办事项，返回新 ID（自动分配 sortOrder 使新项排在最前）
    func insert(_ item: TodoItem) async throws -> Int64 {
        let queue = try dbManager.queue
        return try await queue.write { db in
            // 新项 sortOrder = 0，将其他项全部 +1
            if item.sortOrder == 0 {
                try db.execute(
                    sql: "UPDATE todos SET sortOrder = sortOrder + 1 WHERE isCompleted = 0"
                )
            }
            try item.insert(db)
            let id = db.lastInsertedRowID

            // 同步 FTS 索引
            try db.execute(
                sql: "INSERT INTO todos_fts(rowid, text) VALUES (?, ?)",
                arguments: [id, item.text]
            )

            return id
        }
    }

    // MARK: - 查询

    func fetchByID(_ id: Int64) async throws -> TodoItem? {
        let queue = try dbManager.queue
        return try await queue.read { db in
            try TodoItem.fetchOne(db, key: id)
        }
    }

    /// 获取所有未完成的待办（优先级排序 + 用户自定义排序 + 过期优先 + 时间倒序）
    func fetchActive(limit: Int? = 200) async throws -> [TodoItem] {
        let queue = try dbManager.queue
        return try await queue.read { db in
            var request = TodoItem
                .filter(TodoItem.Columns.isCompleted == false)
                .order(
                    TodoItem.Columns.priority == "high",
                    TodoItem.Columns.sortOrder.asc,
                    TodoItem.Columns.dueDate.ascNullsLast,
                    TodoItem.Columns.createdAt.desc
                )
            if let limit { request = request.limit(limit) }
            return try request.fetchAll(db)
        }
    }

    /// 获取最近完成的事项
    func fetchRecentlyCompleted(limit: Int = 50) async throws -> [TodoItem] {
        let queue = try dbManager.queue
        return try await queue.read { db in
            try TodoItem
                .filter(TodoItem.Columns.isCompleted == true)
                .filter(TodoItem.Columns.completedAt != nil)
                .order(TodoItem.Columns.completedAt.desc)
                .limit(limit)
                .fetchAll(db)
        }
    }

    /// 搜索（FTS5 + 非完成优先）
    func search(query: String, limit: Int = 50) async throws -> [TodoItem] {
        let queue = try dbManager.queue
        let terms = query
            .split(whereSeparator: { $0.isWhitespace || $0.isNewline })
            .map(String.init)
            .filter { !$0.isEmpty }
        guard !terms.isEmpty else { return [] }

        return try await queue.read { db in
            let ftsQuery = terms.map { "\"\($0)\"" }.joined(separator: " AND ")
            let sql = """
                SELECT todos.* FROM todos
                JOIN todos_fts ON todos_fts.rowid = todos.id
                WHERE todos_fts MATCH ?
                ORDER BY todos.isCompleted ASC, todos.createdAt DESC
                LIMIT ?
                """
            return try TodoItem.fetchAll(db, sql: sql, arguments: [ftsQuery, limit])
        }
    }

    // MARK: - 更新

    /// 标记完成
    func markCompleted(id: Int64) async throws {
        let queue = try dbManager.queue
        try await queue.write { db in
            try db.execute(
                sql: "UPDATE todos SET isCompleted = 1, completedAt = ? WHERE id = ?",
                arguments: [Date(), id]
            )
        }
    }

    /// 取消完成（恢复为未完成）
    func markUncompleted(id: Int64) async throws {
        let queue = try dbManager.queue
        try await queue.write { db in
            try db.execute(
                sql: "UPDATE todos SET isCompleted = 0, completedAt = NULL WHERE id = ?",
                arguments: [id]
            )
        }
    }

    /// 更新优先级
    func updatePriority(id: Int64, priority: Priority) async throws {
        let queue = try dbManager.queue
        try await queue.write { db in
            try db.execute(
                sql: "UPDATE todos SET priority = ? WHERE id = ?",
                arguments: [priority.rawValue, id]
            )
        }
    }

    /// 更新截止日期
    func updateDueDate(id: Int64, dueDate: Date?) async throws {
        let queue = try dbManager.queue
        try await queue.write { db in
            try db.execute(
                sql: "UPDATE todos SET dueDate = ? WHERE id = ?",
                arguments: [dueDate, id]
            )
        }
    }

    /// 更新绑定的系统提醒事项 ID
    func updateReminderIdentifier(id: Int64, reminderIdentifier: String?) async throws {
        let queue = try dbManager.queue
        try await queue.write { db in
            try db.execute(
                sql: "UPDATE todos SET reminderIdentifier = ? WHERE id = ?",
                arguments: [reminderIdentifier, id]
            )
        }
    }

    /// 更新绑定的系统提醒事项 ID 与所属列表（分组）元数据
    func updateReminderMetadata(
        id: Int64,
        reminderIdentifier: String?,
        listIdentifier: String?,
        listName: String?,
        listColorHex: String?
    ) async throws {
        let queue = try dbManager.queue
        try await queue.write { db in
            try db.execute(
                sql: """
                    UPDATE todos
                    SET reminderIdentifier = ?, listIdentifier = ?, listName = ?, listColorHex = ?
                    WHERE id = ?
                    """,
                arguments: [reminderIdentifier, listIdentifier, listName, listColorHex, id]
            )
        }
    }

    /// 按系统提醒事项 ID 查询待办
    func fetchByReminderIdentifier(_ identifier: String) async throws -> TodoItem? {
        let queue = try dbManager.queue
        return try await queue.read { db in
            try TodoItem
                .filter(TodoItem.Columns.reminderIdentifier == identifier)
                .fetchOne(db)
        }
    }

    /// 获取所有已关联系统提醒事项的待办
    func fetchAllLinkedToReminders() async throws -> [TodoItem] {
        let queue = try dbManager.queue
        return try await queue.read { db in
            try TodoItem
                .filter(TodoItem.Columns.reminderIdentifier != nil)
                .fetchAll(db)
        }
    }

    /// 从系统提醒事项更新本地待办并同步 FTS 索引
    func updateFromReminder(
        id: Int64,
        text: String,
        priority: Priority,
        dueDate: Date?,
        isCompleted: Bool,
        completedAt: Date?,
        listIdentifier: String? = nil,
        listName: String? = nil,
        listColorHex: String? = nil
    ) async throws {
        let queue = try dbManager.queue
        try await queue.write { db in
            try db.execute(
                sql: """
                    UPDATE todos
                    SET text = ?, priority = ?, dueDate = ?, isCompleted = ?, completedAt = ?,
                        listIdentifier = ?, listName = ?, listColorHex = ?
                    WHERE id = ?
                    """,
                arguments: [
                    text,
                    priority.rawValue,
                    dueDate,
                    isCompleted,
                    completedAt,
                    listIdentifier,
                    listName,
                    listColorHex,
                    id,
                ]
            )
            try db.execute(sql: "DELETE FROM todos_fts WHERE rowid = ?", arguments: [id])
            try db.execute(
                sql: "INSERT INTO todos_fts(rowid, text) VALUES (?, ?)",
                arguments: [id, text]
            )
        }
    }

    /// 批量更新排序顺序（拖拽排序后调用）
    func updateSortOrders(_ items: [TodoItem]) async throws {
        let queue = try dbManager.queue
        try await queue.write { db in
            for (index, item) in items.enumerated() {
                guard let id = item.id else { continue }
                try db.execute(
                    sql: "UPDATE todos SET sortOrder = ? WHERE id = ?",
                    arguments: [index, id]
                )
            }
        }
    }

    // MARK: - 删除

    /// 删除单条
    func delete(id: Int64) async throws {
        let queue = try dbManager.queue
        try await queue.write { db in
            try db.execute(sql: "DELETE FROM todos_fts WHERE rowid = ?", arguments: [id])
            try db.execute(sql: "DELETE FROM todos WHERE id = ?", arguments: [id])
        }
    }

    // MARK: - 统计

    /// 每日完成数量（含今天的最近 N 个本地日历日）。
    func dailyCompletionCount(days: Int = 30, now: Date = Date(), calendar: Calendar = .current) async throws -> [(date: String, count: Int)] {
        guard days > 0 else { return [] }
        let today = calendar.startOfDay(for: now)
        guard let start = calendar.date(byAdding: .day, value: 1 - days, to: today),
              let end = calendar.date(byAdding: .day, value: 1, to: today) else { return [] }
        let queue = try dbManager.queue
        let completions = try await queue.read { db in
            let sql = """
                SELECT completedAt
                FROM todos
                WHERE isCompleted = 1 AND completedAt >= ? AND completedAt < ?
                """
            return try Date.fetchAll(db, sql: sql, arguments: [start, end])
        }
        // 存储时间为 UTC；日历日必须按用户时区计算，也不能用固定 24 小时代替夏令时日。
        var counts: [Date: Int] = [:]
        for completion in completions {
            counts[calendar.startOfDay(for: completion), default: 0] += 1
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        return counts.keys.sorted().map { day in
            (formatter.string(from: day), counts[day] ?? 0)
        }
    }

    /// 来源应用统计
    func sourceAppStats() async throws -> [(bundleId: String?, count: Int)] {
        let queue = try dbManager.queue
        return try await queue.read { db in
            let sql = """
                SELECT sourceAppBundleId, count(*) as cnt
                FROM todos
                WHERE isCompleted = 1
                GROUP BY sourceAppBundleId
                ORDER BY cnt DESC
                """
            let rows = try Row.fetchAll(db, sql: sql)
            return rows.compactMap { row in
                let cnt: Int = row["cnt"] ?? 0
                let bid: String? = row["sourceAppBundleId"]
                return (bid, cnt)
            }
        }
    }

    /// 总完成数
    func totalCompleted() async throws -> Int {
        let queue = try dbManager.queue
        return try await queue.read { db in
            try TodoItem.filter(TodoItem.Columns.isCompleted == true).fetchCount(db)
        }
    }

    /// 总待办数
    func totalCount() async throws -> Int {
        let queue = try dbManager.queue
        return try await queue.read { db in
            try TodoItem.fetchCount(db)
        }
    }

    /// 获取过期的未完成项
    func fetchOverdue() async throws -> [TodoItem] {
        let queue = try dbManager.queue
        return try await queue.read { db in
            try TodoItem
                .filter(TodoItem.Columns.isCompleted == false)
                .filter(TodoItem.Columns.dueDate != nil)
                .filter(TodoItem.Columns.dueDate < Date())
                .fetchAll(db)
        }
    }

    // MARK: - 保留策略

    /// 删除超过保留天数的已完成记录（-1 表示永久保留）
    func deleteCompletedOlderThan(days: Int) async throws -> Int {
        guard days > 0 else { return 0 }  // 永久保留
        let queue = try dbManager.queue
        return try await queue.write { db in
            let cutoffDate = Calendar.current.date(byAdding: .day, value: -days, to: Date())!
            try db.execute(
                sql: """
                    DELETE FROM todos WHERE isCompleted = 1 AND completedAt < ?
                    """,
                arguments: [cutoffDate]
            )
            return db.changesCount
        }
    }

    /// 应用保留策略
    func applyRetentionPolicy() async {
        let days = UserDefaults.standard.integer(forKey: Constants.UserDefaultsKeys.todoRetentionDays)
        // 默认永久保留（days == -1 或未设置）
        let retentionDays = days == 0 ? -1 : days

        do {
            let deleted = try await deleteCompletedOlderThan(days: retentionDays)
            if deleted > 0 {
                AppLogger.todo.info("[TodoRepository] 保留策略清理: 删除 \(deleted) 条已完成的待办")
            }
        } catch {
            AppLogger.todo.error("[TodoRepository] 保留策略执行失败: \(error)")
        }
    }
}
