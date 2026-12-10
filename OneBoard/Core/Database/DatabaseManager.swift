import Foundation
import GRDB
import OneBoardCore

/// 数据库迁移步骤：用于将各业务模块的建表/改表迁移按固定顺序注入 `DatabaseManager`。
public struct DatabaseMigrationStep: Sendable {
    public let order: Int
    public let identifier: String
    public let migrate: @Sendable (Database) throws -> Void

    public init(order: Int, identifier: String, migrate: @escaping @Sendable (Database) throws -> Void) {
        self.order = order
        self.identifier = identifier
        self.migrate = migrate
    }
}

/// 业务模块实现此协议以向 `DatabaseManager` 提供自身迁移步骤，避免基础设施反向依赖业务模块。
public protocol DatabaseMigrationProvider {
    static var migrationSteps: [DatabaseMigrationStep] { get }
}

/// 数据库管理器 - 单例
public final class DatabaseManager: @unchecked Sendable {
    public static let shared = DatabaseManager()

    private let lock = NSLock()
    private var dbWriter: (any DatabaseWriter)?
    private var registeredProviders: [ObjectIdentifier: any DatabaseMigrationProvider.Type] = [:]
    private var providerRegistrationOrder: [any DatabaseMigrationProvider.Type] = []

    private init() {}

    /// 测试可注入独立数据库，避免触碰用户数据。
    public init(queue: any DatabaseWriter) { self.dbWriter = queue }

    /// 获取数据库写入器（生产环境为 WAL DatabasePool，测试环境可为内存 DatabaseQueue）
    public var queue: any DatabaseWriter {
        get throws {
            lock.lock()
            defer { lock.unlock() }
            if let dbWriter = dbWriter {
                return dbWriter
            }
            throw DatabaseError.notInitialized
        }
    }

    /// 注册外部业务模块的迁移提供者（幂等）。
    public func registerMigrationProviders(_ providers: [any DatabaseMigrationProvider.Type]) {
        lock.lock()
        defer { lock.unlock() }
        for provider in providers {
            let key = ObjectIdentifier(provider)
            if registeredProviders[key] == nil {
                registeredProviders[key] = provider
                providerRegistrationOrder.append(provider)
            }
        }
    }

    /// 初始化数据库（应用启动时调用）
    public func initialize(providers: [any DatabaseMigrationProvider.Type] = []) throws {
        registerMigrationProviders(providers)

        let dbPath = databasePath()
        let pool = try DatabasePool(path: dbPath)

        let snapshotProviders: [any DatabaseMigrationProvider.Type] = {
            lock.lock()
            defer { lock.unlock() }
            return providerRegistrationOrder
        }()

        var steps: [DatabaseMigrationStep] = [
            DatabaseMigrationStep(order: 1, identifier: V1_CreateClipboardTable.identifier) { db in
                try V1_CreateClipboardTable.migrate(db)
            },
            DatabaseMigrationStep(order: 2, identifier: V2_CreateFileStageTable.identifier) { db in
                try V2_CreateFileStageTable.migrate(db)
            },
            DatabaseMigrationStep(order: 3, identifier: V3_CreateTodoTable.identifier) { db in
                try V3_CreateTodoTable.migrate(db)
            },
            DatabaseMigrationStep(order: 4, identifier: V4_AddTodoSortOrder.identifier) { db in
                try V4_AddTodoSortOrder.migrate(db)
            },
            DatabaseMigrationStep(order: 5, identifier: V5_CreatePrivateDataTables.identifier) { db in
                try V5_CreatePrivateDataTables.migrate(db)
            },
            DatabaseMigrationStep(order: 10, identifier: V10_AddTodoReminderIdentifier.identifier) { db in
                try V10_AddTodoReminderIdentifier.migrate(db)
            },
            DatabaseMigrationStep(order: 11, identifier: V11_AddTodoListMetadata.identifier) { db in
                try V11_AddTodoListMetadata.migrate(db)
            },
            DatabaseMigrationStep(order: 13, identifier: "v13_drop_unused_clipboard_fts") { db in
                try db.execute(sql: "DROP TABLE IF EXISTS clipboard_fts")
            },
            DatabaseMigrationStep(order: 14, identifier: "v14_clipboard_ocr_text") { db in
                try db.alter(table: "clipboard_history") { table in
                    table.add(column: "ocrText", .text)
                    table.add(column: "ocrStatus", .integer).notNull().defaults(to: 0)
                }
            },
            DatabaseMigrationStep(order: 16, identifier: "v16_clipboard_semantic_meta") { db in
                try db.alter(table: "clipboard_history") { table in
                    table.add(column: "semanticTitle", .text)
                    table.add(column: "semanticTags", .text)
                    table.add(column: "semanticCategory", .text)
                    table.add(column: "semanticStatus", .integer).notNull().defaults(to: 0)
                }
            },
        ]

        var seenIdentifiers = Set(steps.map(\.identifier))
        for provider in snapshotProviders {
            for step in provider.migrationSteps where seenIdentifiers.insert(step.identifier).inserted {
                steps.append(step)
            }
        }
        steps.sort { $0.order < $1.order }

        // 按版本号顺序注册迁移
        var migrator = DatabaseMigrator()
        for step in steps {
            migrator.registerMigration(step.identifier) { db in
                try step.migrate(db)
            }
        }

        try migrator.migrate(pool)
        try secureDatabaseFiles(at: dbPath)
        lock.lock()
        self.dbWriter = pool
        lock.unlock()
    }

    /// 执行 WAL Checkpoint + VACUUM 回收已删除记录占用的磁盘空间，返回压缩前后总字节数。
    public func vacuumAndCheckpoint() throws -> (beforeBytes: Int64, afterBytes: Int64) {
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

    public static func databaseTotalBytes(at databasePath: String = AppStoragePaths.databaseFile.path) -> Int64 {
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

public enum DatabaseError: Error {
    case notInitialized
    case migrationFailed(String)
}
