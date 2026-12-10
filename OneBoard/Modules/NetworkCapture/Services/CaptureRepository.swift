import OneBoardCore
import OneBoardPersistence
import Foundation
import GRDB

public struct CaptureRepository {
    var queueProvider: () throws -> any DatabaseWriter = { try DatabaseManager.shared.queue }
    public static func migrate(_ db: Database) throws {
        try db.execute(sql: "CREATE TABLE capture_sessions (id TEXT PRIMARY KEY, name TEXT NOT NULL, createdAt DOUBLE NOT NULL)")
        try db.execute(sql: "CREATE TABLE capture_flows (id TEXT PRIMARY KEY, sessionID TEXT NOT NULL, timestamp DOUBLE NOT NULL, payload BLOB NOT NULL)")
        try db.execute(sql: "CREATE INDEX capture_flows_session ON capture_flows(sessionID, timestamp)")
        // Favorites own the complete snapshot; no foreign key to ephemeral flows.
        try db.execute(sql: "CREATE TABLE capture_favorites (id TEXT PRIMARY KEY, timestamp DOUBLE NOT NULL, payload BLOB NOT NULL)")
        try db.execute(sql: "CREATE TABLE capture_streams (sessionID TEXT NOT NULL, id TEXT NOT NULL, payload BLOB NOT NULL, PRIMARY KEY(sessionID, id))")
        try db.execute(sql: "CREATE TABLE capture_rules (id TEXT PRIMARY KEY, position INTEGER NOT NULL, payload BLOB NOT NULL)")
    }
    private static func checkQuota(_ db: Database) throws {
        let bytes = try Int.fetchOne(db, sql: "SELECT (SELECT COALESCE(SUM(length(payload)),0) FROM capture_flows) + (SELECT COALESCE(SUM(length(payload)),0) FROM capture_favorites) + (SELECT COALESCE(SUM(length(payload)),0) FROM capture_streams)") ?? 0
        let favorites = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM capture_favorites") ?? 0
        guard bytes <= 512 * 1024 * 1024, favorites <= 1000 else { throw CaptureFailure(message: "本地抓包资料达到 512 MB 或 1000 条收藏上限；请导出并删除不需要的资料") }
    }
    func saveSession(_ session: CaptureSession) async throws {
        try await queueProvider().write { db in
            let existing = try String.fetchOne(db, sql: "SELECT id FROM capture_sessions WHERE id=?", arguments: [session.id])
            if existing == nil, try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM capture_sessions") ?? 0 >= 100 { throw CaptureFailure(message: "已保存 100 个会话，请先删除不需要的历史会话") }
            try db.execute(sql: "INSERT INTO capture_sessions VALUES (?, ?, ?) ON CONFLICT(id) DO UPDATE SET name=excluded.name", arguments: [session.id, session.name, session.createdAt])
        }
    }
    func sessions() async throws -> [CaptureSession] {
        try await queueProvider().read { db in
            try Row.fetchAll(db, sql: "SELECT * FROM capture_sessions ORDER BY createdAt DESC LIMIT 100").map {
                CaptureSession(id: $0["id"], name: $0["name"], createdAt: $0["createdAt"])
            }
        }
    }
    func save(_ flows: [CaptureFlow]) async throws {
        let encoded = try flows.map { ($0, try JSONEncoder().encode($0)) }
        try await queueProvider().write { db in
            for (flow, bytes) in encoded {
                try db.execute(sql: "INSERT OR REPLACE INTO capture_flows VALUES (?, ?, ?, ?)", arguments: [flow.id, flow.sessionID, flow.timestamp, bytes])
            }
            try Self.checkQuota(db)
        }
    }
    func flows(session: String) async throws -> [CaptureFlow] {
        try await queueProvider().read { db in
            try Data.fetchAll(db, sql: "SELECT payload FROM capture_flows WHERE sessionID=? ORDER BY timestamp LIMIT 1000", arguments: [session]).map { try JSONDecoder().decode(CaptureFlow.self, from: $0) }
        }
    }
    func favorites() async throws -> [CaptureFlow] {
        try await queueProvider().read { db in
            try Data.fetchAll(db, sql: "SELECT payload FROM capture_favorites ORDER BY timestamp DESC LIMIT 1000").map { try JSONDecoder().decode(CaptureFlow.self, from: $0) }
        }
    }
    func favorite(_ flow: CaptureFlow, enabled: Bool) async throws {
        let bytes = try JSONEncoder().encode(flow)
        try await queueProvider().write { db in
            if enabled { try db.execute(sql: "INSERT OR REPLACE INTO capture_favorites VALUES (?, ?, ?)", arguments: [flow.id, flow.timestamp, bytes]) }
            else { try db.execute(sql: "DELETE FROM capture_favorites WHERE id=?", arguments: [flow.id]) }
            try Self.checkQuota(db)
        }
    }
    func deleteSession(_ id: String) async throws {
        try await queueProvider().write { db in
            try db.execute(sql: "DELETE FROM capture_flows WHERE sessionID=?", arguments: [id])
            try db.execute(sql: "DELETE FROM capture_sessions WHERE id=?", arguments: [id])
            try db.execute(sql: "DELETE FROM capture_streams WHERE sessionID=?", arguments: [id])
        }
    }
    func saveStreams(_ streams: [String: [String]], session: String) async throws {
        let encoded = try streams.map { ($0.key, try JSONEncoder().encode($0.value)) }
        try await queueProvider().write { db in
            for (id, data) in encoded { try db.execute(sql: "INSERT OR REPLACE INTO capture_streams VALUES (?, ?, ?)", arguments: [session, id, data]) }
            try Self.checkQuota(db)
        }
    }
    func streams(session: String) async throws -> [String: [String]] {
        try await queueProvider().read { db in
            let rows = try Row.fetchAll(db, sql: "SELECT id,payload FROM capture_streams WHERE sessionID=?", arguments: [session])
            return try Dictionary(uniqueKeysWithValues: rows.map { row in (row["id"] as String, try JSONDecoder().decode([String].self, from: row["payload"] as Data)) })
        }
    }
    func rules() async throws -> [CaptureRule] {
        try await queueProvider().read { db in
            try Data.fetchAll(db, sql: "SELECT payload FROM capture_rules ORDER BY position").map { try JSONDecoder().decode(CaptureRule.self, from: $0) }
        }
    }
    func saveRules(_ rules: [CaptureRule]) async throws {
        let encoded = try rules.enumerated().map { ($0.offset, $0.element.id, try JSONEncoder().encode($0.element)) }
        try await queueProvider().write { db in
            try db.execute(sql: "DELETE FROM capture_rules")
            for (position, id, data) in encoded { try db.execute(sql: "INSERT INTO capture_rules VALUES (?, ?, ?)", arguments: [id, position, data]) }
        }
    }
}
