import Foundation
import GRDB

struct ClipboardTemplate: Codable, Identifiable, FetchableRecord, PersistableRecord, Equatable {
    static let databaseTableName = "clipboard_templates"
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
        guard missing.isEmpty else { throw TextToolError(message: "请填写模板变量：" + missing.joined(separator: "、")) }
        let regex = try! NSRegularExpression(pattern: #"\{\{\s*([^{}]+?)\s*\}\}"#)
        let source = content as NSString
        var output = content
        // 从尾部替换，用户输入的占位符文本不会被递归展开。
        for match in regex.matches(in: content, range: NSRange(location: 0, length: source.length)).reversed() {
            let name = source.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespaces)
            if let range = Range(match.range, in: output) { output.replaceSubrange(range, with: replacements[name] ?? "") }
        }
        return output
    }
}

struct ClipboardTemplateStore {
    var queueProvider: () throws -> any DatabaseWriter = { try DatabaseManager.shared.queue }

    static func migrate(_ db: Database) throws {
        try db.create(table: ClipboardTemplate.databaseTableName) { t in
            t.column("id", .text).primaryKey()
            t.column("title", .text).notNull()
            t.column("groupName", .text).notNull()
            t.column("content", .text).notNull()
            t.column("updatedAt", .datetime).notNull()
        }
    }

    func all() async throws -> [ClipboardTemplate] {
        try await queueProvider().read { db in
            try ClipboardTemplate.order(Column("updatedAt").desc).fetchAll(db)
        }
    }

    func save(_ template: ClipboardTemplate) async throws {
        var value = template
        value.title = value.title.trimmingCharacters(in: .whitespacesAndNewlines)
        value.groupName = value.groupName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.title.isEmpty, !value.content.isEmpty else { throw TextToolError(message: "模板名称和内容不能为空") }
        if value.groupName.isEmpty { value.groupName = "常用" }
        value.updatedAt = Date()
        let saved = value
        try await queueProvider().write { db in try saved.save(db) }
    }

    func delete(_ id: String) async throws {
        _ = try await queueProvider().write { db in try ClipboardTemplate.deleteOne(db, key: id) }
    }
}
