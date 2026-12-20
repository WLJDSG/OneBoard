import AppKit
import Carbon.HIToolbox
import Foundation
import GRDB
import SwiftUI

typealias SettingsActionStyle = PluginActionStyle
typealias SettingsBackdrop = PluginBackdrop
typealias SettingsPickerOption = PluginPickerOption

typealias SettingsForm = PluginSettingsForm

enum SettingsPalette {
    static let accent = PluginPalette.accent
    static let teal = Color(nsColor: .systemTeal)
    static let ink = Color.primary
    static let muted = Color.secondary
    static let canvas = PluginPalette.canvas
    static let surface = PluginPalette.surface
    static let border = PluginPalette.border
    static let hover = PluginPalette.hover
    static let onAccent = PluginPalette.onAccent
}

enum InterfaceMetrics {
    static let panelRadius: CGFloat = 16
    static let cardRadius: CGFloat = 12
    static let controlRadius: CGFloat = 8
    static let controlHeight: CGFloat = 30
    static let panelInset: CGFloat = 16
    static let pageInset: CGFloat = 28
}

enum FeaturePalette {
    static let accent = SettingsPalette.accent
    static let text = Color.primary
    static let secondary = Color.secondary
    static let surface = SettingsPalette.surface
    static let border = SettingsPalette.border
    static let hover = SettingsPalette.hover
}

enum L10n {
    static var language: String { UserDefaults.standard.string(forKey: "app_language") ?? "zh-Hans" }
    static func tr(_ key: String) -> String { PluginHostBridge.localize(key) }
    static func format(_ key: String, _ args: CVarArg...) -> String {
        String(format: PluginHostBridge.localize(key), arguments: args)
    }
}

enum AppLogger {
    struct CategoryLogger {
        let name: String
        func info(_ msg: String) { PluginHostBridge.log(level: "info", "[\(name)] \(msg)") }
        func notice(_ msg: String) { PluginHostBridge.log(level: "info", "[\(name)] \(msg)") }
        func warning(_ msg: String) { PluginHostBridge.log(level: "warn", "[\(name)] \(msg)") }
        func error(_ msg: String) { PluginHostBridge.log(level: "error", "[\(name)] \(msg)") }
        func debug(_ msg: String) {}
    }

    static let app = CategoryLogger(name: "LocalIntelligence")
    static let shared = CategoryLogger(name: "LocalIntelligence")
}

enum Constants {
    struct UserDefaultsKeys {
        static let webArchiveDirectoryPath = "webArchiveDirectoryPath"
    }
}

enum AppStoragePaths {
    static func appSupportDirectory() -> URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("OneBoard", isDirectory: true)
    }

    static var applicationSupportRoot: URL { appSupportDirectory() }

    static var screenMemoryFramesDir: URL {
        appSupportDirectory().appendingPathComponent("ScreenMemory", isDirectory: true)
    }

    static var localModelsDir: URL {
        appSupportDirectory().appendingPathComponent("Models", isDirectory: true)
    }

    static var localIntelligenceRuntimeDir: URL {
        appSupportDirectory().appendingPathComponent("LocalIntelligence", isDirectory: true)
    }

    static func oneBoardDatabaseURL() -> URL {
        appSupportDirectory().appendingPathComponent("oneboard.sqlite")
    }
}

enum OneBoardPluginID {
    static let clipboard = "com.oneboard.plugin.clipboard"
}

@MainActor
final class FeaturePluginRegistry: ObservableObject {
    static let shared = FeaturePluginRegistry()
    func isEnabled(_ pluginID: String) -> Bool {
        PluginHostBridge.isPluginEnabled(pluginID)
    }
}

enum PermissionManager {
    enum SystemCapabilityKind: String {
        case fullDiskAccess
        case accessibility
        case screenRecording
    }

    struct SharedProxy {
        var hasScreenRecordingPermission: Bool { PluginHostBridge.hasScreenRecordingPermission() }
        var hasAccessibilityPermission: Bool { PluginHostBridge.hasAccessibilityPermission() }
        var hasFullDiskAccessPermission: Bool { PluginHostBridge.hasFullDiskAccess() }
        @MainActor
        func openSystemCapability(_ kind: SystemCapabilityKind) {
            switch kind {
            case .fullDiskAccess: PluginHostBridge.openFullDiskAccessSettings()
            case .accessibility: PluginHostBridge.promptAccessibilityPermission()
            case .screenRecording: PluginHostBridge.openScreenRecordingSettings()
            }
        }
    }

    static let shared = SharedProxy()
}

enum SecureInputMonitor {
    struct SystemState {
        let isLocked: Bool
    }

    static func inspectSystemState() -> SystemState {
        SystemState(isLocked: IsSecureEventInputEnabled())
    }
}

struct ProcessRunResult: Sendable {
    let exitCode: Int32
    let stdoutData: Data
    let stderrData: Data
    let timedOut: Bool
    var stdout: String { String(data: stdoutData, encoding: .utf8) ?? "" }
    var stdoutString: String { stdout }
    var stderr: String { String(data: stderrData, encoding: .utf8) ?? "" }
    var stderrString: String { stderr }
    var succeeded: Bool { exitCode == 0 && !timedOut }
}

enum ProcessRunner {
    @discardableResult
    static func run(
        executablePath: String,
        arguments: [String] = [],
        environment: [String: String]? = nil,
        currentDirectoryURL: URL? = nil,
        timeout: TimeInterval = 30
    ) -> ProcessRunResult {
        #if ONEBOARD_MAC_APP_STORE
        return ProcessRunResult(exitCode: 126, stdoutData: Data(), stderrData: Data(), timedOut: false)
        #else
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = arguments
        if let environment { process.environment = environment }
        if let currentDirectoryURL { process.currentDirectoryURL = currentDirectoryURL }

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe
        let exited = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in exited.signal() }
        do {
            try process.run()
        } catch {
            return ProcessRunResult(exitCode: -1, stdoutData: Data(), stderrData: Data(error.localizedDescription.utf8), timedOut: false)
        }

        // 两条管道必须在子进程运行期间排空。每个缓冲区只有一个写入者，等待读完后再取值。
        final class Buffer: @unchecked Sendable {
            var data = Data()
            var failed = false

            func drain(_ pipe: Pipe, limit: Int, group: DispatchGroup) {
                DispatchQueue.global(qos: .utility).async(group: group) { [self] in
                    let handle = pipe.fileHandleForReading
                    defer { try? handle.close() }
                    do {
                        while let bytes = try handle.read(upToCount: 64 * 1024), !bytes.isEmpty {
                            guard data.count + bytes.count <= limit else {
                                failed = true
                                return
                            }
                            data.append(bytes)
                        }
                    } catch { failed = true }
                }
            }
        }

        let out = Buffer(), err = Buffer()
        let readers = DispatchGroup()
        out.drain(stdoutPipe, limit: 32 * 1024 * 1024, group: readers)
        err.drain(stderrPipe, limit: 1024 * 1024, group: readers)
        let deadline = DispatchTime.now() + timeout
        if exited.wait(timeout: deadline) == .timedOut {
            if process.isRunning { process.terminate() }
            if exited.wait(timeout: .now() + 0.2) == .timedOut && process.isRunning {
                kill(process.processIdentifier, SIGKILL)
            }
            return ProcessRunResult(exitCode: -1, stdoutData: Data(), stderrData: Data(), timedOut: true)
        }
        guard readers.wait(timeout: deadline) == .success else {
            return ProcessRunResult(exitCode: -1, stdoutData: Data(), stderrData: Data(), timedOut: true)
        }
        return ProcessRunResult(exitCode: out.failed || err.failed ? -1 : process.terminationStatus,
                                stdoutData: out.data, stderrData: err.data, timedOut: false)
        #endif
    }
}

extension Notification.Name {
    static let oneBoardWillActivateAuxiliaryWindow = Notification.Name("OneBoardWillActivateAuxiliaryWindow")
}

enum OneBoardModuleHooks {
    static var onSemanticEmbeddingModelChanged: @Sendable () async -> Void = {
        await ScreenMemorySemanticEmbedder.shared.reloadForActiveModelChange()
    }

    static var migrateLegacySemanticEmbeddingModel: @Sendable () -> Void = {
        ScreenMemorySemanticEmbedder.migrateLegacyModelIfNeeded()
    }

    static func isScreenRecordingPermissionGranted() -> Bool {
        PluginHostBridge.hasScreenRecordingPermission()
    }

    static func isAccessibilityPermissionGranted() -> Bool {
        PluginHostBridge.hasAccessibilityPermission()
    }

    @MainActor
    static func openPermissionSettings(_ kind: String) {
        PluginHostBridge.openPermissionSettings(kind)
    }

    @MainActor
    static func openSettings(tab: String) {
        PluginHostBridge.openSettings(tab: tab)
    }
}

final class DatabaseManager: @unchecked Sendable {
    static let shared = DatabaseManager()
    private let lock = NSLock()
    private var cachedPool: DatabasePool?

    var queue: any DatabaseWriter {
        get throws {
            try resolvedPool()
        }
    }

    private func resolvedPool() throws -> DatabasePool {
        try lock.withLock {
            if let cachedPool { return cachedPool }
            let url = AppStoragePaths.oneBoardDatabaseURL()
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            var config = Configuration()
            config.busyMode = .timeout(5.0)
            let pool = try DatabasePool(path: url.path, configuration: config)
            // 宿主 `grdb_migrations` 已为 v15~v22 写入空占位迁移，插件不能复用同一迁移记录，
            // 否则建表迁移会被跳过导致 `screen_memory_*` 表缺失；这里使用插件独立迁移记录表，
            // 并在已有旧库上幂等补建/升级表结构。
            let migrations: [(identifier: String, migrate: @Sendable (Database) throws -> Void)] = [
                ("v15_screen_memory", { db in try ScreenMemoryStore.migrate(db) }),
                ("v17_screen_memory_input_index", { db in try ScreenMemoryStore.migrateV17(db) }),
                ("v18_screen_memory_display", { db in try ScreenMemoryStore.migrateV18(db) }),
                ("v19_screen_memory_semantic_vectors", { db in try ScreenMemoryStore.migrateV19(db) }),
                ("v20_screen_memory_multi_source", { db in try ScreenMemoryStore.migrateV20(db) }),
                ("v21_screen_memory_knowledge_base", { db in try ScreenMemoryStore.migrateV21(db) }),
                ("v22_screen_memory_file_index", { db in try ScreenMemoryStore.migrateV22(db) }),
                ("v23_screen_memory_image_fingerprints", { db in try ScreenMemoryStore.migrateV23(db) }),
                ("v24_screen_memory_progress_indexes", { db in try ScreenMemoryStore.migrateV24(db) }),
            ]
            try pool.write { db in
                try db.execute(sql: """
                    CREATE TABLE IF NOT EXISTS local_intelligence_schema_migrations (
                        identifier TEXT PRIMARY KEY NOT NULL
                    )
                    """)
                let applied = try String.fetchSet(db, sql: "SELECT identifier FROM local_intelligence_schema_migrations")
                for migration in migrations where !applied.contains(migration.identifier) {
                    try migration.migrate(db)
                    try db.execute(
                        sql: "INSERT INTO local_intelligence_schema_migrations (identifier) VALUES (?)",
                        arguments: [migration.identifier]
                    )
                }
            }
            cachedPool = pool
            return pool
        }
    }
}
