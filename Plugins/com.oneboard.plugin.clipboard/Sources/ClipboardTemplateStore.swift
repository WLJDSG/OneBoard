import Foundation
import SQLite3

struct ClipboardTemplate: Codable, Identifiable, Equatable {
    var id = UUID().uuidString
    var title: String
    var groupName: String = "常用"
    var content: String
    var updatedAt = Date()

    var variables: [String] {
        let regex = try! NSRegularExpression(pattern: #"\{\{\s*([^{}]+?)\s*\}\}"#)
        let source = content as NSString
        var names: [String] = []
        for match in regex.matches(in: content, range: NSRange(location: 0, length: source.length)) {
            let name = source.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespaces)
            if !names.contains(name) { names.append(name) }
        }
        return names
    }

    func render(values: [String: String], date: Date = Date(), timeZone: TimeZone = .current) throws -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        var replacements = values
        replacements["日期"] = formatter.string(from: date)
        formatter.dateFormat = "HH:mm:ss"
        replacements["时间"] = formatter.string(from: date)
        let missing = variables.filter { replacements[$0] == nil }
        guard missing.isEmpty else {
            throw NSError(domain: "ClipboardTemplateStore", code: -1, userInfo: [NSLocalizedDescriptionKey: "请填写模板变量：" + missing.joined(separator: "、")])
        }
        let regex = try! NSRegularExpression(pattern: #"\{\{\s*([^{}]+?)\s*\}\}"#)
        let source = content as NSString
        var output = content
        for match in regex.matches(in: content, range: NSRange(location: 0, length: source.length)).reversed() {
            let name = source.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespaces)
            if let range = Range(match.range, in: output) { output.replaceSubrange(range, with: replacements[name] ?? "") }
        }
        return output
    }
}

struct ClipboardTemplateStore: @unchecked Sendable {
    private static let sharedDatabase = PluginSQLiteDatabase(queueLabel: "com.oneboard.plugin.clipboard.templates.sqlite")
    private let database: PluginSQLiteDatabase

    init(database: PluginSQLiteDatabase = ClipboardTemplateStore.sharedDatabase) {
        self.database = database
    }

    private func ensureSchema(_ db: OpaquePointer) throws {
        try database.execute(db, sql: """
            CREATE TABLE IF NOT EXISTS clipboard_templates (
                id TEXT PRIMARY KEY,
                title TEXT NOT NULL,
                groupName TEXT NOT NULL,
                content TEXT NOT NULL,
                updatedAt DATETIME NOT NULL
            )
            """)
    }

    private static func sqliteError(_ db: OpaquePointer) -> NSError {
        NSError(domain: "PluginSQLiteDatabase", code: -1, userInfo: [NSLocalizedDescriptionKey: String(cString: sqlite3_errmsg(db))])
    }

    func all() async throws -> [ClipboardTemplate] {
        try await database.perform(setup: { try self.ensureSchema($0) }) { db in
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, "SELECT id, title, groupName, content, updatedAt FROM clipboard_templates ORDER BY updatedAt DESC", -1, &stmt, nil) == SQLITE_OK, let stmt else {
                throw Self.sqliteError(db)
            }
            defer { sqlite3_finalize(stmt) }
            var items: [ClipboardTemplate] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                items.append(ClipboardTemplate(
                    id: PluginSQLiteDatabase.columnText(stmt, index: 0) ?? UUID().uuidString,
                    title: PluginSQLiteDatabase.columnText(stmt, index: 1) ?? "",
                    groupName: PluginSQLiteDatabase.columnText(stmt, index: 2) ?? "常用",
                    content: PluginSQLiteDatabase.columnText(stmt, index: 3) ?? "",
                    updatedAt: PluginSQLiteDatabase.decodeDate(stmt: stmt, index: 4) ?? Date()
                ))
            }
            return items
        }
    }

    func save(_ template: ClipboardTemplate) async throws {
        var value = template
        value.title = value.title.trimmingCharacters(in: .whitespacesAndNewlines)
        value.groupName = value.groupName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.title.isEmpty, !value.content.isEmpty else {
            throw NSError(domain: "ClipboardTemplateStore", code: -1, userInfo: [NSLocalizedDescriptionKey: "模板名称和内容不能为空"])
        }
        if value.groupName.isEmpty { value.groupName = "常用" }
        value.updatedAt = Date()
        let saved = value
        try await database.perform(setup: { try self.ensureSchema($0) }) { db in
            let sql = """
                INSERT INTO clipboard_templates (id, title, groupName, content, updatedAt)
                VALUES (?, ?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET
                    title = excluded.title,
                    groupName = excluded.groupName,
                    content = excluded.content,
                    updatedAt = excluded.updatedAt
                """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
                throw Self.sqliteError(db)
            }
            defer { sqlite3_finalize(stmt) }
            PluginSQLiteDatabase.bindText(stmt, index: 1, value: saved.id)
            PluginSQLiteDatabase.bindText(stmt, index: 2, value: saved.title)
            PluginSQLiteDatabase.bindText(stmt, index: 3, value: saved.groupName)
            PluginSQLiteDatabase.bindText(stmt, index: 4, value: saved.content)
            PluginSQLiteDatabase.bindDate(stmt, index: 5, value: saved.updatedAt)
            guard sqlite3_step(stmt) == SQLITE_DONE else {
                throw Self.sqliteError(db)
            }
        }
    }

    func delete(_ id: String) async throws {
        try await database.perform(setup: { try self.ensureSchema($0) }) { db in
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, "DELETE FROM clipboard_templates WHERE id = ?", -1, &stmt, nil) == SQLITE_OK, let stmt else {
                throw Self.sqliteError(db)
            }
            defer { sqlite3_finalize(stmt) }
            PluginSQLiteDatabase.bindText(stmt, index: 1, value: id)
            guard sqlite3_step(stmt) == SQLITE_DONE else {
                throw Self.sqliteError(db)
            }
        }
    }
}
