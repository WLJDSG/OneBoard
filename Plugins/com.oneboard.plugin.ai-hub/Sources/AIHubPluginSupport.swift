import AppKit
import Foundation
import SQLite3
import SwiftUI

// MARK: - SDK Shims

typealias SettingsActionStyle = PluginActionStyle
typealias SettingsBackdrop = PluginBackdrop
typealias SettingsPickerOption = PluginPickerOption

typealias SettingsForm = PluginSettingsForm

struct SettingsEditorGroupStyle: GroupBoxStyle {
    func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            configuration.label.font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                .padding(.horizontal, 4)
            SettingsCard { configuration.content.padding(18) }
        }
    }
}

@MainActor
final class SettingsWindowManager {
    enum Tab: String {
        case aiAccounts
        case codexAccounts
        case claudeAccounts
    }
    static let shared = SettingsWindowManager()
    func show(selectedTab: Tab) {
        PluginHostBridge.openSettings(tab: selectedTab.rawValue)
    }
}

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

    static let app = CategoryLogger(name: "AIHub")
}

enum Constants {
    static let codexDesktopBundleIdentifier = "com.openai.codex"
    static let antigravityDesktopBundleIdentifier = "com.google.antigravity"
    static let workBuddyDesktopBundleIdentifier = "com.tencent.workbuddy.mac"

    struct UserDefaultsKeys {
        static let codexAccountProfiles = "codex_account_profiles"
        static let activeCodexAccountID = "active_codex_account_id"
        static let pendingCodexAccountID = "pending_codex_account_id"
        static let geminiAccountProfiles = "gemini_account_profiles"
        static let activeGeminiAccountID = "active_gemini_account_id"
        static let antigravityCLIQuotaSnapshot = "antigravity_cli_quota_snapshot"
        static let deepseekAccountProfiles = "deepseek_account_profiles"
        static let workBuddyAccountProfiles = "workbuddy_account_profiles"
        static let activeWorkBuddyAccountID = "active_workbuddy_account_id"
        static let workBuddyAutoCheckinEnabled = "workbuddy_auto_checkin_enabled"
        static let aiProviderProfiles = "ai_provider_profiles"
        static let activeCodexProviderID = "active_codex_provider_id"
        static let activeClaudeProviderID = "active_claude_provider_id"
        static let activeAntigravityProviderID = "active_antigravity_provider_id"
        static let activeWorkBuddyProviderID = "active_workbuddy_provider_id"
    }
}

enum AppStoragePaths {
    static func appSupportDirectory() -> URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("OneBoard", isDirectory: true)
    }

    static func oneBoardDatabaseURL() -> URL {
        appSupportDirectory().appendingPathComponent("oneboard.sqlite")
    }
}

struct ProcessRunResult: Sendable {
    let exitCode: Int32
    let stdoutData: Data
    let stderrData: Data
    let timedOut: Bool
    var stdout: String { String(data: stdoutData, encoding: .utf8) ?? "" }
    var stderr: String { String(data: stderrData, encoding: .utf8) ?? "" }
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
        if environment == nil, currentDirectoryURL == nil {
            let res = PluginProcessRunner.run(executablePath: executablePath, arguments: arguments, timeout: timeout)
            return ProcessRunResult(exitCode: res.exitCode, stdoutData: res.stdoutData, stderrData: res.stderrData, timedOut: false)
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = arguments
        if let environment { process.environment = environment }
        if let currentDirectoryURL { process.currentDirectoryURL = currentDirectoryURL }

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe
        do {
            try process.run()
        } catch {
            return ProcessRunResult(exitCode: -1, stdoutData: Data(), stderrData: Data(error.localizedDescription.utf8), timedOut: false)
        }

        final class Box: @unchecked Sendable { var data = Data() }
        let outBox = Box()
        let errBox = Box()
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            outBox.data = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }
        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            errBox.data = stderrPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }

        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.02)
        }
        if process.isRunning {
            process.terminate()
            Thread.sleep(forTimeInterval: 0.1)
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
            return ProcessRunResult(exitCode: -1, stdoutData: outBox.data, stderrData: errBox.data, timedOut: true)
        }
        _ = group.wait(timeout: .now() + 2.0)
        return ProcessRunResult(exitCode: process.terminationStatus, stdoutData: outBox.data, stderrData: errBox.data, timedOut: false)
        #endif
    }
}

extension Notification.Name {
    static let oneBoardPrivateConfigurationDidChange = Notification.Name("OneBoardPrivateConfigurationDidChange")
    static let oneBoardConfigurationDidSync = Notification.Name("OneBoardConfigurationDidSync")
    static let oneBoardPluginsDidChange = Notification.Name("OneBoardPluginsDidChange")
}

struct AIImageAttachment: Identifiable, Equatable, Sendable, Codable {
    let id: UUID
    let name: String
    let data: Data
    let mimeType: String
    var dataURL: String { "data:\(mimeType);base64,\(data.base64EncodedString())" }

    init(id: UUID = UUID(), name: String, data: Data, mimeType: String) {
        self.id = id
        self.name = name
        self.data = data
        self.mimeType = mimeType
    }
}

private struct PluginWidgetQuotaRingItem: Codable {
    let id: String
    let label: String
    let percent: Int
    let isDisabled: Bool
    let resetText: String?
    var window: String? = nil
}

private struct PluginWidgetQuotaVendorItem: Codable {
    let id: String
    let vendorKey: String
    let vendorTitle: String
    let accountTitle: String
    let isActive: Bool
    let rings: [PluginWidgetQuotaRingItem]
    let badgeText: String?
    let balanceText: String?
}

private struct PluginWidgetQuotaSnapshot: Codable {
    let items: [PluginWidgetQuotaVendorItem]
    let updatedAt: Date
}

final class WidgetSnapshotPublisher: @unchecked Sendable {
    static let shared = WidgetSnapshotPublisher()
    func publishQuotas() {
        Task { @MainActor in
            var items: [PluginWidgetQuotaVendorItem] = []

            if let codex = CodexAccountViewModel.shared.activeProfile ?? CodexAccountViewModel.shared.profiles.first {
                var rings: [PluginWidgetQuotaRingItem] = []
                if let five = codex.status?.fiveHour {
                    rings.append(PluginWidgetQuotaRingItem(
                        id: "codex-5h",
                        label: "5 小时",
                        percent: five.remainingPercent,
                        isDisabled: five.remainingPercent <= 0,
                        resetText: five.resetAt.map(Self.shortReset),
                        window: "5h"
                    ))
                }
                if let week = codex.status?.weekly {
                    rings.append(PluginWidgetQuotaRingItem(
                        id: "codex-7d",
                        label: "7 天",
                        percent: week.remainingPercent,
                        isDisabled: week.remainingPercent <= 0,
                        resetText: week.resetAt.map(Self.shortReset),
                        window: "weekly"
                    ))
                }
                items.append(PluginWidgetQuotaVendorItem(
                    id: "codex-\(codex.id.uuidString)",
                    vendorKey: "codex",
                    vendorTitle: "OpenAI",
                    accountTitle: CodexCredentialIdentity.clean(codex.email) ?? codex.title,
                    isActive: codex.id == CodexAccountViewModel.shared.activeAccountID,
                    rings: rings,
                    badgeText: codex.planType,
                    balanceText: nil
                ))
            }

            if let gemini = GeminiAccountViewModel.shared.activeProfile ?? GeminiAccountViewModel.shared.profiles.first {
                let buckets = gemini.status?.antigravityBuckets ?? []
                let rings = buckets.prefix(4).map { bucket in
                    PluginWidgetQuotaRingItem(
                        id: "gemini-\(bucket.id)",
                        label: bucket.groupName,
                        percent: bucket.remainingPercent,
                        isDisabled: bucket.isDisabled,
                        resetText: bucket.resetAt.map(Self.shortReset),
                        window: bucket.window
                    )
                }
                items.append(PluginWidgetQuotaVendorItem(
                    id: "gemini-\(gemini.id.uuidString)",
                    vendorKey: "gemini",
                    vendorTitle: "Google",
                    accountTitle: gemini.email.isEmpty ? gemini.primaryDisplayTitle : gemini.email,
                    isActive: gemini.id == GeminiAccountViewModel.shared.activeAccountID,
                    rings: rings,
                    badgeText: gemini.tierBadgeText,
                    balanceText: nil
                ))
            }

            if let ds = DeepSeekAccountViewModel.shared.profiles.first {
                let balance = ds.status?.balanceInfos.first.map { "\($0.totalBalance) \($0.currency)" }
                items.append(PluginWidgetQuotaVendorItem(
                    id: "deepseek-\(ds.id.uuidString)",
                    vendorKey: "deepseek",
                    vendorTitle: "DeepSeek",
                    accountTitle: ds.title,
                    isActive: true,
                    rings: [],
                    badgeText: ds.status?.isAvailable == true ? "可用" : nil,
                    balanceText: balance
                ))
            }

            let snapshot = PluginWidgetQuotaSnapshot(items: items, updatedAt: Date())
            PluginAppGroupStore.writeJSON(snapshot, fileName: "widget_quota_snapshot.json", reloadWidgets: true)
        }
    }

    private static func shortReset(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = Calendar.current.isDateInToday(date) ? "HH:mm" : "MM/dd HH:mm"
        return formatter.string(from: date)
    }

    static func publishAIQuota(_ snapshots: Any? = nil) {
        shared.publishQuotas()
    }

    static func publishAll() {
        shared.publishQuotas()
    }
}

// MARK: - PrivateDataRepository SQLite Shim

final class PrivateDataRepository: @unchecked Sendable {
    static let shared = PrivateDataRepository()
    private let database: PluginSQLiteDatabase

    init(database: PluginSQLiteDatabase = PluginSQLiteDatabase(
        databaseURL: AppStoragePaths.oneBoardDatabaseURL(),
        queueLabel: "com.oneboard.plugin.ai-hub.private-data"
    )) {
        self.database = database
    }

    private func ensureSchema(_ db: OpaquePointer) throws {
        try database.execute(db, sql: """
            CREATE TABLE IF NOT EXISTS private_records (
                namespace TEXT NOT NULL,
                record_id TEXT NOT NULL,
                payload BLOB NOT NULL,
                updated_at DOUBLE NOT NULL,
                PRIMARY KEY (namespace, record_id)
            );
            CREATE TABLE IF NOT EXISTS application_state (
                key TEXT PRIMARY KEY,
                value BLOB NOT NULL,
                updated_at DOUBLE NOT NULL
            );
            """)
    }

    func save(_ payload: Data, namespace: String, recordID: String) throws {
        try database.performSync({ db in
            let sql = """
                INSERT INTO private_records (namespace, record_id, payload, updated_at)
                VALUES (?, ?, ?, ?)
                ON CONFLICT(namespace, record_id) DO UPDATE SET
                    payload = excluded.payload,
                    updated_at = excluded.updated_at
                """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
                throw NSError(domain: "PrivateDataRepository", code: 1)
            }
            defer { sqlite3_finalize(stmt) }
            PluginSQLiteDatabase.bindText(stmt, index: 1, value: namespace)
            PluginSQLiteDatabase.bindText(stmt, index: 2, value: recordID)
            _ = payload.withUnsafeBytes { bytes in
                sqlite3_bind_blob(stmt, 3, bytes.baseAddress, Int32(payload.count), PLUGIN_SQLITE_TRANSIENT)
            }
            PluginSQLiteDatabase.bindDate(stmt, index: 4, value: Date())
            guard sqlite3_step(stmt) == SQLITE_DONE else {
                throw NSError(domain: "PrivateDataRepository", code: Int(sqlite3_errcode(db)))
            }
        }, setup: ensureSchema)
        if namespace != "ai_quota" {
            NotificationCenter.default.post(name: .oneBoardPrivateConfigurationDidChange, object: nil)
        }
    }

    func load(namespace: String, recordID: String) throws -> Data? {
        try database.performSync({ db in
            let sql = "SELECT payload FROM private_records WHERE namespace = ? AND record_id = ?"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
                throw NSError(domain: "PrivateDataRepository", code: 2)
            }
            defer { sqlite3_finalize(stmt) }
            PluginSQLiteDatabase.bindText(stmt, index: 1, value: namespace)
            PluginSQLiteDatabase.bindText(stmt, index: 2, value: recordID)
            guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
            let count = Int(sqlite3_column_bytes(stmt, 0))
            guard let ptr = sqlite3_column_blob(stmt, 0), count > 0 else { return Data() }
            return Data(bytes: ptr, count: count)
        }, setup: ensureSchema)
    }

    func contains(namespace: String, recordID: String) -> Bool {
        (try? load(namespace: namespace, recordID: recordID)) != nil
    }

    func delete(namespace: String, recordID: String) throws {
        try database.performSync({ db in
            let sql = "DELETE FROM private_records WHERE namespace = ? AND record_id = ?"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
                throw NSError(domain: "PrivateDataRepository", code: 3)
            }
            defer { sqlite3_finalize(stmt) }
            PluginSQLiteDatabase.bindText(stmt, index: 1, value: namespace)
            PluginSQLiteDatabase.bindText(stmt, index: 2, value: recordID)
            guard sqlite3_step(stmt) == SQLITE_DONE else {
                throw NSError(domain: "PrivateDataRepository", code: Int(sqlite3_errcode(db)))
            }
        }, setup: ensureSchema)
        if namespace != "ai_quota" {
            NotificationCenter.default.post(name: .oneBoardPrivateConfigurationDidChange, object: nil)
        }
    }

    func saveState(_ value: Data, key: String) throws {
        try database.performSync({ db in
            let sql = """
                INSERT INTO application_state (key, value, updated_at)
                VALUES (?, ?, ?)
                ON CONFLICT(key) DO UPDATE SET
                    value = excluded.value,
                    updated_at = excluded.updated_at
                """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
                throw NSError(domain: "PrivateDataRepository", code: 4)
            }
            defer { sqlite3_finalize(stmt) }
            PluginSQLiteDatabase.bindText(stmt, index: 1, value: key)
            _ = value.withUnsafeBytes { bytes in
                sqlite3_bind_blob(stmt, 2, bytes.baseAddress, Int32(value.count), PLUGIN_SQLITE_TRANSIENT)
            }
            PluginSQLiteDatabase.bindDate(stmt, index: 3, value: Date())
            guard sqlite3_step(stmt) == SQLITE_DONE else {
                throw NSError(domain: "PrivateDataRepository", code: Int(sqlite3_errcode(db)))
            }
        }, setup: ensureSchema)
        NotificationCenter.default.post(name: .oneBoardPrivateConfigurationDidChange, object: nil)
    }

    func loadState(key: String) throws -> Data? {
        try database.performSync({ db in
            let sql = "SELECT value FROM application_state WHERE key = ?"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
                throw NSError(domain: "PrivateDataRepository", code: 5)
            }
            defer { sqlite3_finalize(stmt) }
            PluginSQLiteDatabase.bindText(stmt, index: 1, value: key)
            guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
            let count = Int(sqlite3_column_bytes(stmt, 0))
            guard let ptr = sqlite3_column_blob(stmt, 0), count > 0 else { return Data() }
            return Data(bytes: ptr, count: count)
        }, setup: ensureSchema)
    }

    func deleteState(key: String) throws {
        try database.performSync({ db in
            let sql = "DELETE FROM application_state WHERE key = ?"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
                throw NSError(domain: "PrivateDataRepository", code: 6)
            }
            defer { sqlite3_finalize(stmt) }
            PluginSQLiteDatabase.bindText(stmt, index: 1, value: key)
            guard sqlite3_step(stmt) == SQLITE_DONE else {
                throw NSError(domain: "PrivateDataRepository", code: Int(sqlite3_errcode(db)))
            }
        }, setup: ensureSchema)
        NotificationCenter.default.post(name: .oneBoardPrivateConfigurationDidChange, object: nil)
    }
}
