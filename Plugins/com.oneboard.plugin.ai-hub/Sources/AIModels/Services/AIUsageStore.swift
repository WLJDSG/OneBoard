import Foundation
import SQLite3

struct AIUsageEvent: Codable {
    var id: String
    var credentialID: String
    var timestamp: Double
    var input: Int64
    var output: Int64
    var cacheRead: Int64
    var cacheCreation: Int64
}

struct AITokenTotals: Equatable {
    var input: Int64 = 0
    var output: Int64 = 0
    var cacheRead: Int64 = 0
    var cacheCreation: Int64 = 0
    var total: Int64 { input + output + cacheRead + cacheCreation }
}

/// 输入列为非缓存输入；总量包含缓存命中，避免 OpenAI input 重复累计。
final class AIUsageStore: @unchecked Sendable {
    static let shared = AIUsageStore()
    private let database: PluginSQLiteDatabase

    init(database: PluginSQLiteDatabase = PluginSQLiteDatabase(
        databaseURL: AppStoragePaths.oneBoardDatabaseURL(),
        queueLabel: "com.oneboard.plugin.ai-hub.usage"
    )) {
        self.database = database
    }

    private func ensureSchema(_ db: OpaquePointer) throws {
        try database.execute(db, sql: """
            CREATE TABLE IF NOT EXISTS ai_usage_events (
                id TEXT PRIMARY KEY,
                credential_id TEXT NOT NULL,
                timestamp DOUBLE NOT NULL,
                input_tokens INTEGER NOT NULL,
                output_tokens INTEGER NOT NULL,
                cache_read INTEGER NOT NULL,
                cache_creation INTEGER NOT NULL
            );
            CREATE INDEX IF NOT EXISTS ai_usage_events_credential_time
                ON ai_usage_events(credential_id, timestamp);
            """)
    }

    func record(_ event: AIUsageEvent) throws {
        guard [event.input, event.output, event.cacheRead, event.cacheCreation].allSatisfy({ $0 >= 0 }) else { return }
        try database.performSync({ db in
            let sql = """
                INSERT OR IGNORE INTO ai_usage_events
                (id, credential_id, timestamp, input_tokens, output_tokens, cache_read, cache_creation)
                VALUES (?, ?, ?, ?, ?, ?, ?)
                """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
                throw NSError(domain: "AIUsageStore", code: 1)
            }
            defer { sqlite3_finalize(stmt) }
            PluginSQLiteDatabase.bindText(stmt, index: 1, value: event.id)
            PluginSQLiteDatabase.bindText(stmt, index: 2, value: event.credentialID)
            sqlite3_bind_double(stmt, 3, event.timestamp)
            sqlite3_bind_int64(stmt, 4, event.input)
            sqlite3_bind_int64(stmt, 5, event.output)
            sqlite3_bind_int64(stmt, 6, event.cacheRead)
            sqlite3_bind_int64(stmt, 7, event.cacheCreation)
            if sqlite3_step(stmt) != SQLITE_DONE {
                throw NSError(domain: "AIUsageStore", code: Int(sqlite3_errcode(db)))
            }
        }, setup: ensureSchema)
    }

    func today(credentialID: String, now: Date = Date(), calendar: Calendar = .current) throws -> Int64 {
        try totals(credentialID: credentialID, day: now, calendar: calendar).total
    }

    func totals(credentialID: String, day: Date? = nil, calendar: Calendar = .current) throws -> AITokenTotals {
        try database.performSync({ db in
            var sql = """
                SELECT COALESCE(SUM(input_tokens), 0), COALESCE(SUM(output_tokens), 0),
                       COALESCE(SUM(cache_read), 0), COALESCE(SUM(cache_creation), 0)
                FROM ai_usage_events WHERE credential_id = ?
                """
            if day != nil {
                sql += " AND timestamp >= ? AND timestamp < ?"
            }
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
                throw NSError(domain: "AIUsageStore", code: 2)
            }
            defer { sqlite3_finalize(stmt) }
            PluginSQLiteDatabase.bindText(stmt, index: 1, value: credentialID)
            if let day {
                let start = calendar.startOfDay(for: day)
                let end = calendar.date(byAdding: .day, value: 1, to: start)!
                sqlite3_bind_double(stmt, 2, start.timeIntervalSince1970)
                sqlite3_bind_double(stmt, 3, end.timeIntervalSince1970)
            }
            guard sqlite3_step(stmt) == SQLITE_ROW else {
                return AITokenTotals()
            }
            return AITokenTotals(
                input: sqlite3_column_int64(stmt, 0),
                output: sqlite3_column_int64(stmt, 1),
                cacheRead: sqlite3_column_int64(stmt, 2),
                cacheCreation: sqlite3_column_int64(stmt, 3)
            )
        }, setup: ensureSchema)
    }
}
