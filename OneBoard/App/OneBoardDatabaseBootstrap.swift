import Foundation
import GRDB
import OneBoardPersistence

/// 在应用装配层集中注册各业务模块的数据库迁移步骤，保持 `OneBoardPersistence` 与业务层解耦。
enum OneBoardDatabaseBootstrap {
    static func registerAll() {
        DatabaseManager.shared.registerMigrationProviders([
            AIUsageMigrationProvider.self,
            ClipboardTemplateMigrationProvider.self,
            CryptoKeyMigrationProvider.self,
            CaptureRepositoryMigrationProvider.self,
            LauncherMigrationProvider.self,
            ScreenMemoryMigrationProvider.self,
        ])
    }
}

extension DatabaseManager {
    func initializeOneBoard() throws {
        OneBoardDatabaseBootstrap.registerAll()
        try initialize()
    }
}

private enum AIUsageMigrationProvider: DatabaseMigrationProvider {
    static let migrationSteps: [DatabaseMigrationStep] = [
        DatabaseMigrationStep(order: 6, identifier: "v6_ai_usage_events") { db in
            try AIUsageStore.migrate(db)
        },
    ]
}

private enum ClipboardTemplateMigrationProvider: DatabaseMigrationProvider {
    static let migrationSteps: [DatabaseMigrationStep] = [
        DatabaseMigrationStep(order: 7, identifier: "v7_clipboard_templates") { db in
            try ClipboardTemplateStore.migrate(db)
        },
    ]
}

private enum CryptoKeyMigrationProvider: DatabaseMigrationProvider {
    static let migrationSteps: [DatabaseMigrationStep] = [
        DatabaseMigrationStep(order: 8, identifier: "v8_crypto_keys") { db in
            try CryptoKeyStore.migrate(db)
        },
    ]
}

private enum CaptureRepositoryMigrationProvider: DatabaseMigrationProvider {
    static let migrationSteps: [DatabaseMigrationStep] = [
        DatabaseMigrationStep(order: 9, identifier: "v9_network_capture") { db in
            try CaptureRepository.migrate(db)
        },
    ]
}

private enum LauncherMigrationProvider: DatabaseMigrationProvider {
    static let migrationSteps: [DatabaseMigrationStep] = [
        DatabaseMigrationStep(order: 12, identifier: "v12_launcher_state") { db in
            try LauncherStore.migrate(db)
        },
    ]
}

private enum ScreenMemoryMigrationProvider: DatabaseMigrationProvider {
    static let migrationSteps: [DatabaseMigrationStep] = [
        DatabaseMigrationStep(order: 15, identifier: "v15_screen_memory") { db in
            try ScreenMemoryStore.migrate(db)
        },
        DatabaseMigrationStep(order: 17, identifier: "v17_screen_memory_input_index") { db in
            try ScreenMemoryStore.migrateV17(db)
        },
        DatabaseMigrationStep(order: 18, identifier: "v18_screen_memory_display") { db in
            try ScreenMemoryStore.migrateV18(db)
        },
        DatabaseMigrationStep(order: 19, identifier: "v19_screen_memory_semantic_vectors") { db in
            try ScreenMemoryStore.migrateV19(db)
        },
        DatabaseMigrationStep(order: 20, identifier: "v20_screen_memory_multi_source") { db in
            try ScreenMemoryStore.migrateV20(db)
        },
        DatabaseMigrationStep(order: 21, identifier: "v21_screen_memory_knowledge_base") { db in
            try ScreenMemoryStore.migrateV21(db)
        },
        DatabaseMigrationStep(order: 22, identifier: "v22_screen_memory_file_index") { db in
            try ScreenMemoryStore.migrateV22(db)
        },
    ]
}
