import Foundation
import GRDB

/// 数据库管理器 - 单例
final class DatabaseManager {
    static let shared = DatabaseManager()

    private var dbWriter: (any DatabaseWriter)?

    private init() {}

    /// 测试可注入独立数据库，避免触碰用户数据。
    init(queue: any DatabaseWriter) { self.dbWriter = queue }

    /// 获取数据库写入器（生产环境为 WAL DatabasePool，测试环境可为内存 DatabaseQueue）
    var queue: any DatabaseWriter {
        get throws {
            if let dbWriter = dbWriter {
                return dbWriter
            }
            throw DatabaseError.notInitialized
        }
    }

    /// 初始化数据库（应用启动时调用）
    func initialize() throws {
        let dbPath = databasePath()
        let pool = try DatabasePool(path: dbPath)

        // 注册迁移
        var migrator = DatabaseMigrator()
        migrator.registerMigration(V1_CreateClipboardTable.identifier) { db in
            try V1_CreateClipboardTable.migrate(db)
        }
        migrator.registerMigration(V2_CreateFileStageTable.identifier) { db in
            try V2_CreateFileStageTable.migrate(db)
        }
        migrator.registerMigration(V3_CreateTodoTable.identifier) { db in
            try V3_CreateTodoTable.migrate(db)
        }
        migrator.registerMigration(V4_AddTodoSortOrder.identifier) { db in
            try V4_AddTodoSortOrder.migrate(db)
        }
        migrator.registerMigration(V5_CreatePrivateDataTables.identifier) { db in
            try V5_CreatePrivateDataTables.migrate(db)
        }

        migrator.registerMigration("v6_ai_usage_events") { db in
            try AIUsageStore.migrate(db)
        }
        migrator.registerMigration("v7_clipboard_templates") { db in
            try ClipboardTemplateStore.migrate(db)
        }
        migrator.registerMigration("v8_crypto_keys") { db in
            try CryptoKeyStore.migrate(db)
        }
        migrator.registerMigration("v9_network_capture") { db in
            try CaptureRepository.migrate(db)
        }
        migrator.registerMigration(V10_AddTodoReminderIdentifier.identifier) { db in
            try V10_AddTodoReminderIdentifier.migrate(db)
        }
        migrator.registerMigration(V11_AddTodoListMetadata.identifier) { db in
            try V11_AddTodoListMetadata.migrate(db)
        }
        migrator.registerMigration("v12_launcher_state") { db in
            try LauncherStore.migrate(db)
        }
        migrator.registerMigration("v13_drop_unused_clipboard_fts") { db in
            try db.execute(sql: "DROP TABLE IF EXISTS clipboard_fts")
        }
        migrator.registerMigration("v14_clipboard_ocr_text") { db in
            try db.alter(table: "clipboard_history") { table in
                table.add(column: "ocrText", .text)
                table.add(column: "ocrStatus", .integer).notNull().defaults(to: 0)
            }
        }
        migrator.registerMigration("v15_screen_memory") { db in
            try ScreenMemoryStore.migrate(db)
        }
        migrator.registerMigration("v16_clipboard_semantic_meta") { db in
            try db.alter(table: "clipboard_history") { table in
                table.add(column: "semanticTitle", .text)
                table.add(column: "semanticTags", .text)
                table.add(column: "semanticCategory", .text)
                table.add(column: "semanticStatus", .integer).notNull().defaults(to: 0)
            }
        }
        migrator.registerMigration("v17_screen_memory_input_index") { db in
            try ScreenMemoryStore.migrateV17(db)
        }
        migrator.registerMigration("v18_screen_memory_display") { db in
            try ScreenMemoryStore.migrateV18(db)
        }
        migrator.registerMigration("v19_screen_memory_semantic_vectors") { db in
            try ScreenMemoryStore.migrateV19(db)
        }
        migrator.registerMigration("v20_screen_memory_multi_source") { db in
            try ScreenMemoryStore.migrateV20(db)
        }
        migrator.registerMigration("v21_screen_memory_knowledge_base") { db in
            try ScreenMemoryStore.migrateV21(db)
        }
        migrator.registerMigration("v22_screen_memory_file_index") { db in
            try ScreenMemoryStore.migrateV22(db)
        }
        try migrator.migrate(pool)
        try secureDatabaseFiles(at: dbPath)
        self.dbWriter = pool
    }

    /// 执行 WAL Checkpoint + VACUUM 回收已删除记录占用的磁盘空间，返回压缩前后总字节数。
    func vacuumAndCheckpoint() throws -> (beforeBytes: Int64, afterBytes: Int64) {
        let dbPath = databasePath()
        let before = Self.databaseTotalBytes(at: dbPath)
        let writer = try queue
        try writer.writeWithoutTransaction { db in
            try db.execute(sql: "PRAGMA wal_checkpoint(TRUNCATE)")
            try db.execute(sql: "VACUUM")
            // VACUUM 在 WAL 模式下会把重写页写入 -wal，必须再次截断才能真正释放磁盘空间。
            try db.execute(sql: "PRAGMA wal_checkpoint(TRUNCATE)")
        }
        try secureDatabaseFiles(at: dbPath)
        let after = Self.databaseTotalBytes(at: dbPath)
        return (before, after)
    }

    static func databaseTotalBytes(at databasePath: String = AppStoragePaths.databaseFile.path) -> Int64 {
        let fm = FileManager.default
        return [databasePath, databasePath + "-wal", databasePath + "-shm"].reduce(0) { sum, path in
            let size = (try? fm.attributesOfItem(atPath: path)[.size] as? NSNumber)?.int64Value ?? 0
            return sum + size
        }
    }

    /// 数据库文件路径
    private func databasePath() -> String {
        let appFolder = AppStoragePaths.applicationSupportRoot
        try? FileManager.default.createDirectory(
            at: appFolder,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: appFolder.path)

        return AppStoragePaths.databaseFile.path
    }

    private func secureDatabaseFiles(at databasePath: String) throws {
        let fileManager = FileManager.default
        for path in [databasePath, databasePath + "-wal", databasePath + "-shm"]
        where fileManager.fileExists(atPath: path) {
            try fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
        }
    }
}

enum DatabaseError: Error {
    case notInitialized
    case migrationFailed(String)
}
