import GRDB
import CryptoKit
import Foundation

/// 记忆库内容变化（落帧/OCR 回写/向量回填/抹除）后发出，回想窗口的索引状态行据此即时刷新。
extension Notification.Name {
    static let screenMemoryStoreDidChange = Notification.Name("screenMemoryStoreDidChange")
}

/// 屏幕时光机存储与混合检索引擎（SQLite v15→v19 + FTS5 bigram + hash bucket 向量 + bge 语义向量 + 自动滚动清理）。
final class ScreenMemoryStore: @unchecked Sendable {
    static let shared = ScreenMemoryStore()

    let dbProvider: () throws -> any DatabaseWriter

    init(dbProvider: @escaping () throws -> any DatabaseWriter = { try DatabaseManager.shared.queue }) {
        self.dbProvider = dbProvider
    }

    static var framesDirectory: URL {
        let dir = AppStoragePaths.screenMemoryFramesDir
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return dir
    }

    static func migrate(_ db: Database) throws {
        try db.create(table: "screen_memory_frames", ifNotExists: true) { t in
            t.column("id", .text).primaryKey()
            t.column("capturedAt", .double).notNull().indexed()
            t.column("sessionId", .text).indexed()
            t.column("appBundleID", .text).notNull()
            t.column("appName", .text).notNull()
            t.column("windowTitle", .text).notNull().defaults(to: "")
            t.column("urlOrPath", .text)
            t.column("imageRelPath", .text).notNull()
            t.column("dominantColors", .text).notNull().defaults(to: "")
            t.column("ocrText", .text)
            t.column("ocrStatus", .integer).notNull().defaults(to: 0)
            t.column("embedding", .blob)
            t.column("isEncrypted", .integer).notNull().defaults(to: 0)
        }

        try db.create(table: "screen_memory_sessions", ifNotExists: true) { t in
            t.column("id", .text).primaryKey()
            t.column("startedAt", .double).notNull().indexed()
            t.column("endedAt", .double).notNull()
            t.column("appBundleID", .text).notNull()
            t.column("appName", .text).notNull()
            t.column("windowTitle", .text).notNull().defaults(to: "")
            t.column("summary", .text)
            t.column("entities", .text)
            t.column("expandedTags", .text)
            t.column("analysisStatus", .integer).notNull().defaults(to: 0).indexed()
            t.column("analyzedBy", .text)
        }

        try db.execute(sql: """
            CREATE VIRTUAL TABLE IF NOT EXISTS screen_memory_fts USING fts5(
                frameId UNINDEXED,
                appName,
                windowTitle,
                ocrText,
                dominantColors,
                sessionSummary,
                expandedTags,
                tokenize = 'unicode61'
            )
            """)
    }

    /// v17：新增用户手动输入文本/采集意图列，并重建 FTS 为中文 bigram 索引。
    static func migrateV17(_ db: Database) throws {
        guard try db.tableExists("screen_memory_frames") else { return }
        let existingColumns = try db.columns(in: "screen_memory_frames").map(\.name)
        if !existingColumns.contains("inputText") {
            try db.alter(table: "screen_memory_frames") { t in
                t.add(column: "inputText", .text)
                t.add(column: "captureIntent", .integer).notNull().defaults(to: 0)
            }
        }
        // 重建 FTS：加入用户输入列与预切好的 bigram 列，再回填历史帧。
        try db.execute(sql: "DROP TABLE IF EXISTS screen_memory_fts")
        try db.execute(sql: """
            CREATE VIRTUAL TABLE screen_memory_fts USING fts5(
                frameId UNINDEXED,
                appName,
                windowTitle,
                ocrText,
                dominantColors,
                sessionSummary,
                expandedTags,
                inputText,
                searchTokens,
                tokenize = 'unicode61'
            )
            """)
        let rows = try Row.fetchAll(db, sql: "SELECT * FROM screen_memory_frames")
        for row in rows {
            let frame = try ScreenMemoryFrameRecord(row: row)
            try Self.upsertFTSStatic(db, frame: frame, summary: nil, expandedTags: nil)
        }
    }

    /// v18：新增来源显示器列（多显示器采集）。
    static func migrateV18(_ db: Database) throws {
        guard try db.tableExists("screen_memory_frames") else { return }
        let existingColumns = try db.columns(in: "screen_memory_frames").map(\.name)
        if !existingColumns.contains("displayID") {
            try db.alter(table: "screen_memory_frames") { t in
                t.add(column: "displayID", .integer).notNull().defaults(to: 0)
            }
        }
    }

    /// v19：语义嵌入向量表（Tier 1 召回）。向量带 modelTag，换模型时旧向量保留可用，
    /// 新写入用新模型，空闲期按帧逐步回填。hash bucket 向量仍留在 frames.embedding（Tier 3）。
    static func migrateV19(_ db: Database) throws {
        try db.create(table: "screen_memory_vectors", ifNotExists: true) { t in
            t.column("frameId", .text).primaryKey()
            t.column("modelTag", .text).notNull().indexed()
            t.column("vector", .blob).notNull()
            t.column("createdAt", .double).notNull()
        }
    }

    /// v20：多源记忆（文件索引器 / 剪贴板并入）+ 实体结构化索引。
    static func migrateV20(_ db: Database) throws {
        guard try db.tableExists("screen_memory_frames") else { return }
        let existingColumns = try db.columns(in: "screen_memory_frames").map(\.name)
        if !existingColumns.contains("sourceType") {
            try db.alter(table: "screen_memory_frames") { t in
                t.add(column: "sourceType", .integer).notNull().defaults(to: 0)
            }
        }
        try db.create(table: "memory_entities", ifNotExists: true) { t in
            t.column("frameId", .text).notNull().indexed()
            t.column("type", .text).notNull()
            t.column("value", .text).notNull().indexed()
            t.column("createdAt", .double).notNull()
        }
    }

    /// v21：长期个人知识库（L3 事实记忆表 + FTS5 索引）。
    static func migrateV21(_ db: Database) throws {
        try db.create(table: "memory_facts", ifNotExists: true) { t in
            t.column("id", .text).primaryKey()
            t.column("category", .text).notNull().indexed()
            t.column("subject", .text).notNull().indexed()
            t.column("fact", .text).notNull()
            t.column("confidence", .double).notNull().defaults(to: 0.75)
            t.column("evidenceCount", .integer).notNull().defaults(to: 1)
            t.column("sourceType", .text).notNull().defaults(to: "session")
            t.column("sourceRefs", .text).notNull().defaults(to: "[]")
            t.column("pinned", .integer).notNull().defaults(to: 0)
            t.column("status", .text).notNull().defaults(to: "active").indexed()
            t.column("createdAt", .double).notNull()
            t.column("lastConfirmedAt", .double).notNull().indexed()
        }
        try db.execute(sql: """
            CREATE VIRTUAL TABLE IF NOT EXISTS memory_facts_fts USING fts5(
                factId UNINDEXED,
                category,
                subject,
                fact,
                searchTokens,
                tokenize = 'unicode61'
            )
            """)
    }

    /// v22：为文件索引列表与统计补充 (sourceType, urlOrPath, capturedAt) 联合索引，避免全表扫描。
    static func migrateV22(_ db: Database) throws {
        guard try db.tableExists("screen_memory_frames") else { return }
        try db.execute(sql: """
            CREATE INDEX IF NOT EXISTS idx_screen_memory_frames_source_path_time
            ON screen_memory_frames(sourceType, urlOrPath, capturedAt DESC)
            """)
    }

    /// 状态栏会定期统计识别和向量进度。覆盖索引让计数只访问状态、模型和 ID，
    /// 避免反复读取包含 OCR 正文、原始向量的整行。保留旧索引供原有检索路径使用。
    static func migrateV24(_ db: Database) throws {
        try db.execute(sql: """
            CREATE INDEX IF NOT EXISTS idx_screen_memory_frames_status_id
            ON screen_memory_frames(ocrStatus, id);
            CREATE INDEX IF NOT EXISTS idx_screen_memory_vectors_model_frame
            ON screen_memory_vectors(modelTag, frameId);
            """)
    }

    nonisolated static func upsertFTSStatic(_ db: Database, frame: ScreenMemoryFrameRecord, summary: String?, expandedTags: String?, replacing: Bool = true) throws {
        // urlOrPath 参与索引（percent 解码后进 bigram 词表）：文件名是最强检索信号，
        // 搜「季度预算.xlsx」应直接命中对应帧。
        let urlText = (frame.urlOrPath?.removingPercentEncoding ?? frame.urlOrPath) ?? ""
        let combined = [frame.appName, frame.windowTitle, frame.ocrText ?? "", summary ?? "", expandedTags ?? "", frame.inputText ?? "", urlText]
            .joined(separator: " ")
        let searchTokens = ScreenMemoryTextIndex.tokens(for: combined).joined(separator: " ")
        if replacing {
            try db.execute(sql: "DELETE FROM screen_memory_fts WHERE frameId = ?", arguments: [frame.id])
        }
        try db.execute(
            sql: """
                INSERT INTO screen_memory_fts(frameId, appName, windowTitle, ocrText, dominantColors, sessionSummary, expandedTags, inputText, searchTokens)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
                """,
            arguments: [
                frame.id, frame.appName, frame.windowTitle, frame.ocrText ?? "",
                frame.dominantColors, summary ?? "", expandedTags ?? "", frame.inputText ?? "", searchTokens,
            ]
        )
    }

    /// 写入新关键帧并自动归入相邻同 App/窗口会话（间隔 <= 10 分钟）。
    func saveFrame(_ frame: ScreenMemoryFrameRecord) throws {
        let writer = try dbProvider()
        try writer.write { db in
            var mutable = frame
            // 会话聚合只服务画面采集（App+窗口连续性）；文件/剪贴板条目无窗口上下文，不进会话。
            if frame.sourceType == 0 {
                let sessionWindowStart = frame.capturedAt - 600
                if var existingSession = try ScreenMemorySessionRecord
                    .filter(Column("appBundleID") == frame.appBundleID && Column("windowTitle") == frame.windowTitle && Column("endedAt") >= sessionWindowStart)
                    .order(Column("endedAt").desc)
                    .fetchOne(db) {
                    existingSession.endedAt = max(existingSession.endedAt, frame.capturedAt)
                    existingSession.analysisStatus = 0
                    try existingSession.update(db)
                    mutable.sessionId = existingSession.id
                } else {
                    let newSession = ScreenMemorySessionRecord(
                        id: UUID().uuidString,
                        startedAt: frame.capturedAt,
                        endedAt: frame.capturedAt,
                        appBundleID: frame.appBundleID,
                        appName: frame.appName,
                        windowTitle: frame.windowTitle,
                        summary: nil,
                        entities: nil,
                        expandedTags: nil,
                        analysisStatus: 0,
                        analyzedBy: nil
                    )
                    try newSession.insert(db)
                    mutable.sessionId = newSession.id
                }
            } else {
                mutable.sessionId = nil
            }
            try mutable.insert(db)
            try upsertFTS(db, frame: mutable, summary: nil, expandedTags: nil)
            // 实体结构化索引：窗口标题/路径里的联系人与文件名是问答的最强信号。
            let entities = ScreenMemoryEntityExtractor.extract(
                appName: mutable.appName,
                windowTitle: mutable.windowTitle,
                urlOrPath: mutable.urlOrPath,
                appBundleID: mutable.appBundleID
            )
            if !entities.isEmpty {
                try saveEntities(db, frameID: mutable.id, entities: entities)
            }
        }
        Self.notifyChange()
    }

    /// 写入/替换一帧的实体行（帧内去重由抽取器负责，这里按帧全量替换）。
    private func saveEntities(_ db: Database, frameID: String, entities: [ScreenMemoryEntity]) throws {
        try db.execute(sql: "DELETE FROM memory_entities WHERE frameId = ?", arguments: [frameID])
        let now = Date().timeIntervalSince1970
        for entity in entities {
            try db.execute(
                sql: "INSERT INTO memory_entities(frameId, type, value, createdAt) VALUES (?, ?, ?, ?)",
                arguments: [frameID, entity.type.rawValue, entity.value, now]
            )
        }
    }

    /// 查询与问题词匹配的实体（去重后的 type+value），问答管线「先查实体再组织语言」用。

    func updateFrameOCR(frameID: String, ocrText: String?, status: Int, embedding: Data?) throws {
        let writer = try dbProvider()
        try writer.write { db in
            guard var frame = try ScreenMemoryFrameRecord.fetchOne(db, key: frameID) else { return }
            frame.ocrText = ocrText
            frame.ocrStatus = status
            frame.embedding = embedding
            try frame.update(db)
            let session = try frame.sessionId.flatMap { try ScreenMemorySessionRecord.fetchOne(db, key: $0) }
            try upsertFTS(db, frame: frame, summary: session?.summary, expandedTags: session?.expandedTags)
        }
        Self.notifyChange()
    }

    /// 最近 N 帧的 OCR 文本，用于采集增量去重。
    func recentOCRTexts(limit: Int = 20, excluding frameID: String) throws -> [String] {
        let writer = try dbProvider()
        return try writer.read { db in
            let rows = try Row.fetchAll(
                db,
                sql: "SELECT ocrText FROM screen_memory_frames WHERE id != ? AND ocrText IS NOT NULL ORDER BY capturedAt DESC LIMIT ?",
                arguments: [frameID, limit]
            )
            return rows.compactMap { $0["ocrText"] as? String }.filter { !$0.isEmpty }
        }
    }

    /// 积压跳过（ocrStatus=3）的帧：空闲期补跑 OCR，消掉检索盲区。
    func fetchFramesForOCRRetry(limit: Int = 8) throws -> [ScreenMemoryFrameRecord] {
        let writer = try dbProvider()
        return try writer.read { db in
            try ScreenMemoryFrameRecord
                .filter(Column("ocrStatus") == 3)
                .order(Column("capturedAt").desc)
                .limit(limit)
                .fetchAll(db)
        }
    }

    /// 读取待空闲分析的记忆片段（合并同会话去重后的 OCR 文本）。
    func fetchPendingSessionsForAnalysis(limit: Int = 10) throws -> [(session: ScreenMemorySessionRecord, mergedText: String)] {
        let writer = try dbProvider()
        return try writer.read { db in
            let sessions = try ScreenMemorySessionRecord
                .filter(Column("analysisStatus") == 0)
                .order(Column("endedAt").desc)
                .limit(limit)
                .fetchAll(db)

            return try sessions.compactMap { session in
                let frames = try ScreenMemoryFrameRecord
                    .filter(Column("sessionId") == session.id)
                    .order(Column("capturedAt").asc)
                    .fetchAll(db)
                let texts = frames.compactMap { $0.ocrText?.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                let uniqueLines = Array(NSOrderedSet(array: texts)) as? [String] ?? texts
                let merged = uniqueLines.joined(separator: "\n")
                guard !merged.isEmpty else { return nil }
                return (session, String(merged.prefix(2400)))
            }
        }
    }

    /// 回写空闲分析产出的语义摘要、关键实体与同义检索标签，并同步刷新对应帧的 FTS5 索引。
    func saveSessionAnalysis(sessionID: String, summary: String, entities: String, expandedTags: String, analyzedBy: String) throws {
        let writer = try dbProvider()
        try writer.write { db in
            guard var session = try ScreenMemorySessionRecord.fetchOne(db, key: sessionID) else { return }
            session.summary = summary
            session.entities = entities
            session.expandedTags = expandedTags
            session.analysisStatus = 1
            session.analyzedBy = analyzedBy
            try session.update(db)

            let frames = try ScreenMemoryFrameRecord
                .filter(Column("sessionId") == sessionID)
                .fetchAll(db)
            for frame in frames {
                try upsertFTS(db, frame: frame, summary: summary, expandedTags: expandedTags)
            }
        }
        Self.notifyChange()
    }

    func pendingSessionCount() -> Int {
        (try? dbProvider().read { db in
            try ScreenMemorySessionRecord.filter(Column("analysisStatus") == 0).fetchCount(db)
        }) ?? 0
    }

    func upsertFTS(_ db: Database, frame: ScreenMemoryFrameRecord, summary: String?, expandedTags: String?) throws {
        try Self.upsertFTSStatic(db, frame: frame, summary: summary, expandedTags: expandedTags)
    }

    /// 帧写入/删除走的串行后台队列：GRDB 写事务 + FTS bigram 分词有 CPU 开销，
    /// 采集与 UI 入口都在主线程，直接同步调会卡顿。
    static let ioQueue = DispatchQueue(label: "com.oneboard.screenmemory.io", qos: .utility)

    /// saveFrame 的异步版本，调用方在主线程时使用（内部转后台队列执行）。
    func saveFrameAsync(_ frame: ScreenMemoryFrameRecord) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            Self.ioQueue.async { [self] in
                do {
                    try saveFrame(frame)
                    cont.resume()
                } catch {
                    cont.resume(throwing: error)
                }
            }
        }
    }

    /// eraseRecent 的异步版本，UI 一键抹除时使用（删除含文件 IO，不阻塞主线程）。

    // MARK: - 语义向量（Tier 1）

    /// 写入/更新帧的模型向量（upsert，modelTag 标记嵌入模型版本）。
    func saveModelVector(frameID: String, vector: [Float]) throws {
        let writer = try dbProvider()
        try writer.write { db in
            try db.execute(
                sql: """
                    INSERT INTO screen_memory_vectors(frameId, modelTag, vector, createdAt)
                    VALUES (?, ?, ?, ?)
                    ON CONFLICT(frameId) DO UPDATE SET modelTag = excluded.modelTag, vector = excluded.vector, createdAt = excluded.createdAt
                """,
                arguments: [frameID, ScreenMemorySemanticEmbedder.modelTag, ScreenMemoryVectorCodec.encode(vector), Date().timeIntervalSince1970]
            )
        }
        Self.notifyChange()
    }

    /// 空闲回填：优先回填个人知识文档（sourceType=1），再按新→旧补齐画面与剪贴板，避免老笔记长期饿死。
    func framesPendingEmbedding(limit: Int = 8) throws -> [(frameID: String, text: String)] {
        let writer = try dbProvider()
        return try writer.read { db in
            let rows = try Row.fetchAll(db, sql: """
                SELECT f.id, f.appName, f.windowTitle, f.ocrText, f.inputText, f.urlOrPath
                FROM screen_memory_frames f
                WHERE f.ocrStatus = 1
                  AND ((? AND f.sourceType = 1) OR (? AND f.sourceType IN (0, 2)))
                  AND (f.sourceType != 1 OR (f.urlOrPath NOT LIKE '%/logs/%'
                       AND f.urlOrPath NOT LIKE '%/log/%' AND f.urlOrPath NOT LIKE '%.debug%.txt'
                       AND f.urlOrPath NOT LIKE '%.log.txt'))
                  AND f.id NOT IN (SELECT frameId FROM screen_memory_vectors WHERE modelTag = ?)
                ORDER BY CASE WHEN f.sourceType = 1 THEN 0 ELSE 1 END ASC, f.capturedAt DESC
                LIMIT ?
                """, arguments: [IntelligenceServices.knowledge, IntelligenceServices.memory, ScreenMemorySemanticEmbedder.modelTag, limit])
            return rows.compactMap { row -> (String, String)? in
                guard let id: String = row["id"] else { return nil }
                let appName: String = row["appName"] ?? ""
                let windowTitle: String = row["windowTitle"] ?? ""
                let ocrText: String? = row["ocrText"]
                let inputText: String? = row["inputText"]
                let urlOrPath: String? = row["urlOrPath"]
                let urlText = (urlOrPath?.removingPercentEncoding ?? urlOrPath) ?? ""
                let text = [appName, windowTitle, ocrText ?? "", inputText ?? "", urlText]
                    .joined(separator: "\n")
                return (id, String(text.prefix(1200)))
            }
        }
    }

    func attachInputText(frameID: String, text: String) throws {
        let writer = try dbProvider()
        let sanitized = ScreenMemoryInputSanitizer.sanitize(text)
        try writer.write { db in
            guard var frame = try ScreenMemoryFrameRecord.fetchOne(db, key: frameID) else { return }
            frame.inputText = sanitized
            try frame.update(db)
            let session = try frame.sessionId.flatMap { try ScreenMemorySessionRecord.fetchOne(db, key: $0) }
            try Self.upsertFTSStatic(db, frame: frame, summary: session?.summary, expandedTags: session?.expandedTags)
        }
    }

    // MARK: - 剪贴板记忆（sourceType=2）

    /// 最近 N 条剪贴板记忆原文（去重比对用）。
    func recentClipboardMemoryTexts(limit: Int) throws -> [String] {
        let writer = try dbProvider()
        return try writer.read { db in
            let rows = try Row.fetchAll(
                db,
                sql: """
                    SELECT ocrText FROM screen_memory_frames
                    WHERE sourceType = 2
                    ORDER BY capturedAt DESC LIMIT ?
                    """,
                arguments: [limit]
            )
            return rows.compactMap { $0["ocrText"] as String? }
        }
    }

    /// 写入剪贴板记忆条目（sourceType=2，无图片，ocrStatus 直接 1）。
    func saveClipboardMemoryFrame(text: String, title: String, sourceAppBundleID: String?, capturedAt: TimeInterval,
                                  lease: UInt64, recentLimit: Int) throws {
        let writer = try dbProvider()
        let inserted = try writer.write { db -> Bool in
            // 比对与写入共用事务，避免短时间内文本和图片识别同时通过去重检查。
            guard IntelligenceServices.memoryLease == lease, ScreenMemoryClipboardBridge.isEnabled else { return false }
            let duplicate = try Bool.fetchOne(db, sql: """
                SELECT EXISTS (SELECT 1 FROM (
                    SELECT ocrText FROM screen_memory_frames WHERE sourceType = 2
                    ORDER BY capturedAt DESC, rowid DESC LIMIT ?
                ) WHERE ocrText = ?)
                """, arguments: [recentLimit, text])
            guard duplicate == false else { return false }
            let id = "clip-" + UUID().uuidString
            let frame = ScreenMemoryFrameRecord(
                id: id,
                capturedAt: capturedAt,
                sessionId: nil,
                appBundleID: sourceAppBundleID ?? "",
                appName: "剪贴板",
                windowTitle: title,
                urlOrPath: nil,
                imageRelPath: "",
                dominantColors: "",
                ocrText: text,
                ocrStatus: 1,
                embedding: LightweightTextEmbedder.embed("\(title)\n\(text)"),
                isEncrypted: 0,
                inputText: nil,
                captureIntent: 0,
                displayID: 0,
                sourceType: 2
            )
            try frame.insert(db)
            try Self.upsertFTSStatic(db, frame: frame, summary: nil, expandedTags: nil)
            guard IntelligenceServices.memoryLease == lease, ScreenMemoryClipboardBridge.isEnabled else {
                throw CancellationError()
            }
            return true
        }
        if inserted { Self.notifyChange() }
    }

    // MARK: - 索引进度

    /// 索引进度快照：回想窗口状态行使用，全部为轻量 COUNT 查询。
    struct ScreenMemoryIndexProgress {
        /// 总帧数（含画面、文件分块、剪贴板）。
        var totalFrames: Int = 0
        /// 已索引的不同文件数。
        var indexedFileCount: Int = 0
        /// 已沉淀的长期个人知识条数。
        var factCount: Int = 0
        /// 待补识别的帧数（ocrStatus 0/2/3：未处理、失败、积压跳过）。
        var ocrBacklog: Int = 0
        /// 已完成当前模型语义索引的帧数。
        var vectorDone: Int = 0
        /// 有识别文本但缺当前模型向量的帧数（等待语义索引回填）。
        var vectorPending: Int = 0
        /// 尚未做会话分析（无摘要）的会话数。
        var sessionsPending: Int = 0
        /// 语义索引完成比例（0…1），无可索引帧时视为 1。
        var vectorRatio: Double {
            let total = vectorDone + vectorPending
            guard total > 0 else { return 1 }
            return Double(vectorDone) / Double(total)
        }
        /// 是否仍有索引工作待做。
        var hasPendingWork: Bool { ocrBacklog > 0 || vectorPending > 0 || sessionsPending > 0 }
    }

    /// 统计索引进度（异步走后台队列，UI 定时轮询用）。
    func indexProgressAsync() async -> ScreenMemoryIndexProgress {
        await withCheckedContinuation { cont in
            Self.ioQueue.async { [self] in
                cont.resume(returning: (try? indexProgress()) ?? ScreenMemoryIndexProgress())
            }
        }
    }

    private func indexProgress() throws -> ScreenMemoryIndexProgress {
        let writer = try dbProvider()
        return try writer.read { db in
            var progress = ScreenMemoryIndexProgress()
            progress.totalFrames = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM screen_memory_frames") ?? 0
            progress.indexedFileCount = try Int.fetchOne(
                db,
                sql: "SELECT COUNT(DISTINCT urlOrPath) FROM screen_memory_frames WHERE sourceType = 1 AND urlOrPath IS NOT NULL"
            ) ?? 0
            if try db.tableExists("memory_facts") {
                progress.factCount = try Int.fetchOne(
                    db,
                    sql: "SELECT COUNT(*) FROM memory_facts WHERE status = 'active'"
                ) ?? 0
            }
            progress.ocrBacklog = try Int.fetchOne(
                db,
                sql: "SELECT COUNT(*) FROM screen_memory_frames WHERE ocrStatus IN (0, 2, 3)"
            ) ?? 0
            progress.vectorDone = try Int.fetchOne(
                db,
                sql: "SELECT COUNT(*) FROM screen_memory_vectors WHERE modelTag = ?",
                arguments: [ScreenMemorySemanticEmbedder.modelTag]
            ) ?? 0
            progress.vectorPending = try Int.fetchOne(
                db,
                sql: """
                    SELECT COUNT(*) FROM screen_memory_frames
                    WHERE ocrStatus = 1
                      AND id NOT IN (SELECT frameId FROM screen_memory_vectors WHERE modelTag = ?)
                    """,
                arguments: [ScreenMemorySemanticEmbedder.modelTag]
            ) ?? 0
            progress.sessionsPending = try Int.fetchOne(
                db,
                sql: "SELECT COUNT(*) FROM screen_memory_sessions WHERE analysisStatus = 0"
            ) ?? 0
            return progress
        }
    }
}
