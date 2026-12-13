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
        DatabaseMigrationStep(order: 6, identifier: "v6_ai_usage_events") { _ in
            // AI 用量表结构已由 com.oneboard.plugin.ai-hub 插件独立维护
        },
    ]
}

private enum ClipboardTemplateMigrationProvider: DatabaseMigrationProvider {
    static let migrationSteps: [DatabaseMigrationStep] = [
        DatabaseMigrationStep(order: 7, identifier: "v7_clipboard_templates") { _ in
            // 剪贴板模板表结构已由 com.oneboard.plugin.clipboard 插件独立维护
        },
    ]
}

private enum CryptoKeyMigrationProvider: DatabaseMigrationProvider {
    static let migrationSteps: [DatabaseMigrationStep] = [
        DatabaseMigrationStep(order: 8, identifier: "v8_crypto_keys") { _ in
            // 密钥记录表结构已由 com.oneboard.plugin.text-tools 插件独立维护
        },
    ]
}

private enum CaptureRepositoryMigrationProvider: DatabaseMigrationProvider {
    static let migrationSteps: [DatabaseMigrationStep] = [
        DatabaseMigrationStep(order: 9, identifier: "v9_network_capture") { _ in
            // 网络抓包表结构已由 com.oneboard.plugin.network-capture 插件独立维护
        },
    ]
}

private enum LauncherMigrationProvider: DatabaseMigrationProvider {
    static let migrationSteps: [DatabaseMigrationStep] = [
        DatabaseMigrationStep(order: 12, identifier: "v12_launcher_state") { _ in
            // 启动台状态表结构已由 com.oneboard.plugin.launcher 插件独立维护
        },
    ]
}

private enum ScreenMemoryMigrationProvider: DatabaseMigrationProvider {
    static let migrationSteps: [DatabaseMigrationStep] = [
        DatabaseMigrationStep(order: 15, identifier: "v15_screen_memory") { _ in },
        DatabaseMigrationStep(order: 17, identifier: "v17_screen_memory_input_index") { _ in },
        DatabaseMigrationStep(order: 18, identifier: "v18_screen_memory_display") { _ in },
        DatabaseMigrationStep(order: 19, identifier: "v19_screen_memory_semantic_vectors") { _ in },
        DatabaseMigrationStep(order: 20, identifier: "v20_screen_memory_multi_source") { _ in },
        DatabaseMigrationStep(order: 21, identifier: "v21_screen_memory_knowledge_base") { _ in },
        DatabaseMigrationStep(order: 22, identifier: "v22_screen_memory_file_index") { _ in },
    ]
}
