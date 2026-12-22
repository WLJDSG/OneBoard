import Foundation
import SQLite3

/// 待办事项数据库操作（使用系统 `libsqlite3`，兼容宿主 `oneboard.db` `todos` 与 `todos_fts` 表）。
final class TodoRepository: @unchecked Sendable {
    private let db: PluginSQLiteDatabase

    init(databaseURL: URL? = nil) {
        self.db = PluginSQLiteDatabase(databaseURL: databaseURL, queueLabel: "com.oneboard.plugin.todo.sqlite")
    }

    private static let setupSchema: @Sendable (OpaquePointer) throws -> Void = { handle in
        let ddl = """
        CREATE TABLE IF NOT EXISTS todos (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            text TEXT NOT NULL,
            isCompleted INTEGER NOT NULL DEFAULT 0,
            priority TEXT NOT NULL DEFAULT 'medium',
            sourceAppBundleId TEXT,
            dueDate DATETIME,
            completedAt DATETIME,
            createdAt DATETIME NOT NULL,
            sortOrder INTEGER NOT NULL DEFAULT 0,
            reminderIdentifier TEXT,
            listIdentifier TEXT,
            listName TEXT,
            listColorHex TEXT
        );
        CREATE INDEX IF NOT EXISTS idx_todos_completed ON todos(isCompleted);
        CREATE INDEX IF NOT EXISTS idx_todos_created_at ON todos(createdAt);
        CREATE INDEX IF NOT EXISTS idx_todos_due_date ON todos(dueDate);
        CREATE INDEX IF NOT EXISTS idx_todos_priority ON todos(priority);
        CREATE INDEX IF NOT EXISTS idx_todos_sort_order ON todos(sortOrder);
        CREATE INDEX IF NOT EXISTS idx_todos_reminder_identifier ON todos(reminderIdentifier);
        CREATE INDEX IF NOT EXISTS idx_todos_list_identifier ON todos(listIdentifier);
        CREATE VIRTUAL TABLE IF NOT EXISTS todos_fts USING fts5(text, content='todos');
        """
        var errMsg: UnsafeMutablePointer<CChar>?
        if sqlite3_exec(handle, ddl, nil, nil, &errMsg) != SQLITE_OK {
            let msg = errMsg.map { String(cString: $0) } ?? "SQLite schema init error"
            sqlite3_free(errMsg)
            throw NSError(domain: "TodoRepository", code: -1, userInfo: [NSLocalizedDescriptionKey: msg])
        }
    }

    private static let selectColumns = """
        id, text, isCompleted, priority, sortOrder, sourceAppBundleId,
        dueDate, completedAt, createdAt, reminderIdentifier,
        listIdentifier, listName, listColorHex
        """

    private static func decodeRow(_ stmt: OpaquePointer) -> TodoItem {
        let id = sqlite3_column_int64(stmt, 0)
        let text = PluginSQLiteDatabase.columnText(stmt, index: 1) ?? ""
        let isCompleted = sqlite3_column_int(stmt, 2) != 0
        let priorityRaw = PluginSQLiteDatabase.columnText(stmt, index: 3) ?? "medium"
        let sortOrder = Int(sqlite3_column_int(stmt, 4))
        let sourceAppBundleId = PluginSQLiteDatabase.columnText(stmt, index: 5)
        let dueDate = PluginSQLiteDatabase.decodeDate(stmt: stmt, index: 6)
        let completedAt = PluginSQLiteDatabase.decodeDate(stmt: stmt, index: 7)
        let createdAt = PluginSQLiteDatabase.decodeDate(stmt: stmt, index: 8) ?? Date()
        let reminderIdentifier = PluginSQLiteDatabase.columnText(stmt, index: 9)
        let listIdentifier = PluginSQLiteDatabase.columnText(stmt, index: 10)
        let listName = PluginSQLiteDatabase.columnText(stmt, index: 11)
        let listColorHex = PluginSQLiteDatabase.columnText(stmt, index: 12)
        return TodoItem(
            id: id,
            text: text,
            isCompleted: isCompleted,
            priority: Priority(rawValue: priorityRaw) ?? .medium,
            sortOrder: sortOrder,
            sourceAppBundleId: sourceAppBundleId,
            dueDate: dueDate,
            completedAt: completedAt,
            createdAt: createdAt,
            reminderIdentifier: reminderIdentifier,
            listIdentifier: listIdentifier,
            listName: listName,
            listColorHex: listColorHex
        )
    }

    // MARK: - 插入

    func insert(_ item: TodoItem) async throws -> Int64 {
        try await transaction { handle in try self.insert(item, in: handle) }
    }

    // 共享排序、落库和全文索引。自动化入口还会在同一事务中绑定记录归属和回执。
    func insert(_ item: TodoItem, in handle: OpaquePointer) throws -> Int64 {
        if item.sortOrder == 0 {
            try self.db.execute(handle, sql: "UPDATE todos SET sortOrder = sortOrder + 1 WHERE isCompleted = 0")
        }
        let sql = """
            INSERT INTO todos (
                text, isCompleted, priority, sortOrder, sourceAppBundleId,
                dueDate, completedAt, createdAt, reminderIdentifier,
                listIdentifier, listName, listColorHex
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw Self.databaseError(handle)
        }
        defer { sqlite3_finalize(stmt) }
        PluginSQLiteDatabase.bindText(stmt, index: 1, value: item.text)
        sqlite3_bind_int(stmt, 2, item.isCompleted ? 1 : 0)
        PluginSQLiteDatabase.bindText(stmt, index: 3, value: item.priority.rawValue)
        sqlite3_bind_int(stmt, 4, Int32(item.sortOrder))
        PluginSQLiteDatabase.bindText(stmt, index: 5, value: item.sourceAppBundleId)
        PluginSQLiteDatabase.bindDate(stmt, index: 6, value: item.dueDate)
        PluginSQLiteDatabase.bindDate(stmt, index: 7, value: item.completedAt)
        PluginSQLiteDatabase.bindDate(stmt, index: 8, value: item.createdAt)
        PluginSQLiteDatabase.bindText(stmt, index: 9, value: item.reminderIdentifier)
        PluginSQLiteDatabase.bindText(stmt, index: 10, value: item.listIdentifier)
        PluginSQLiteDatabase.bindText(stmt, index: 11, value: item.listName)
        PluginSQLiteDatabase.bindText(stmt, index: 12, value: item.listColorHex)
        guard sqlite3_step(stmt) == SQLITE_DONE else {
            throw Self.databaseError(handle)
        }
        let id = sqlite3_last_insert_rowid(handle)

        var ftsStmt: OpaquePointer?
        guard sqlite3_prepare_v2(handle, "INSERT INTO todos_fts(rowid, text) VALUES (?, ?)", -1, &ftsStmt, nil) == SQLITE_OK,
              let ftsStmt else { throw Self.databaseError(handle) }
        defer { sqlite3_finalize(ftsStmt) }
        sqlite3_bind_int64(ftsStmt, 1, id)
        PluginSQLiteDatabase.bindText(ftsStmt, index: 2, value: item.text)
        guard sqlite3_step(ftsStmt) == SQLITE_DONE else { throw Self.databaseError(handle) }
        return id
    }

    static func databaseError(_ handle: OpaquePointer) -> NSError {
        NSError(domain: "TodoRepository", code: Int(sqlite3_errcode(handle)))
    }

    func transaction<T: Sendable>(
        write: Bool = true,
        beginCommit: @escaping @Sendable () -> Bool = { true },
        _ body: @escaping @Sendable (OpaquePointer) throws -> T
    ) async throws -> T {
        try await db.perform(setup: Self.setupSchema) { handle in
            guard sqlite3_exec(handle, write ? "BEGIN IMMEDIATE" : "BEGIN", nil, nil, nil) == SQLITE_OK else {
                throw Self.databaseError(handle)
            }
            do {
                let result = try body(handle)
                // 除了入队和执行前，写入必须在实际提交点同步竞争一次授权。
                guard !write || beginCommit() else { throw CancellationError() }
                guard sqlite3_exec(handle, "COMMIT", nil, nil, nil) == SQLITE_OK else {
                    throw Self.databaseError(handle)
                }
                return result
            } catch {
                sqlite3_exec(handle, "ROLLBACK", nil, nil, nil)
                throw error
            }
        }
    }

    // MARK: - 查询

    func fetchByID(_ id: Int64) async throws -> TodoItem? {
        try await db.perform(setup: Self.setupSchema) { handle in
            let sql = "SELECT \(Self.selectColumns) FROM todos WHERE id = ? LIMIT 1"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return nil }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_int64(stmt, 1, id)
            return sqlite3_step(stmt) == SQLITE_ROW ? Self.decodeRow(stmt) : nil
        }
    }

    func fetchActive(limit: Int? = 200) async throws -> [TodoItem] {
        try await db.perform(setup: Self.setupSchema) { handle in
            var sql = """
                SELECT \(Self.selectColumns) FROM todos
                WHERE isCompleted = 0
                ORDER BY (priority = 'high') ASC, sortOrder ASC, (dueDate IS NULL) ASC, dueDate ASC, createdAt DESC
                """
            if let limit { sql += " LIMIT \(limit)" }
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return [] }
            defer { sqlite3_finalize(stmt) }
            var result: [TodoItem] = []
            while sqlite3_step(stmt) == SQLITE_ROW { result.append(Self.decodeRow(stmt)) }
            return result
        }
    }

    func fetchRecentlyCompleted(limit: Int = 50) async throws -> [TodoItem] {
        try await db.perform(setup: Self.setupSchema) { handle in
            let sql = """
                SELECT \(Self.selectColumns) FROM todos
                WHERE isCompleted = 1 AND completedAt IS NOT NULL
                ORDER BY completedAt DESC
                LIMIT ?
                """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return [] }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_int(stmt, 1, Int32(limit))
            var result: [TodoItem] = []
            while sqlite3_step(stmt) == SQLITE_ROW { result.append(Self.decodeRow(stmt)) }
            return result
        }
    }

    func search(query: String, limit: Int = 50) async throws -> [TodoItem] {
        let terms = query
            .split(whereSeparator: { $0.isWhitespace || $0.isNewline })
            .map(String.init)
            .filter { !$0.isEmpty }
        guard !terms.isEmpty else { return [] }
        let ftsQuery = terms.map { "\"\($0)\"" }.joined(separator: " AND ")

        return try await db.perform(setup: Self.setupSchema) { handle in
            let sql = """
                SELECT todos.id, todos.text, todos.isCompleted, todos.priority, todos.sortOrder,
                       todos.sourceAppBundleId, todos.dueDate, todos.completedAt, todos.createdAt,
                       todos.reminderIdentifier, todos.listIdentifier, todos.listName, todos.listColorHex
                FROM todos
                JOIN todos_fts ON todos_fts.rowid = todos.id
                WHERE todos_fts MATCH ?
                ORDER BY todos.isCompleted ASC, todos.createdAt DESC
                LIMIT ?
                """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return [] }
            defer { sqlite3_finalize(stmt) }
            PluginSQLiteDatabase.bindText(stmt, index: 1, value: ftsQuery)
            sqlite3_bind_int(stmt, 2, Int32(limit))
            var result: [TodoItem] = []
            while sqlite3_step(stmt) == SQLITE_ROW { result.append(Self.decodeRow(stmt)) }
            return result
        }
    }

    // MARK: - 更新

    func markCompleted(id: Int64) async throws {
        try await db.perform(setup: Self.setupSchema) { handle in
            try Self.setCompleted(true, id: id, in: handle)
        }
    }

    func markUncompleted(id: Int64) async throws {
        try await db.perform(setup: Self.setupSchema) { handle in
            try Self.setCompleted(false, id: id, in: handle)
        }
    }

    static func setCompleted(_ completed: Bool, id: Int64, in handle: OpaquePointer) throws {
        let sql = "UPDATE todos SET isCompleted = ?, completedAt = ? WHERE id = ? AND isCompleted <> ?"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw databaseError(handle)
        }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int(stmt, 1, completed ? 1 : 0)
        PluginSQLiteDatabase.bindDate(stmt, index: 2, value: completed ? Date() : nil)
        sqlite3_bind_int64(stmt, 3, id)
        sqlite3_bind_int(stmt, 4, completed ? 1 : 0)
        guard sqlite3_step(stmt) == SQLITE_DONE else { throw databaseError(handle) }
    }

    func updatePriority(id: Int64, priority: Priority) async throws {
        try await db.perform(setup: Self.setupSchema) { handle in
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(handle, "UPDATE todos SET priority = ? WHERE id = ?", -1, &stmt, nil) == SQLITE_OK, let stmt else { return }
            defer { sqlite3_finalize(stmt) }
            PluginSQLiteDatabase.bindText(stmt, index: 1, value: priority.rawValue)
            sqlite3_bind_int64(stmt, 2, id)
            _ = sqlite3_step(stmt)
        }
    }

    func updateDueDate(id: Int64, dueDate: Date?) async throws {
        try await db.perform(setup: Self.setupSchema) { handle in
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(handle, "UPDATE todos SET dueDate = ? WHERE id = ?", -1, &stmt, nil) == SQLITE_OK, let stmt else { return }
            defer { sqlite3_finalize(stmt) }
            PluginSQLiteDatabase.bindDate(stmt, index: 1, value: dueDate)
            sqlite3_bind_int64(stmt, 2, id)
            _ = sqlite3_step(stmt)
        }
    }

    func updateReminderIdentifier(id: Int64, reminderIdentifier: String?) async throws {
        try await db.perform(setup: Self.setupSchema) { handle in
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(handle, "UPDATE todos SET reminderIdentifier = ? WHERE id = ?", -1, &stmt, nil) == SQLITE_OK, let stmt else { return }
            defer { sqlite3_finalize(stmt) }
            PluginSQLiteDatabase.bindText(stmt, index: 1, value: reminderIdentifier)
            sqlite3_bind_int64(stmt, 2, id)
            _ = sqlite3_step(stmt)
        }
    }

    func updateReminderMetadata(
        id: Int64,
        reminderIdentifier: String?,
        listIdentifier: String?,
        listName: String?,
        listColorHex: String?
    ) async throws {
        try await db.perform(setup: Self.setupSchema) { handle in
            let sql = "UPDATE todos SET reminderIdentifier = ?, listIdentifier = ?, listName = ?, listColorHex = ? WHERE id = ?"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return }
            defer { sqlite3_finalize(stmt) }
            PluginSQLiteDatabase.bindText(stmt, index: 1, value: reminderIdentifier)
            PluginSQLiteDatabase.bindText(stmt, index: 2, value: listIdentifier)
            PluginSQLiteDatabase.bindText(stmt, index: 3, value: listName)
            PluginSQLiteDatabase.bindText(stmt, index: 4, value: listColorHex)
            sqlite3_bind_int64(stmt, 5, id)
            _ = sqlite3_step(stmt)
        }
    }

    func fetchByReminderIdentifier(_ identifier: String) async throws -> TodoItem? {
        try await db.perform(setup: Self.setupSchema) { handle in
            let sql = "SELECT \(Self.selectColumns) FROM todos WHERE reminderIdentifier = ? LIMIT 1"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return nil }
            defer { sqlite3_finalize(stmt) }
            PluginSQLiteDatabase.bindText(stmt, index: 1, value: identifier)
            return sqlite3_step(stmt) == SQLITE_ROW ? Self.decodeRow(stmt) : nil
        }
    }

    func fetchAllLinkedToReminders() async throws -> [TodoItem] {
        try await db.perform(setup: Self.setupSchema) { handle in
            let sql = "SELECT \(Self.selectColumns) FROM todos WHERE reminderIdentifier IS NOT NULL"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return [] }
            defer { sqlite3_finalize(stmt) }
            var result: [TodoItem] = []
            while sqlite3_step(stmt) == SQLITE_ROW { result.append(Self.decodeRow(stmt)) }
            return result
        }
    }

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
        try await db.perform(setup: Self.setupSchema) { handle in
            let sql = """
                UPDATE todos
                SET text = ?, priority = ?, dueDate = ?, isCompleted = ?, completedAt = ?,
                    listIdentifier = ?, listName = ?, listColorHex = ?
                WHERE id = ?
                """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return }
            defer { sqlite3_finalize(stmt) }
            PluginSQLiteDatabase.bindText(stmt, index: 1, value: text)
            PluginSQLiteDatabase.bindText(stmt, index: 2, value: priority.rawValue)
            PluginSQLiteDatabase.bindDate(stmt, index: 3, value: dueDate)
            sqlite3_bind_int(stmt, 4, isCompleted ? 1 : 0)
            PluginSQLiteDatabase.bindDate(stmt, index: 5, value: completedAt)
            PluginSQLiteDatabase.bindText(stmt, index: 6, value: listIdentifier)
            PluginSQLiteDatabase.bindText(stmt, index: 7, value: listName)
            PluginSQLiteDatabase.bindText(stmt, index: 8, value: listColorHex)
            sqlite3_bind_int64(stmt, 9, id)
            _ = sqlite3_step(stmt)

            var delFts: OpaquePointer?
            if sqlite3_prepare_v2(handle, "DELETE FROM todos_fts WHERE rowid = ?", -1, &delFts, nil) == SQLITE_OK, let delFts {
                defer { sqlite3_finalize(delFts) }
                sqlite3_bind_int64(delFts, 1, id)
                _ = sqlite3_step(delFts)
            }
            var insFts: OpaquePointer?
            if sqlite3_prepare_v2(handle, "INSERT INTO todos_fts(rowid, text) VALUES (?, ?)", -1, &insFts, nil) == SQLITE_OK, let insFts {
                defer { sqlite3_finalize(insFts) }
                sqlite3_bind_int64(insFts, 1, id)
                PluginSQLiteDatabase.bindText(insFts, index: 2, value: text)
                _ = sqlite3_step(insFts)
            }
        }
    }

    func updateSortOrders(_ items: [TodoItem]) async throws {
        try await db.perform(setup: Self.setupSchema) { handle in
            for (index, item) in items.enumerated() {
                guard let id = item.id else { continue }
                var stmt: OpaquePointer?
                if sqlite3_prepare_v2(handle, "UPDATE todos SET sortOrder = ? WHERE id = ?", -1, &stmt, nil) == SQLITE_OK, let stmt {
                    defer { sqlite3_finalize(stmt) }
                    sqlite3_bind_int(stmt, 1, Int32(index))
                    sqlite3_bind_int64(stmt, 2, id)
                    _ = sqlite3_step(stmt)
                }
            }
        }
    }

    // MARK: - 删除

    func delete(id: Int64) async throws {
        try await db.perform(setup: Self.setupSchema) { handle in
            var ftsStmt: OpaquePointer?
            if sqlite3_prepare_v2(handle, "DELETE FROM todos_fts WHERE rowid = ?", -1, &ftsStmt, nil) == SQLITE_OK, let ftsStmt {
                defer { sqlite3_finalize(ftsStmt) }
                sqlite3_bind_int64(ftsStmt, 1, id)
                _ = sqlite3_step(ftsStmt)
            }
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(handle, "DELETE FROM todos WHERE id = ?", -1, &stmt, nil) == SQLITE_OK, let stmt {
                defer { sqlite3_finalize(stmt) }
                sqlite3_bind_int64(stmt, 1, id)
                _ = sqlite3_step(stmt)
            }
        }
    }

    // MARK: - 统计

    func dailyCompletionCount(days: Int = 30, now: Date = Date(), calendar: Calendar = .current) async throws -> [(date: String, count: Int)] {
        guard days > 0 else { return [] }
        let today = calendar.startOfDay(for: now)
        guard let start = calendar.date(byAdding: .day, value: 1 - days, to: today),
              let end = calendar.date(byAdding: .day, value: 1, to: today) else { return [] }
        let completions: [Date] = try await db.perform(setup: Self.setupSchema) { handle in
            let sql = "SELECT completedAt FROM todos WHERE isCompleted = 1 AND completedAt >= ? AND completedAt < ?"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return [] }
            defer { sqlite3_finalize(stmt) }
            PluginSQLiteDatabase.bindDate(stmt, index: 1, value: start)
            PluginSQLiteDatabase.bindDate(stmt, index: 2, value: end)
            var dates: [Date] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                if let d = PluginSQLiteDatabase.decodeDate(stmt: stmt, index: 0) { dates.append(d) }
            }
            return dates
        }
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

    func sourceAppStats() async throws -> [(bundleId: String?, count: Int)] {
        try await db.perform(setup: Self.setupSchema) { handle in
            let sql = "SELECT sourceAppBundleId, count(*) as cnt FROM todos WHERE isCompleted = 1 GROUP BY sourceAppBundleId ORDER BY cnt DESC"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return [] }
            defer { sqlite3_finalize(stmt) }
            var rows: [(String?, Int)] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                rows.append((PluginSQLiteDatabase.columnText(stmt, index: 0), Int(sqlite3_column_int(stmt, 1))))
            }
            return rows
        }
    }

    func totalCompleted() async throws -> Int {
        try await db.perform(setup: Self.setupSchema) { handle in
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(handle, "SELECT COUNT(*) FROM todos WHERE isCompleted = 1", -1, &stmt, nil) == SQLITE_OK, let stmt else { return 0 }
            defer { sqlite3_finalize(stmt) }
            return sqlite3_step(stmt) == SQLITE_ROW ? Int(sqlite3_column_int64(stmt, 0)) : 0
        }
    }

    func totalCount() async throws -> Int {
        try await db.perform(setup: Self.setupSchema) { handle in
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(handle, "SELECT COUNT(*) FROM todos", -1, &stmt, nil) == SQLITE_OK, let stmt else { return 0 }
            defer { sqlite3_finalize(stmt) }
            return sqlite3_step(stmt) == SQLITE_ROW ? Int(sqlite3_column_int64(stmt, 0)) : 0
        }
    }

    func fetchOverdue() async throws -> [TodoItem] {
        try await db.perform(setup: Self.setupSchema) { handle in
            let sql = "SELECT \(Self.selectColumns) FROM todos WHERE isCompleted = 0 AND dueDate IS NOT NULL AND dueDate < ?"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return [] }
            defer { sqlite3_finalize(stmt) }
            PluginSQLiteDatabase.bindDate(stmt, index: 1, value: Date())
            var result: [TodoItem] = []
            while sqlite3_step(stmt) == SQLITE_ROW { result.append(Self.decodeRow(stmt)) }
            return result
        }
    }

    // MARK: - 保留策略

    func deleteCompletedOlderThan(days: Int) async throws -> Int {
        guard days > 0 else { return 0 }
        let cutoffDate = Calendar.current.date(byAdding: .day, value: -days, to: Date())!
        return try await db.perform(setup: Self.setupSchema) { handle in
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(handle, "DELETE FROM todos WHERE isCompleted = 1 AND completedAt < ?", -1, &stmt, nil) == SQLITE_OK, let stmt else { return 0 }
            defer { sqlite3_finalize(stmt) }
            PluginSQLiteDatabase.bindDate(stmt, index: 1, value: cutoffDate)
            _ = sqlite3_step(stmt)
            return Int(sqlite3_changes(handle))
        }
    }

    func applyRetentionPolicy() async {
        let days = UserDefaults.standard.integer(forKey: Constants.UserDefaultsKeys.todoRetentionDays)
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
