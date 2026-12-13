import Foundation
import SQLite3

private let SQLITE_TRANSIENT_BRIDGE = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// 抓包数据 SQLite 仓储（使用 macOS 内置 libsqlite3，零第三方依赖；与原 OneBoard 表结构完全兼容）。
public final class CaptureRepository: @unchecked Sendable {
    private let dbURL: URL
    private let queue = DispatchQueue(label: "com.oneboard.plugin.network-capture.sqlite")
    private var db: OpaquePointer?

    public init(databaseURL: URL? = nil) {
        if let databaseURL {
            self.dbURL = databaseURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSTemporaryDirectory())
            self.dbURL = appSupport.appendingPathComponent("OneBoard/oneboard.db")
        }
    }

    deinit {
        if let db { sqlite3_close(db) }
    }

    private func openIfNeeded() throws -> OpaquePointer {
        if let db { return db }
        try FileManager.default.createDirectory(at: dbURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        var handle: OpaquePointer?
        let rc = sqlite3_open_v2(dbURL.path, &handle, SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX, nil)
        guard rc == SQLITE_OK, let handle else {
            let msg = handle.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "SQLite open failed"
            if let handle { sqlite3_close(handle) }
            throw CaptureFailure(message: msg)
        }
        sqlite3_busy_timeout(handle, 5000)
        try execute(handle, sql: "PRAGMA journal_mode = WAL;")
        try execute(handle, sql: "CREATE TABLE IF NOT EXISTS capture_sessions (id TEXT PRIMARY KEY, name TEXT NOT NULL, createdAt DOUBLE NOT NULL);")
        try execute(handle, sql: "CREATE TABLE IF NOT EXISTS capture_flows (id TEXT PRIMARY KEY, sessionID TEXT NOT NULL, timestamp DOUBLE NOT NULL, payload BLOB NOT NULL);")
        try execute(handle, sql: "CREATE INDEX IF NOT EXISTS capture_flows_session ON capture_flows(sessionID, timestamp);")
        try execute(handle, sql: "CREATE TABLE IF NOT EXISTS capture_favorites (id TEXT PRIMARY KEY, timestamp DOUBLE NOT NULL, payload BLOB NOT NULL);")
        try execute(handle, sql: "CREATE TABLE IF NOT EXISTS capture_streams (sessionID TEXT NOT NULL, id TEXT NOT NULL, payload BLOB NOT NULL, PRIMARY KEY(sessionID, id));")
        try execute(handle, sql: "CREATE TABLE IF NOT EXISTS capture_rules (id TEXT PRIMARY KEY, position INTEGER NOT NULL, payload BLOB NOT NULL);")
        self.db = handle
        return handle
    }

    private func execute(_ db: OpaquePointer, sql: String) throws {
        var errMsg: UnsafeMutablePointer<CChar>?
        if sqlite3_exec(db, sql, nil, nil, &errMsg) != SQLITE_OK {
            let msg = errMsg.map { String(cString: $0) } ?? "SQLite exec error"
            sqlite3_free(errMsg)
            throw CaptureFailure(message: msg)
        }
    }

    private func scalarInt(_ db: OpaquePointer, sql: String) throws -> Int {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw CaptureFailure(message: String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(stmt) }
        return sqlite3_step(stmt) == SQLITE_ROW ? Int(sqlite3_column_int64(stmt, 0)) : 0
    }

    private func checkQuota(_ db: OpaquePointer) throws {
        let bytes = try scalarInt(
            db,
            sql: "SELECT (SELECT COALESCE(SUM(length(payload)),0) FROM capture_flows) + (SELECT COALESCE(SUM(length(payload)),0) FROM capture_favorites) + (SELECT COALESCE(SUM(length(payload)),0) FROM capture_streams)"
        )
        let favorites = try scalarInt(db, sql: "SELECT COUNT(*) FROM capture_favorites")
        guard bytes <= 512 * 1024 * 1024, favorites <= 1000 else {
            throw CaptureFailure(message: "本地抓包资料达到 512 MB 或 1000 条收藏上限；请导出并删除不需要的资料")
        }
    }

    private func runOnQueue<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                do {
                    continuation.resume(returning: try work())
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    func saveSession(_ session: CaptureSession) async throws {
        try await runOnQueue {
            let db = try self.openIfNeeded()
            var exists = false
            var checkStmt: OpaquePointer?
            if sqlite3_prepare_v2(db, "SELECT 1 FROM capture_sessions WHERE id=?", -1, &checkStmt, nil) == SQLITE_OK, let checkStmt {
                defer { sqlite3_finalize(checkStmt) }
                sqlite3_bind_text(checkStmt, 1, session.id, -1, SQLITE_TRANSIENT_BRIDGE)
                exists = sqlite3_step(checkStmt) == SQLITE_ROW
            }
            if !exists, try self.scalarInt(db, sql: "SELECT COUNT(*) FROM capture_sessions") >= 100 {
                throw CaptureFailure(message: "已保存 100 个会话，请先删除不需要的历史会话")
            }
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, "INSERT INTO capture_sessions VALUES (?, ?, ?) ON CONFLICT(id) DO UPDATE SET name=excluded.name", -1, &stmt, nil) == SQLITE_OK, let stmt else {
                throw CaptureFailure(message: String(cString: sqlite3_errmsg(db)))
            }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_text(stmt, 1, session.id, -1, SQLITE_TRANSIENT_BRIDGE)
            sqlite3_bind_text(stmt, 2, session.name, -1, SQLITE_TRANSIENT_BRIDGE)
            sqlite3_bind_double(stmt, 3, session.createdAt)
            guard sqlite3_step(stmt) == SQLITE_DONE else {
                throw CaptureFailure(message: String(cString: sqlite3_errmsg(db)))
            }
        }
    }

    func sessions() async throws -> [CaptureSession] {
        try await runOnQueue {
            let db = try self.openIfNeeded()
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, "SELECT id, name, createdAt FROM capture_sessions ORDER BY createdAt DESC LIMIT 100", -1, &stmt, nil) == SQLITE_OK, let stmt else {
                throw CaptureFailure(message: String(cString: sqlite3_errmsg(db)))
            }
            defer { sqlite3_finalize(stmt) }
            var result: [CaptureSession] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                let id = sqlite3_column_text(stmt, 0).map { String(cString: $0) } ?? ""
                let name = sqlite3_column_text(stmt, 1).map { String(cString: $0) } ?? ""
                let createdAt = sqlite3_column_double(stmt, 2)
                result.append(CaptureSession(id: id, name: name, createdAt: createdAt))
            }
            return result
        }
    }

    func save(_ flows: [CaptureFlow]) async throws {
        let encoded = try flows.map { ($0.id, $0.sessionID, $0.timestamp, try JSONEncoder().encode($0)) }
        try await runOnQueue {
            let db = try self.openIfNeeded()
            try self.execute(db, sql: "BEGIN IMMEDIATE TRANSACTION;")
            do {
                var stmt: OpaquePointer?
                guard sqlite3_prepare_v2(db, "INSERT OR REPLACE INTO capture_flows VALUES (?, ?, ?, ?)", -1, &stmt, nil) == SQLITE_OK, let stmt else {
                    throw CaptureFailure(message: String(cString: sqlite3_errmsg(db)))
                }
                defer { sqlite3_finalize(stmt) }
                for (id, sessionID, timestamp, bytes) in encoded {
                    sqlite3_reset(stmt)
                    sqlite3_bind_text(stmt, 1, id, -1, SQLITE_TRANSIENT_BRIDGE)
                    sqlite3_bind_text(stmt, 2, sessionID, -1, SQLITE_TRANSIENT_BRIDGE)
                    sqlite3_bind_double(stmt, 3, timestamp)
                    bytes.withUnsafeBytes { ptr in
                        _ = sqlite3_bind_blob(stmt, 4, ptr.baseAddress, Int32(bytes.count), SQLITE_TRANSIENT_BRIDGE)
                    }
                    guard sqlite3_step(stmt) == SQLITE_DONE else {
                        throw CaptureFailure(message: String(cString: sqlite3_errmsg(db)))
                    }
                }
                try self.checkQuota(db)
                try self.execute(db, sql: "COMMIT;")
            } catch {
                try? self.execute(db, sql: "ROLLBACK;")
                throw error
            }
        }
    }

    func flows(session: String) async throws -> [CaptureFlow] {
        try await runOnQueue {
            let db = try self.openIfNeeded()
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, "SELECT payload FROM capture_flows WHERE sessionID=? ORDER BY timestamp LIMIT 1000", -1, &stmt, nil) == SQLITE_OK, let stmt else {
                throw CaptureFailure(message: String(cString: sqlite3_errmsg(db)))
            }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_text(stmt, 1, session, -1, SQLITE_TRANSIENT_BRIDGE)
            var result: [CaptureFlow] = []
            let decoder = JSONDecoder()
            while sqlite3_step(stmt) == SQLITE_ROW {
                if let ptr = sqlite3_column_blob(stmt, 0) {
                    let data = Data(bytes: ptr, count: Int(sqlite3_column_bytes(stmt, 0)))
                    result.append(try decoder.decode(CaptureFlow.self, from: data))
                }
            }
            return result
        }
    }

    func favorites() async throws -> [CaptureFlow] {
        try await runOnQueue {
            let db = try self.openIfNeeded()
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, "SELECT payload FROM capture_favorites ORDER BY timestamp DESC LIMIT 1000", -1, &stmt, nil) == SQLITE_OK, let stmt else {
                throw CaptureFailure(message: String(cString: sqlite3_errmsg(db)))
            }
            defer { sqlite3_finalize(stmt) }
            var result: [CaptureFlow] = []
            let decoder = JSONDecoder()
            while sqlite3_step(stmt) == SQLITE_ROW {
                if let ptr = sqlite3_column_blob(stmt, 0) {
                    let data = Data(bytes: ptr, count: Int(sqlite3_column_bytes(stmt, 0)))
                    result.append(try decoder.decode(CaptureFlow.self, from: data))
                }
            }
            return result
        }
    }

    func favorite(_ flow: CaptureFlow, enabled: Bool) async throws {
        let bytes = try JSONEncoder().encode(flow)
        let id = flow.id
        let timestamp = flow.timestamp
        try await runOnQueue {
            let db = try self.openIfNeeded()
            var stmt: OpaquePointer?
            if enabled {
                guard sqlite3_prepare_v2(db, "INSERT OR REPLACE INTO capture_favorites VALUES (?, ?, ?)", -1, &stmt, nil) == SQLITE_OK, let stmt else {
                    throw CaptureFailure(message: String(cString: sqlite3_errmsg(db)))
                }
                defer { sqlite3_finalize(stmt) }
                sqlite3_bind_text(stmt, 1, id, -1, SQLITE_TRANSIENT_BRIDGE)
                sqlite3_bind_double(stmt, 2, timestamp)
                bytes.withUnsafeBytes { ptr in
                    _ = sqlite3_bind_blob(stmt, 3, ptr.baseAddress, Int32(bytes.count), SQLITE_TRANSIENT_BRIDGE)
                }
                guard sqlite3_step(stmt) == SQLITE_DONE else {
                    throw CaptureFailure(message: String(cString: sqlite3_errmsg(db)))
                }
            } else {
                guard sqlite3_prepare_v2(db, "DELETE FROM capture_favorites WHERE id=?", -1, &stmt, nil) == SQLITE_OK, let stmt else {
                    throw CaptureFailure(message: String(cString: sqlite3_errmsg(db)))
                }
                defer { sqlite3_finalize(stmt) }
                sqlite3_bind_text(stmt, 1, id, -1, SQLITE_TRANSIENT_BRIDGE)
                guard sqlite3_step(stmt) == SQLITE_DONE else {
                    throw CaptureFailure(message: String(cString: sqlite3_errmsg(db)))
                }
            }
            try self.checkQuota(db)
        }
    }

    func deleteSession(_ id: String) async throws {
        try await runOnQueue {
            let db = try self.openIfNeeded()
            for sql in [
                "DELETE FROM capture_flows WHERE sessionID=?",
                "DELETE FROM capture_sessions WHERE id=?",
                "DELETE FROM capture_streams WHERE sessionID=?",
            ] {
                var stmt: OpaquePointer?
                guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
                    throw CaptureFailure(message: String(cString: sqlite3_errmsg(db)))
                }
                defer { sqlite3_finalize(stmt) }
                sqlite3_bind_text(stmt, 1, id, -1, SQLITE_TRANSIENT_BRIDGE)
                guard sqlite3_step(stmt) == SQLITE_DONE else {
                    throw CaptureFailure(message: String(cString: sqlite3_errmsg(db)))
                }
            }
        }
    }

    func saveStreams(_ streams: [String: [String]], session: String) async throws {
        let encoded = try streams.map { ($0.key, try JSONEncoder().encode($0.value)) }
        try await runOnQueue {
            let db = try self.openIfNeeded()
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, "INSERT OR REPLACE INTO capture_streams VALUES (?, ?, ?)", -1, &stmt, nil) == SQLITE_OK, let stmt else {
                throw CaptureFailure(message: String(cString: sqlite3_errmsg(db)))
            }
            defer { sqlite3_finalize(stmt) }
            for (id, data) in encoded {
                sqlite3_reset(stmt)
                sqlite3_bind_text(stmt, 1, session, -1, SQLITE_TRANSIENT_BRIDGE)
                sqlite3_bind_text(stmt, 2, id, -1, SQLITE_TRANSIENT_BRIDGE)
                data.withUnsafeBytes { ptr in
                    _ = sqlite3_bind_blob(stmt, 3, ptr.baseAddress, Int32(data.count), SQLITE_TRANSIENT_BRIDGE)
                }
                guard sqlite3_step(stmt) == SQLITE_DONE else {
                    throw CaptureFailure(message: String(cString: sqlite3_errmsg(db)))
                }
            }
            try self.checkQuota(db)
        }
    }

    func streams(session: String) async throws -> [String: [String]] {
        try await runOnQueue {
            let db = try self.openIfNeeded()
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, "SELECT id, payload FROM capture_streams WHERE sessionID=?", -1, &stmt, nil) == SQLITE_OK, let stmt else {
                throw CaptureFailure(message: String(cString: sqlite3_errmsg(db)))
            }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_text(stmt, 1, session, -1, SQLITE_TRANSIENT_BRIDGE)
            var result: [String: [String]] = [:]
            let decoder = JSONDecoder()
            while sqlite3_step(stmt) == SQLITE_ROW {
                let id = sqlite3_column_text(stmt, 0).map { String(cString: $0) } ?? ""
                if let ptr = sqlite3_column_blob(stmt, 1) {
                    let data = Data(bytes: ptr, count: Int(sqlite3_column_bytes(stmt, 1)))
                    result[id] = try decoder.decode([String].self, from: data)
                }
            }
            return result
        }
    }

    func rules() async throws -> [CaptureRule] {
        try await runOnQueue {
            let db = try self.openIfNeeded()
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, "SELECT payload FROM capture_rules ORDER BY position", -1, &stmt, nil) == SQLITE_OK, let stmt else {
                throw CaptureFailure(message: String(cString: sqlite3_errmsg(db)))
            }
            defer { sqlite3_finalize(stmt) }
            var result: [CaptureRule] = []
            let decoder = JSONDecoder()
            while sqlite3_step(stmt) == SQLITE_ROW {
                if let ptr = sqlite3_column_blob(stmt, 0) {
                    let data = Data(bytes: ptr, count: Int(sqlite3_column_bytes(stmt, 0)))
                    result.append(try decoder.decode(CaptureRule.self, from: data))
                }
            }
            return result
        }
    }

    func saveRules(_ rules: [CaptureRule]) async throws {
        let encoded = try rules.enumerated().map { ($0.offset, $0.element.id, try JSONEncoder().encode($0.element)) }
        try await runOnQueue {
            let db = try self.openIfNeeded()
            try self.execute(db, sql: "DELETE FROM capture_rules;")
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, "INSERT INTO capture_rules VALUES (?, ?, ?)", -1, &stmt, nil) == SQLITE_OK, let stmt else {
                throw CaptureFailure(message: String(cString: sqlite3_errmsg(db)))
            }
            defer { sqlite3_finalize(stmt) }
            for (position, id, data) in encoded {
                sqlite3_reset(stmt)
                sqlite3_bind_text(stmt, 1, id, -1, SQLITE_TRANSIENT_BRIDGE)
                sqlite3_bind_int64(stmt, 2, Int64(position))
                data.withUnsafeBytes { ptr in
                    _ = sqlite3_bind_blob(stmt, 3, ptr.baseAddress, Int32(data.count), SQLITE_TRANSIENT_BRIDGE)
                }
                guard sqlite3_step(stmt) == SQLITE_DONE else {
                    throw CaptureFailure(message: String(cString: sqlite3_errmsg(db)))
                }
            }
        }
    }
}
