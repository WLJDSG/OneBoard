import Foundation
import SQLite3

/// 只有通过工具创建的记录才有外部 ID。原有待办不做批量迁移，也不向调用者暴露行号。
struct TodoAutomation {
    private struct Arguments: Decodable, Sendable {
        let id: String?
        let text: String?
        let completed: Bool?
        let expectedRevision: Int64?
        let idempotencyKey: String?
    }

    private typealias Request = PluginAutomationRequest<Arguments>

    private struct Record: Encodable, Sendable {
        let id: String
        let completed: Bool
        let revision: Int64
        var text: String?
    }

    private let db: OpaquePointer
    private let request: Request
    private var owner: [String] { [request.subject.uuidString, request.domain.uuidString] }

    static func perform(_ json: String, repository: TodoRepository,
                        beginCommit: @escaping @Sendable () -> Bool) async throws -> (response: String, changed: Bool) {
        let request = try Request.decode(json)
        let write = request.actionID != "todo.get"
        try Task.checkCancellation()
        do {
            let (result, changed) = try await repository.transaction(write: write, beginCommit: beginCommit) { handle in
                let service = Self(db: handle, request: request)
                if write { return try service.write(using: repository) }
                guard try service.hasRecords() else { throw PluginAutomationError.denied }
                return (try service.load().record, false)
            }
            return (String(decoding: try JSONEncoder().encode(["result": result]), as: UTF8.self), changed)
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
        CREATE TRIGGER IF NOT EXISTS todo_automation_changed AFTER UPDATE OF text, isCompleted ON todos
        WHEN OLD.text IS NOT NEW.text OR OLD.isCompleted IS NOT NEW.isCompleted BEGIN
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

    private func write(using repository: TodoRepository) throws -> (Record, Bool) {
        let args = request.arguments
        guard ["todo.create", "todo.set_completed"].contains(request.actionID),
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
