import GRDB

/// V11 迁移：为待办事项表添加 Apple 提醒事项所属列表（分组）元数据
enum V11_AddTodoListMetadata {
    static let identifier = "v11_add_todo_list_metadata"

    static func migrate(_ db: Database) throws {
        try db.alter(table: "todos") { t in
            t.add(column: "listIdentifier", .text)
            t.add(column: "listName", .text)
            t.add(column: "listColorHex", .text)
        }
        try db.create(
            index: "idx_todos_list_identifier",
            on: "todos",
            columns: ["listIdentifier"]
        )
    }
}
