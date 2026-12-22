import Foundation
import SQLite3

/// 文件暂存数据库操作
final class FileStagingRepository: @unchecked Sendable {
    private static let sharedDatabase = PluginSQLiteDatabase(queueLabel: "com.oneboard.plugin.file-staging.sqlite")
    private let database: PluginSQLiteDatabase

    init(database: PluginSQLiteDatabase = FileStagingRepository.sharedDatabase) {
        self.database = database
    }

    private func ensureSchema(_ db: OpaquePointer) throws {
        try database.execute(db, sql: """
            CREATE TABLE IF NOT EXISTS staged_files (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                fileName TEXT NOT NULL,
                fileURL TEXT NOT NULL,
                fileSize INTEGER NOT NULL DEFAULT 0,
                bookmarkData BLOB,
                thumbnailData BLOB,
                stagedAt DATETIME NOT NULL
            )
            """)
    }

    private static func sqliteError(_ db: OpaquePointer) -> NSError {
        NSError(domain: "PluginSQLiteDatabase", code: -1, userInfo: [NSLocalizedDescriptionKey: String(cString: sqlite3_errmsg(db))])
    }

    // MARK: - CRUD

    func insert(_ file: StagedFile) async throws -> Int64 {
        try await database.perform(setup: { try self.ensureSchema($0) }) { db in
            let sql = """
                INSERT INTO staged_files (fileName, fileURL, fileSize, bookmarkData, thumbnailData, stagedAt)
                VALUES (?, ?, ?, ?, ?, ?)
                """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
                throw Self.sqliteError(db)
            }
            defer { sqlite3_finalize(stmt) }
            PluginSQLiteDatabase.bindText(stmt, index: 1, value: file.fileName)
            PluginSQLiteDatabase.bindText(stmt, index: 2, value: file.fileURL)
            sqlite3_bind_int64(stmt, 3, file.fileSize)
            Self.bindOptionalBlob(stmt, index: 4, data: file.bookmarkData)
            Self.bindOptionalBlob(stmt, index: 5, data: file.thumbnailData)
            PluginSQLiteDatabase.bindDate(stmt, index: 6, value: file.stagedAt)
            guard sqlite3_step(stmt) == SQLITE_DONE else {
                throw Self.sqliteError(db)
            }
            return sqlite3_last_insert_rowid(db)
        }
    }

    func fetchAll() async throws -> [StagedFile] {
        try await database.perform(setup: { try self.ensureSchema($0) }) { db in
            let sql = "SELECT id, fileName, fileURL, fileSize, bookmarkData, thumbnailData, stagedAt FROM staged_files ORDER BY stagedAt DESC, id DESC"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
                throw Self.sqliteError(db)
            }
            defer { sqlite3_finalize(stmt) }
            var files: [StagedFile] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                let id = sqlite3_column_type(stmt, 0) == SQLITE_NULL ? nil : sqlite3_column_int64(stmt, 0)
                let fileName = PluginSQLiteDatabase.columnText(stmt, index: 1) ?? ""
                let fileURL = PluginSQLiteDatabase.columnText(stmt, index: 2) ?? ""
                let fileSize = sqlite3_column_int64(stmt, 3)
                let bookmarkData = Self.readOptionalBlob(stmt, index: 4)
                let thumbnailData = Self.readOptionalBlob(stmt, index: 5)
                let stagedAt = PluginSQLiteDatabase.decodeDate(stmt: stmt, index: 6) ?? Date()
                files.append(StagedFile(
                    id: id,
                    fileName: fileName,
                    fileURL: fileURL,
                    fileSize: fileSize,
                    bookmarkData: bookmarkData,
                    thumbnailData: thumbnailData,
                    stagedAt: stagedAt
                ))
            }
            return files
        }
    }

    func delete(id: Int64) async throws {
        try await database.perform(setup: { try self.ensureSchema($0) }) { db in
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, "DELETE FROM staged_files WHERE id = ?", -1, &stmt, nil) == SQLITE_OK, let stmt else {
                throw Self.sqliteError(db)
            }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_int64(stmt, 1, id)
            guard sqlite3_step(stmt) == SQLITE_DONE else {
                throw Self.sqliteError(db)
            }
        }
    }

    func updateThumbnail(_ data: Data, id: Int64) async throws {
        try await database.perform(setup: { try self.ensureSchema($0) }) { db in
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, "UPDATE staged_files SET thumbnailData = ? WHERE id = ?", -1, &stmt, nil) == SQLITE_OK, let stmt else {
                throw Self.sqliteError(db)
            }
            defer { sqlite3_finalize(stmt) }
            Self.bindOptionalBlob(stmt, index: 1, data: data)
            sqlite3_bind_int64(stmt, 2, id)
            guard sqlite3_step(stmt) == SQLITE_DONE else {
                throw Self.sqliteError(db)
            }
        }
    }

    func deleteAll() async throws -> Int {
        try await database.perform(setup: { try self.ensureSchema($0) }) { db in
            try self.database.execute(db, sql: "DELETE FROM staged_files")
            return Int(sqlite3_changes(db))
        }
    }

    func count() async throws -> Int {
        try await database.perform(setup: { try self.ensureSchema($0) }) { db in
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, "SELECT COUNT(*) FROM staged_files", -1, &stmt, nil) == SQLITE_OK, let stmt else {
                throw Self.sqliteError(db)
            }
            defer { sqlite3_finalize(stmt) }
            guard sqlite3_step(stmt) == SQLITE_ROW else { return 0 }
            return Int(sqlite3_column_int64(stmt, 0))
        }
    }

    private static func bindOptionalBlob(_ stmt: OpaquePointer, index: Int32, data: Data?) {
        guard let data else {
            sqlite3_bind_null(stmt, index)
            return
        }
        data.withUnsafeBytes { raw in
            let ptr = raw.baseAddress ?? UnsafeRawPointer(bitPattern: 1)!
            _ = sqlite3_bind_blob(stmt, index, ptr, Int32(data.count), PLUGIN_SQLITE_TRANSIENT)
        }
    }

    private static func readOptionalBlob(_ stmt: OpaquePointer, index: Int32) -> Data? {
        guard sqlite3_column_type(stmt, index) != SQLITE_NULL else { return nil }
        let bytes = sqlite3_column_bytes(stmt, index)
        guard bytes > 0, let ptr = sqlite3_column_blob(stmt, index) else { return Data() }
        return Data(bytes: ptr, count: Int(bytes))
    }
}
