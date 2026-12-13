import Foundation
import SQLite3

public let PLUGIN_SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// 插件侧轻量 SQLite 共享封装（基于系统 `libsqlite3`，零第三方依赖，兼容宿主 `oneboard.db` WAL 模式）。
public final class PluginSQLiteDatabase: @unchecked Sendable {
    public let dbURL: URL
    private let queue: DispatchQueue
    private var db: OpaquePointer?

    public init(databaseURL: URL? = nil, queueLabel: String = "com.oneboard.plugin.sqlite") {
        if let databaseURL {
            self.dbURL = databaseURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSTemporaryDirectory())
            self.dbURL = appSupport.appendingPathComponent("OneBoard/oneboard.db")
        }
        self.queue = DispatchQueue(label: queueLabel)
    }

    deinit {
        if let db { sqlite3_close(db) }
    }

    public func openIfNeeded(setup: (OpaquePointer) throws -> Void = { _ in }) throws -> OpaquePointer {
        if let db { return db }
        try FileManager.default.createDirectory(at: dbURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        var handle: OpaquePointer?
        let rc = sqlite3_open_v2(dbURL.path, &handle, SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX, nil)
        guard rc == SQLITE_OK, let handle else {
            let msg = handle.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "SQLite open failed"
            if let handle { sqlite3_close(handle) }
            throw NSError(domain: "PluginSQLiteDatabase", code: Int(rc), userInfo: [NSLocalizedDescriptionKey: msg])
        }
        sqlite3_busy_timeout(handle, 5000)
        try execute(handle, sql: "PRAGMA journal_mode = WAL;")
        try setup(handle)
        self.db = handle
        return handle
    }

    public func execute(_ db: OpaquePointer, sql: String) throws {
        var errMsg: UnsafeMutablePointer<CChar>?
        if sqlite3_exec(db, sql, nil, nil, &errMsg) != SQLITE_OK {
            let msg = errMsg.map { String(cString: $0) } ?? "SQLite exec error"
            sqlite3_free(errMsg)
            throw NSError(domain: "PluginSQLiteDatabase", code: -1, userInfo: [NSLocalizedDescriptionKey: msg])
        }
    }

    public func performSync<T>(_ work: (OpaquePointer) throws -> T, setup: (OpaquePointer) throws -> Void = { _ in }) throws -> T {
        try queue.sync {
            let db = try openIfNeeded(setup: setup)
            return try work(db)
        }
    }

    public func perform<T: Sendable>(
        setup: @escaping @Sendable (OpaquePointer) throws -> Void = { _ in },
        _ work: @escaping @Sendable (OpaquePointer) throws -> T
    ) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                do {
                    let db = try self.openIfNeeded(setup: setup)
                    continuation.resume(returning: try work(db))
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    // MARK: - GRDB 兼容读写辅助

    private static let grdbDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(secondsFromGMT: 0)
        f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return f
    }()

    private static let grdbDateFormatterNoFrac: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(secondsFromGMT: 0)
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f
    }()

    private static let isoFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    public static func encodeDate(_ date: Date) -> String {
        grdbDateFormatter.string(from: date)
    }

    public static func decodeDate(stmt: OpaquePointer, index: Int32) -> Date? {
        let colType = sqlite3_column_type(stmt, index)
        switch colType {
        case SQLITE_NULL:
            return nil
        case SQLITE_FLOAT, SQLITE_INTEGER:
            return Date(timeIntervalSince1970: sqlite3_column_double(stmt, index))
        case SQLITE_TEXT:
            guard let cStr = sqlite3_column_text(stmt, index) else { return nil }
            let raw = String(cString: cStr)
            return grdbDateFormatter.date(from: raw)
                ?? grdbDateFormatterNoFrac.date(from: raw)
                ?? isoFormatter.date(from: raw)
        default:
            return nil
        }
    }

    public static func bindText(_ stmt: OpaquePointer, index: Int32, value: String?) {
        if let value {
            sqlite3_bind_text(stmt, index, value, -1, PLUGIN_SQLITE_TRANSIENT)
        } else {
            sqlite3_bind_null(stmt, index)
        }
    }

    public static func bindDate(_ stmt: OpaquePointer, index: Int32, value: Date?) {
        if let value {
            sqlite3_bind_text(stmt, index, encodeDate(value), -1, PLUGIN_SQLITE_TRANSIENT)
        } else {
            sqlite3_bind_null(stmt, index)
        }
    }

    public static func columnText(_ stmt: OpaquePointer, index: Int32) -> String? {
        guard sqlite3_column_type(stmt, index) != SQLITE_NULL,
              let cStr = sqlite3_column_text(stmt, index) else { return nil }
        return String(cString: cStr)
    }
}
