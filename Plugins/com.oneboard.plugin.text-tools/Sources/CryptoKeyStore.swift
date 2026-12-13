import Foundation
import SQLite3

/// 本机生成的密钥记录；独立于手动输入与草稿，不进入配置同步快照。
struct SavedCryptoKey: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var algorithm: String
    var publicKey: String = ""
    var privateKey: String
    var createdAt = Date()

    var summary: String {
        guard publicKey.isEmpty, let data = Data(base64Encoded: privateKey) else { return algorithm }
        return algorithm + " · " + String(data.count * 8) + " bit"
    }
}

struct CryptoKeyStore: @unchecked Sendable {
    private let db: PluginSQLiteDatabase

    init(databaseURL: URL? = nil) {
        self.db = PluginSQLiteDatabase(databaseURL: databaseURL, queueLabel: "com.oneboard.plugin.text-tools.sqlite")
    }

    static let retentionKey = "cryptoKeyHistoryLimit"
    static let defaultLimit = 100
    static let limits = [0, 50, 100, 200, 500]

    static func retentionLimit(defaults: UserDefaults = .standard) -> Int {
        guard defaults.object(forKey: retentionKey) != nil else { return defaultLimit }
        let value = defaults.integer(forKey: retentionKey)
        return limits.contains(value) ? value : defaultLimit
    }

    private static let setupSchema: @Sendable (OpaquePointer) throws -> Void = { handle in
        let ddl = """
        CREATE TABLE IF NOT EXISTS crypto_keys (
            id TEXT PRIMARY KEY,
            name TEXT NOT NULL,
            algorithm TEXT NOT NULL,
            publicKey TEXT NOT NULL,
            privateKey TEXT NOT NULL,
            createdAt DATETIME NOT NULL
        );
        """
        var errMsg: UnsafeMutablePointer<CChar>?
        if sqlite3_exec(handle, ddl, nil, nil, &errMsg) != SQLITE_OK {
            let msg = errMsg.map { String(cString: $0) } ?? "SQLite schema init error"
            sqlite3_free(errMsg)
            throw NSError(domain: "CryptoKeyStore", code: -1, userInfo: [NSLocalizedDescriptionKey: msg])
        }
    }

    func all() async throws -> [SavedCryptoKey] {
        try await db.perform(setup: Self.setupSchema) { handle in
            let sql = "SELECT id, name, algorithm, publicKey, privateKey, createdAt FROM crypto_keys ORDER BY createdAt DESC"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return [] }
            defer { sqlite3_finalize(stmt) }
            var result: [SavedCryptoKey] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                result.append(SavedCryptoKey(
                    id: PluginSQLiteDatabase.columnText(stmt, index: 0) ?? "",
                    name: PluginSQLiteDatabase.columnText(stmt, index: 1) ?? "",
                    algorithm: PluginSQLiteDatabase.columnText(stmt, index: 2) ?? "",
                    publicKey: PluginSQLiteDatabase.columnText(stmt, index: 3) ?? "",
                    privateKey: PluginSQLiteDatabase.columnText(stmt, index: 4) ?? "",
                    createdAt: PluginSQLiteDatabase.decodeDate(stmt: stmt, index: 5) ?? Date()
                ))
            }
            return result
        }
    }

    func save(_ record: SavedCryptoKey, limit: Int = defaultLimit) async throws {
        guard limit > 0 else { return }
        var value = record
        value.name = value.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.name.isEmpty, value.name.count <= 80, !value.privateKey.isEmpty else {
            throw TextToolError(message: "请填写 1–80 字的名称，并保留完整密钥")
        }
        let saved = value
        try await db.perform(setup: Self.setupSchema) { handle in
            var checkStmt: OpaquePointer?
            if sqlite3_prepare_v2(handle, "SELECT algorithm, publicKey, privateKey FROM crypto_keys WHERE id = ? LIMIT 1", -1, &checkStmt, nil) == SQLITE_OK, let checkStmt {
                defer { sqlite3_finalize(checkStmt) }
                PluginSQLiteDatabase.bindText(checkStmt, index: 1, value: saved.id)
                if sqlite3_step(checkStmt) == SQLITE_ROW {
                    let alg = PluginSQLiteDatabase.columnText(checkStmt, index: 0) ?? ""
                    let pub = PluginSQLiteDatabase.columnText(checkStmt, index: 1) ?? ""
                    let priv = PluginSQLiteDatabase.columnText(checkStmt, index: 2) ?? ""
                    guard pub == saved.publicKey, priv == saved.privateKey, alg == saved.algorithm else {
                        throw TextToolError(message: "记录标识冲突，原有密钥未被覆盖")
                    }
                    var updStmt: OpaquePointer?
                    if sqlite3_prepare_v2(handle, "UPDATE crypto_keys SET name = ? WHERE id = ?", -1, &updStmt, nil) == SQLITE_OK, let updStmt {
                        defer { sqlite3_finalize(updStmt) }
                        PluginSQLiteDatabase.bindText(updStmt, index: 1, value: saved.name)
                        PluginSQLiteDatabase.bindText(updStmt, index: 2, value: saved.id)
                        _ = sqlite3_step(updStmt)
                    }
                    return
                }
            }
            var insStmt: OpaquePointer?
            let sql = "INSERT INTO crypto_keys (id, name, algorithm, publicKey, privateKey, createdAt) VALUES (?, ?, ?, ?, ?, ?)"
            guard sqlite3_prepare_v2(handle, sql, -1, &insStmt, nil) == SQLITE_OK, let insStmt else {
                throw NSError(domain: "CryptoKeyStore", code: -1, userInfo: [NSLocalizedDescriptionKey: String(cString: sqlite3_errmsg(handle))])
            }
            defer { sqlite3_finalize(insStmt) }
            PluginSQLiteDatabase.bindText(insStmt, index: 1, value: saved.id)
            PluginSQLiteDatabase.bindText(insStmt, index: 2, value: saved.name)
            PluginSQLiteDatabase.bindText(insStmt, index: 3, value: saved.algorithm)
            PluginSQLiteDatabase.bindText(insStmt, index: 4, value: saved.publicKey)
            PluginSQLiteDatabase.bindText(insStmt, index: 5, value: saved.privateKey)
            PluginSQLiteDatabase.bindDate(insStmt, index: 6, value: saved.createdAt)
            _ = sqlite3_step(insStmt)
            Self.prune(handle, limit: limit)
        }
    }

    func applyLimit(_ limit: Int) async throws {
        guard limit > 0 else { return }
        try await db.perform(setup: Self.setupSchema) { handle in
            Self.prune(handle, limit: limit)
        }
    }

    private static func prune(_ handle: OpaquePointer, limit: Int) {
        var stmt: OpaquePointer?
        let sql = "DELETE FROM crypto_keys WHERE id IN (SELECT id FROM crypto_keys ORDER BY createdAt DESC, rowid DESC LIMIT -1 OFFSET ?)"
        if sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK, let stmt {
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_int(stmt, 1, Int32(max(1, min(500, limit))))
            _ = sqlite3_step(stmt)
        }
    }

    func delete(_ id: String) async throws {
        try await db.perform(setup: Self.setupSchema) { handle in
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(handle, "DELETE FROM crypto_keys WHERE id = ?", -1, &stmt, nil) == SQLITE_OK, let stmt {
                defer { sqlite3_finalize(stmt) }
                PluginSQLiteDatabase.bindText(stmt, index: 1, value: id)
                _ = sqlite3_step(stmt)
            }
        }
    }
}
