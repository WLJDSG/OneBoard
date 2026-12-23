import Foundation
import SQLite3

/// 只有通过工具创建的记录才有外部 ID。原有待办不做批量迁移，也不向调用者暴露行号。
struct TodoAutomation {
    private struct Arguments: Decodable, Sendable {
        let id: String?
        let text: String?
        let completed: Bool?
        let priority: String?
        let dueDate: String?
        let dueBefore: String?
        let dueAfter: String?
        let limit: Int?
        let offset: Int?
        let expectedRevision: Int64?
        let idempotencyKey: String?
    }

    private typealias Request = PluginAutomationRequest<Arguments>

    private struct Record: Encodable, Sendable {
        let id: String
        let completed: Bool
        let revision: Int64
        var text: String?
        var priority: String?
        var dueDate: String?
    }

    private struct Summary: Encodable, Sendable {
        let activeCount: Int
        let completedCount: Int
        let overdueCount: Int
    }

    private struct QueryResult: Encodable, Sendable {
        let items: [Record]
        let summary: Summary
        let hasMore: Bool
    }

    private struct ReminderPreview: Encodable, Sendable {
        let id: String
        let revision: Int64
        let syncEnabled: Bool
        let hasLinkedReminder: Bool
    }

    private struct ResultWrapper<T: Encodable>: Encodable {
        let result: T
    }

    private let db: OpaquePointer
    private let request: Request
    private var owner: [String] { [request.subject.uuidString, request.domain.uuidString] }

    private static func encode<T: Encodable>(_ value: T) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        return String(decoding: try encoder.encode(ResultWrapper(result: value)), as: UTF8.self)
    }

    static func perform(_ json: String, repository: TodoRepository,
                        beginCommit: @escaping @Sendable () -> Bool) async throws -> (response: String, changed: Bool) {
        let request = try Request.decode(json)
        let write = ["todo.create", "todo.set_completed", "todo.update"].contains(request.actionID)
        try Task.checkCancellation()
        do {
            let (response, changed) = try await repository.transaction(write: write, beginCommit: beginCommit) { handle in
                let service = Self(db: handle, request: request)
                if write {
                    let (record, didChange) = try service.write(using: repository)
                    return (try Self.encode(record), didChange)
                }
                guard try service.hasRecords() else { throw PluginAutomationError.denied }
                switch request.actionID {
                case "todo.get":
                    return (try Self.encode(service.load().record), false)
                case "todo.query":
                    return (try Self.encode(service.queryList()), false)
                case "todo.reminder_preview":
                    return (try Self.encode(service.reminderPreview()), false)
                default:
                    throw PluginAutomationError.denied
                }
            }
            return (response, changed)
        } catch let error as NSError where error.domain == "TodoRepository"
            && [SQLITE_BUSY, SQLITE_LOCKED].contains(Int32(error.code)) {
            throw PluginAutomationError.busy
        }
    }

    /// 只在首次授权写入时建表，旧版及界面仍可照常操作 todos。编辑和删除也必须使旧引用失效。
    private func ensureSchema() throws {
        let sql = """
        CREATE TABLE IF NOT EXISTS todo_automation_records (
            todoID INTEGER PRIMARY KEY, publicID TEXT UNIQUE NOT NULL,
            subject TEXT NOT NULL, domain TEXT NOT NULL, revision INTEGER NOT NULL DEFAULT 1
        );
        CREATE TABLE IF NOT EXISTS todo_automation_receipts (
            subject TEXT NOT NULL, domain TEXT NOT NULL, action TEXT NOT NULL, token TEXT NOT NULL,
            digest TEXT NOT NULL, publicID TEXT NOT NULL, completed INTEGER NOT NULL, revision INTEGER NOT NULL,
            stamp INTEGER NOT NULL, PRIMARY KEY(subject, domain, action, token)
        ) WITHOUT ROWID;
        CREATE INDEX IF NOT EXISTS todo_receipt_expiry ON todo_automation_receipts(stamp);
        CREATE TRIGGER IF NOT EXISTS todo_automation_changed AFTER UPDATE OF text, isCompleted, priority, dueDate ON todos
        WHEN OLD.text IS NOT NEW.text OR OLD.isCompleted IS NOT NEW.isCompleted OR OLD.priority IS NOT NEW.priority OR OLD.dueDate IS NOT NEW.dueDate BEGIN
            UPDATE todo_automation_records SET revision = revision + 1 WHERE todoID = NEW.id;
        END;
        CREATE TRIGGER IF NOT EXISTS todo_automation_deleted AFTER DELETE ON todos BEGIN
            DELETE FROM todo_automation_records WHERE todoID = OLD.id;
        END;
        """
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw TodoRepository.databaseError(db) }
    }

    private func query<T>(_ sql: String, _ values: [String] = [], read: (OpaquePointer) throws -> T) throws -> T? {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw TodoRepository.databaseError(db)
        }
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_bind_parameter_count(stmt) == values.count else { throw PluginAutomationError.unknown }
        for (i, value) in values.enumerated() {
            PluginSQLiteDatabase.bindText(stmt, index: Int32(i + 1), value: value)
        }
        switch sqlite3_step(stmt) {
        case SQLITE_ROW: return try read(stmt)
        case SQLITE_DONE: return nil
        default: throw TodoRepository.databaseError(db)
        }
    }

    private func execute(_ sql: String, _ values: [String]) throws {
        let _: Void? = try query(sql, values) { _ in throw PluginAutomationError.unknown }
    }

    private func hasRecords() throws -> Bool {
        try query("SELECT 1 FROM sqlite_master WHERE type='table' AND name='todo_automation_records'") { _ in true } ?? false
    }

    private func load() throws -> (rowID: Int64, record: Record) {
        guard let id = request.arguments.id else { throw PluginAutomationError.invalidInput }
        let sql = """
            SELECT t.id, t.isCompleted, a.revision, t.text
            FROM todo_automation_records a JOIN todos t ON a.todoID = t.id
            WHERE a.subject = ? AND a.domain = ? AND a.publicID = ?
            """
        guard let result = try query(sql, owner + [id], read: { stmt in
            (sqlite3_column_int64(stmt, 0),
             Record(id: id, completed: sqlite3_column_int(stmt, 1) != 0, revision: sqlite3_column_int64(stmt, 2),
                    text: PluginSQLiteDatabase.columnText(stmt, index: 3)))
        }) else { throw PluginAutomationError.denied }
        return result
    }

    private func queryList() throws -> QueryResult {
        let args = request.arguments
        let limit = max(1, min(50, args.limit ?? 20))
        let offset = max(0, min(10_000, args.offset ?? 0))
        var whereClauses = ["a.subject = ?", "a.domain = ?"]
        var params = owner
        if let completed = args.completed {
            whereClauses.append("t.isCompleted = ?")
            params.append(completed ? "1" : "0")
        }
        let iso = ISO8601DateFormatter()
        if let dueAfter = args.dueAfter, !dueAfter.isEmpty {
            guard iso.date(from: dueAfter) != nil else { throw PluginAutomationError.invalidInput }
            whereClauses.append("t.dueDate >= ?")
            params.append(dueAfter)
        }
        if let dueBefore = args.dueBefore, !dueBefore.isEmpty {
            guard iso.date(from: dueBefore) != nil else { throw PluginAutomationError.invalidInput }
            whereClauses.append("t.dueDate <= ?")
            params.append(dueBefore)
        }
        let whereSQL = whereClauses.joined(separator: " AND ")
        let sql = """
            SELECT a.publicID, t.isCompleted, a.revision, t.text, t.priority, t.dueDate
            FROM todo_automation_records a JOIN todos t ON a.todoID = t.id
            WHERE \(whereSQL)
            ORDER BY a.todoID DESC
            LIMIT ? OFFSET ?
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw TodoRepository.databaseError(db)
        }
        defer { sqlite3_finalize(stmt) }
        for (i, value) in params.enumerated() {
            PluginSQLiteDatabase.bindText(stmt, index: Int32(i + 1), value: value)
        }
        sqlite3_bind_int(stmt, Int32(params.count + 1), Int32(limit + 1))
        sqlite3_bind_int(stmt, Int32(params.count + 2), Int32(offset))
        var rows: [Record] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let publicID = PluginSQLiteDatabase.columnText(stmt, index: 0) else { continue }
            rows.append(Record(
                id: publicID,
                completed: sqlite3_column_int(stmt, 1) != 0,
                revision: sqlite3_column_int64(stmt, 2),
                text: PluginSQLiteDatabase.columnText(stmt, index: 3),
                priority: PluginSQLiteDatabase.columnText(stmt, index: 4),
                dueDate: PluginSQLiteDatabase.columnText(stmt, index: 5)
            ))
        }
        let hasMore = rows.count > limit
        let page = Array(rows.prefix(limit))

        let summarySQL = """
            SELECT
                SUM(CASE WHEN t.isCompleted = 0 THEN 1 ELSE 0 END),
                SUM(CASE WHEN t.isCompleted = 1 THEN 1 ELSE 0 END),
                SUM(CASE WHEN t.isCompleted = 0 AND t.dueDate IS NOT NULL AND t.dueDate < ? THEN 1 ELSE 0 END)
            FROM todo_automation_records a JOIN todos t ON a.todoID = t.id
            WHERE a.subject = ? AND a.domain = ?
            """
        let nowISO = iso.string(from: Date())
        let summary = try query(summarySQL, [nowISO] + owner, read: { s in
            Summary(
                activeCount: Int(sqlite3_column_int(s, 0)),
                completedCount: Int(sqlite3_column_int(s, 1)),
                overdueCount: Int(sqlite3_column_int(s, 2))
            )
        }) ?? Summary(activeCount: 0, completedCount: 0, overdueCount: 0)
        return QueryResult(items: page, summary: summary, hasMore: hasMore)
    }

    private func reminderPreview() throws -> ReminderPreview {
        let (rowID, current) = try load()
        let linked = try query("SELECT reminderIdentifier FROM todos WHERE id = ?", [String(rowID)], read: { s in
            let text = PluginSQLiteDatabase.columnText(s, index: 0)
            return text != nil && !(text?.isEmpty ?? true)
        }) ?? false
        let syncEnabled = UserDefaults.standard.bool(forKey: Constants.UserDefaultsKeys.todoSyncWithAppleReminders)
        return ReminderPreview(id: current.id, revision: current.revision, syncEnabled: syncEnabled, hasLinkedReminder: linked)
    }

    private func write(using repository: TodoRepository) throws -> (Record, Bool) {
        let args = request.arguments
        guard ["todo.create", "todo.set_completed", "todo.update"].contains(request.actionID),
              let key = args.idempotencyKey else { throw PluginAutomationError.invalidInput }
        try ensureSchema()
        let now = Int64(Date().timeIntervalSince1970)
        try execute("DELETE FROM todo_automation_receipts WHERE stamp <= ?", [String(now - 86_400)])
        let identity = owner + [request.actionID, key]
        let lookup = """
            SELECT digest, publicID, completed, revision FROM todo_automation_receipts
            WHERE subject = ? AND domain = ? AND action = ? AND token = ?
            """
        // 重试先取当次结果。之后的编辑、版本变更或满额不能使同键重放产生新写入。
        if let previous = try query(lookup, identity, read: { stmt -> Record in
            guard PluginSQLiteDatabase.columnText(stmt, index: 0) == request.digest,
                  let id = PluginSQLiteDatabase.columnText(stmt, index: 1) else { throw PluginAutomationError.conflict }
            return Record(id: id, completed: sqlite3_column_int(stmt, 2) != 0, revision: sqlite3_column_int64(stmt, 3))
        }) { return (previous, false) }
        let count = try query("SELECT COUNT(*) FROM todo_automation_receipts WHERE subject = ?",
                              [request.subject.uuidString]) { sqlite3_column_int($0, 0) }
        guard let count, count < 1_000 else { throw PluginAutomationError.busy }

        let result: Record
        let changed: Bool
        if request.actionID == "todo.create" {
            guard let text = args.text, !text.isEmpty else { throw PluginAutomationError.invalidInput }
            let rowID = try repository.insert(TodoItem(text: text), in: db)
            let id = UUID().uuidString
            try execute("INSERT INTO todo_automation_records(subject, domain, todoID, publicID) VALUES (?, ?, ?, ?)",
                        owner + [String(rowID), id])
            result = Record(id: id, completed: false, revision: 1)
            changed = true
        } else if request.actionID == "todo.update" {
            guard let revision = args.expectedRevision else { throw PluginAutomationError.invalidInput }
            let (rowID, current) = try load()
            guard current.revision == revision else { throw PluginAutomationError.conflict }
            var didMutate = false
            if let newText = args.text {
                let trimmed = newText.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { throw PluginAutomationError.invalidInput }
                try execute("UPDATE todos SET text = ? WHERE id = ?", [trimmed, String(rowID)])
                didMutate = true
            }
            if let newPriority = args.priority {
                guard Priority(rawValue: newPriority) != nil else { throw PluginAutomationError.invalidInput }
                try execute("UPDATE todos SET priority = ? WHERE id = ?", [newPriority, String(rowID)])
                didMutate = true
            }
            if let dueRaw = args.dueDate {
                if dueRaw.isEmpty {
                    try execute("UPDATE todos SET dueDate = NULL WHERE id = ?", [String(rowID)])
                } else {
                    guard ISO8601DateFormatter().date(from: dueRaw) != nil else { throw PluginAutomationError.invalidInput }
                    try execute("UPDATE todos SET dueDate = ? WHERE id = ?", [dueRaw, String(rowID)])
                }
                didMutate = true
            }
            guard didMutate else { throw PluginAutomationError.invalidInput }
            var updated = try load().record
            updated.text = nil
            result = updated
            changed = true
        } else {
            guard let value = args.completed, let revision = args.expectedRevision else {
                throw PluginAutomationError.invalidInput
            }
            let (rowID, current) = try load()
            guard current.revision == revision else { throw PluginAutomationError.conflict }
            try TodoRepository.setCompleted(value, id: rowID, in: db)
            var updated = try load().record
            updated.text = nil
            result = updated
            changed = current.completed != value
        }
        try execute("""
            INSERT INTO todo_automation_receipts(subject, domain, action, token, digest, publicID, completed, revision, stamp)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
            """, identity + [request.digest, result.id, result.completed ? "1" : "0", String(result.revision), String(now)])
        return (result, changed)
    }
}
