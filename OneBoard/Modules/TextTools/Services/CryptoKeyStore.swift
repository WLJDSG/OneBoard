import OneBoardCore
import OneBoardPersistence
import Foundation
import GRDB

/// 本机生成的密钥记录；独立于手动输入与草稿，不进入配置同步快照。
struct SavedCryptoKey: Codable, Identifiable, FetchableRecord, PersistableRecord, Equatable {
    static let databaseTableName = "crypto_keys"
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

public struct CryptoKeyStore {
    var queueProvider: () throws -> any DatabaseWriter = { try DatabaseManager.shared.queue }

    static let retentionKey = "cryptoKeyHistoryLimit"
    static let defaultLimit = 100
    static let limits = [0, 50, 100, 200, 500]

    static func retentionLimit(defaults: UserDefaults = .standard) -> Int {
        guard defaults.object(forKey: retentionKey) != nil else { return defaultLimit }
        let value = defaults.integer(forKey: retentionKey)
        return limits.contains(value) ? value : defaultLimit
    }

    public static func migrate(_ db: Database) throws {
        try db.create(table: SavedCryptoKey.databaseTableName) { t in
            t.column("id", .text).primaryKey()
            t.column("name", .text).notNull()
            t.column("algorithm", .text).notNull()
            t.column("publicKey", .text).notNull()
            t.column("privateKey", .text).notNull()
            t.column("createdAt", .datetime).notNull()
        }
    }

    func all() async throws -> [SavedCryptoKey] {
        try await queueProvider().read { db in
            try SavedCryptoKey.order(Column("createdAt").desc).fetchAll(db)
        }
    }

    func save(_ record: SavedCryptoKey, limit: Int = defaultLimit) async throws {
        guard limit > 0 else { return }
        var value = record
        value.name = value.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.name.isEmpty, value.name.count <= 80,
              !value.privateKey.isEmpty else {
            throw TextToolError(message: "请填写 1–80 字的名称，并保留完整密钥")
        }
        let saved = value
        try await queueProvider().write { db in
            if let existing = try SavedCryptoKey.fetchOne(db, key: saved.id) {
                // 同一生成结果重复保存只改名称，不替换原有密钥或创建时间。
                guard existing.publicKey == saved.publicKey, existing.privateKey == saved.privateKey,
                      existing.algorithm == saved.algorithm else {
                    throw TextToolError(message: "记录标识冲突，原有密钥未被覆盖")
                }
                try db.execute(sql: "UPDATE crypto_keys SET name = ? WHERE id = ?", arguments: [saved.name, saved.id])
            } else {
                try saved.insert(db)
                try Self.prune(db, limit: limit)
            }
        }
    }

    func applyLimit(_ limit: Int) async throws {
        // 关闭自动记录时保留已有记录，用户仍可查看或逐条删除。
        guard limit > 0 else { return }
        try await queueProvider().write { db in try Self.prune(db, limit: limit) }
    }

    private static func prune(_ db: Database, limit: Int) throws {
        try db.execute(sql: "DELETE FROM crypto_keys WHERE id IN (SELECT id FROM crypto_keys ORDER BY createdAt DESC, rowid DESC LIMIT -1 OFFSET ?)", arguments: [max(1, min(500, limit))])
    }

    func delete(_ id: String) async throws {
        _ = try await queueProvider().write { db in try SavedCryptoKey.deleteOne(db, key: id) }
    }
}
