import GRDB

/// V10 迁移：为待办事项表添加 Apple 提醒事项唯一标识，用于双向同步
enum V10_AddTodoReminderIdentifier {
    static let identifier = "v10_todo_reminder_identifier"

    static func migrate(_ db: Database) throws {
        try db.alter(table: "todos") { t in
            t.add(column: "reminderIdentifier", .text)
        }
        try db.create(
            index: "idx_todos_reminder_identifier",
            on: "todos",
            columns: ["reminderIdentifier"]
        )
    }
}
