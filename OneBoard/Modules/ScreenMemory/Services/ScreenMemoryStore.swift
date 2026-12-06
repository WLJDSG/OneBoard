import CryptoKit
import Foundation
import GRDB

/// 记忆库内容变化（落帧/OCR 回写/向量回填/抹除）后发出，回想窗口的索引状态行据此即时刷新。
extension Notification.Name {
    static let screenMemoryStoreDidChange = Notification.Name("screenMemoryStoreDidChange")
}

/// 屏幕时光机存储与混合检索引擎（SQLite v15→v19 + FTS5 bigram + hash bucket 向量 + bge 语义向量 + 自动滚动清理）。
final class ScreenMemoryStore: @unchecked Sendable {
    static let shared = ScreenMemoryStore()

    private let dbProvider: () throws -> any DatabaseWriter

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

    nonisolated private static func upsertFTSStatic(_ db: Database, frame: ScreenMemoryFrameRecord, summary: String?, expandedTags: String?) throws {
        // urlOrPath 参与索引（percent 解码后进 bigram 词表）：文件名是最强检索信号，
        // 搜「季度预算.xlsx」应直接命中对应帧。
        let urlText = (frame.urlOrPath?.removingPercentEncoding ?? frame.urlOrPath) ?? ""
        let combined = [frame.appName, frame.windowTitle, frame.ocrText ?? "", summary ?? "", expandedTags ?? "", frame.inputText ?? "", urlText]
            .joined(separator: " ")
        let searchTokens = ScreenMemoryTextIndex.tokens(for: combined).joined(separator: " ")
        try db.execute(sql: "DELETE FROM screen_memory_fts WHERE frameId = ?", arguments: [frame.id])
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
    func matchingEntities(tokens: [String], limit: Int = 12) throws -> [ScreenMemoryEntity] {
        guard !tokens.isEmpty else { return [] }
        let writer = try dbProvider()
        return try writer.read { db in
            let rows = try Row.fetchAll(
                db,
                sql: "SELECT DISTINCT type, value FROM memory_entities LIMIT 5000"
            )
            let lowered = Set(tokens.map { $0.lowercased() })
            var matched: [ScreenMemoryEntity] = []
            var seen = Set<String>()
            for row in rows {
                guard let typeRaw: String = row["type"], let value: String = row["value"] else { continue }
                let valueTokens = ScreenMemoryTextIndex.tokens(for: value)
                let valueLower = value.lowercased()
                let hit = valueTokens.contains(where: { lowered.contains($0.lowercased()) })
                    || lowered.contains(where: { valueLower.contains($0) && $0.count >= 2 })
                guard hit else { continue }
                guard let type = ScreenMemoryEntityType(rawValue: typeRaw) else { continue }
                let key = "\(type.rawValue)|\(value)"
                guard !seen.contains(key) else { continue }
                seen.insert(key)
                matched.append(ScreenMemoryEntity(type: type, value: value))
                if matched.count >= limit { break }
            }
            return matched
        }
    }

    /// 实体值对应的帧 ID 集合，检索时做实体加成（命中实体帧即使词面零重叠也参与排序）。
    func frameIDs(forEntityValues values: [String]) throws -> Set<String> {
        guard !values.isEmpty else { return [] }
        let writer = try dbProvider()
        return try writer.read { db in
            let placeholders = values.map { _ in "?" }.joined(separator: ",")
            let rows = try Row.fetchAll(
                db,
                sql: "SELECT DISTINCT frameId FROM memory_entities WHERE value IN (\(placeholders))",
                arguments: StatementArguments(values)
            )
            return Set(rows.compactMap { $0["frameId"] as String? })
        }
    }

    /// 问答管线一步到位：问题分词 → 实体匹配 → 实体帧 ID。
    /// 意图兜底：问「谁」但词面匹配不到实体时，直接给最近的联系人（「和谁聊过天」问题里
    /// 没有具体人名，靠词面永远匹配不上）；问「文件/文档」给最近的文件实体。
    func matchingEntityFrameIDs(query: String, limit: Int = 12) throws -> (entities: [ScreenMemoryEntity], frameIDs: Set<String>) {
        let tokens = ScreenMemoryTextIndex.tokens(for: query)
        var entities = try matchingEntities(tokens: tokens, limit: limit)
        let intentType: ScreenMemoryEntityType?
        if query.contains("谁") {
            intentType = .person
        } else if query.contains("文件") || query.contains("文档") {
            intentType = .file
        } else if query.contains("网页") || query.contains("网站") || query.contains("网址") {
            intentType = .url
        } else {
            intentType = nil
        }
        if let intentType {
            let recent = try recentEntities(types: [intentType], limit: 5)
            var seen = Set(entities.map { "\($0.type.rawValue)|\($0.value)" })
            for entity in recent where !seen.contains("\(entity.type.rawValue)|\(entity.value)") {
                seen.insert("\(entity.type.rawValue)|\(entity.value)")
                entities.append(entity)
            }
            entities = Array(entities.prefix(limit))
        }
        let ids = try frameIDs(forEntityValues: entities.map(\.value))
        return (entities, ids)
    }

    /// 最近出现过的某类实体（按最近一次出现时间倒序）。
    func recentEntities(types: [ScreenMemoryEntityType], limit: Int = 5) throws -> [ScreenMemoryEntity] {
        guard !types.isEmpty else { return [] }
        let writer = try dbProvider()
        return try writer.read { db in
            let typePlaceholders = types.map { _ in "?" }.joined(separator: ",")
            let rows = try Row.fetchAll(
                db,
                sql: """
                    SELECT type, value, MAX(createdAt) AS lastSeen
                    FROM memory_entities
                    WHERE type IN (\(typePlaceholders))
                    GROUP BY value
                    ORDER BY lastSeen DESC LIMIT ?
                    """,
                arguments: StatementArguments(types.map(\.rawValue) + [limit])
            )
            return rows.compactMap { row in
                guard let typeRaw: String = row["type"], let value: String = row["value"],
                      let type = ScreenMemoryEntityType(rawValue: typeRaw) else { return nil }
                return ScreenMemoryEntity(type: type, value: value)
            }
        }
    }

    /// 内容变化通知（非主线程安全，通知会自动切到订阅者指定队列）。
    nonisolated private static func notifyChange() {
        NotificationCenter.default.post(name: .screenMemoryStoreDidChange, object: nil)
    }

    /// 回写 Vision OCR 文本与轻量向量，并更新 FTS5 索引。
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

    /// 回车后立刻可查的「在 X 里」App 硬过滤：候选中存在 App 名匹配的帧才生效，否则退回关键词检索。
    nonisolated static func extractAppFilter(from rawQuery: String) -> String? {
        let patterns = [
            #"(?:在|用|来自)\s*([^\s，。；;，]{1,24}?)\s*(?:里|中|里面|当中)(?:的|搜|找|看)?"#,
            #"(?:在|用)\s*([^\s，。；;,，]{1,24})\s*(?:里|中)?(?:搜索|搜|查|找)"#,
        ]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            let range = NSRange(rawQuery.startIndex..., in: rawQuery)
            if let match = regex.firstMatch(in: rawQuery, range: range),
               let groupRange = Range(match.range(at: 1), in: rawQuery) {
                let name = String(rawQuery[groupRange]).trimmingCharacters(in: .whitespaces)
                if !name.isEmpty { return name }
            }
        }
        return nil
    }

    /// 剥离问句末尾常见疑问词（如「是多少」「怎么使用」「是什么」），提取核心检索短语以提升精确直击排序。
    nonisolated static func extractCoreSearchPhrase(from rawQuery: String) -> String {
        var phrase = rawQuery
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "?？!！。.,，"))
        let suffixes = [
            "是多少", "是什么", "怎么使用", "如何使用", "怎么用", "如何用", "怎么办",
            "有哪些", "是什么时候", "在哪里", "在哪", "是什么样", "怎么样", "怎样",
            "吗", "呢", "啊"
        ]
        for suffix in suffixes where phrase.hasSuffix(suffix) && phrase.count > suffix.count + 1 {
            phrase = String(phrase.dropLast(suffix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            break
        }
        return phrase
    }

    /// 提取查询中的强主体词（如英文技术名词 `java`/`wine`/`mysql` 等），用于防止泛化词（如「数据类型」）压过主体。
    nonisolated static func extractSubjectTokens(from rawQuery: String) -> [String] {
        let lower = rawQuery.lowercased()
        guard let regex = try? NSRegularExpression(pattern: #"[a-z][a-z0-9_+-]{1,23}"#) else { return [] }
        let range = NSRange(lower.startIndex..., in: lower)
        var seen: Set<String> = []
        var result: [String] = []
        for match in regex.matches(in: lower, range: range) {
            guard let r = Range(match.range, in: lower) else { continue }
            let token = String(lower[r])
            if ScreenMemoryTextIndex.stopWords.contains(token) || seen.contains(token) { continue }
            seen.insert(token)
            result.append(token)
        }
        return result
    }

    /// 判断查询是否显式指向代码/源码/配置文件/报错日志。
    nonisolated static func isExplicitCodeQuery(_ rawQuery: String) -> Bool {
        let lower = rawQuery.lowercased()
        let markers = [".swift", ".java", ".js", ".ts", ".py", ".go", ".rs", ".json", ".yaml", ".xml", ".log", "代码", "源码", "函数", "方法", "报错", "异常", "stack", "error"]
        return markers.contains { lower.contains($0) }
    }

    /// 识别测试源码路径（覆盖 Swift `/Tests/` 与 Java `/src/test/`、`*Tests.java`、`Test*.java` 等）。
    nonisolated static func isTestSourcePath(_ lowerPath: String) -> Bool {
        if lowerPath.contains("/tests/") || lowerPath.contains("/src/test/") { return true }
        let name = URL(fileURLWithPath: lowerPath).lastPathComponent
        if name.hasSuffix("tests.swift") || name.hasSuffix("test.swift")
            || name.hasSuffix("tests.java") || name.hasSuffix("test.java")
            || name.hasPrefix("test") && name.hasSuffix(".java")
            || name.hasPrefix("stub") || name.hasPrefix("mock") {
            return true
        }
        return false
    }

    /// 识别与当前问句高度同构的短剪贴板记录，防止「复制问句 → 剪贴板入库 → 下次检索自回声」循环。
    nonisolated static func isQueryEchoClipboard(
        frame: ScreenMemoryFrameRecord,
        rawQuery: String,
        queryTokens: Set<String>
    ) -> Bool {
        guard frame.sourceType == 2 else { return false }
        let rawText = (frame.ocrText ?? frame.windowTitle).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawText.isEmpty, rawText.count <= 64 else { return false }
        let stripSet = CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters)
        let normText = rawText.lowercased().components(separatedBy: stripSet).joined()
        let normQuery = rawQuery.lowercased().components(separatedBy: stripSet).joined()
        guard !normText.isEmpty, !normQuery.isEmpty else { return false }
        if normText == normQuery { return true }
        if (normText.count >= 4 && normQuery.contains(normText)) || (normQuery.count >= 4 && normText.contains(normQuery)) {
            return true
        }
        let clipTokens = Set(ScreenMemoryTextIndex.tokens(for: rawText))
        guard !clipTokens.isEmpty, !queryTokens.isEmpty else { return false }
        return ScreenMemoryTextIndex.jaccardSimilarity(clipTokens, queryTokens) >= 0.70
    }

    /// 混合检索：时间范围 + 主色调过滤 + 语义联想（离线词表 + AI 改写） + FTS5 关键词召回 + 向量余弦融合。
    /// 向量通道三级回退：Tier 1 本地嵌入模型（queryModelVector 非空时启用，跨同义词检索）
    /// → Tier 3 hash bucket 词袋（始终可用）→ 仅 FTS。联想命中权重（0.5/词）低于原词直击（0.8/词）。
    /// - Parameters:
    ///   - boostFrameIDs: 实体命中帧（问答管线先查实体表得到），绕过强信号门槛并加 +2.5 权重。
    ///   - ignoreTimeFilter: 放宽重检索用——去掉时间范围约束再捞一轮（时间词往往过窄误伤）。
    ///   - relaxedThresholds: 放宽重检索用——向量门槛降档（0.42→0.30 / 0.32→0.25）。
    func search(
        query: String,
        extraExpandedTerms: [String] = [],
        limit: Int = 24,
        queryModelVector: [Float]? = nil,
        boostFrameIDs: Set<String> = [],
        ignoreTimeFilter: Bool = false,
        relaxedThresholds: Bool = false,
        sourceTypes: Set<Int>? = nil
    ) throws -> [ScreenMemorySearchHit] {
        let parsed = ScreenMemoryQueryParser.parse(query)
        let queryTokens = Set(parsed.keywords)
        // 提取核心短语（剥离末尾疑问词，如「第一宇宙速度是多少」→「第一宇宙速度」），用于精确短语直击加权
        let corePhrase = Self.extractCoreSearchPhrase(from: parsed.rawQuery)
        let subjectTokens = Self.extractSubjectTokens(from: parsed.rawQuery)
        let subjectEquivalents = ScreenMemoryQueryExpansion.subjectEquivalents(for: subjectTokens)
        let effectiveSubjectTerms = Array(Set(subjectTokens + subjectEquivalents))
        let isExplicitTestQuery = parsed.rawQuery.localizedCaseInsensitiveContains("test")
            || parsed.rawQuery.contains("测试")
        let isExplicitCodeQuery = Self.isExplicitCodeQuery(parsed.rawQuery)
        let isDirectClipboardQuery = ScreenMemoryQAComposer.isDirectClipboardQuestion(parsed.rawQuery)
        // 语义联想：离线词表 + AI 改写扩展词。联想命中权重低于原词直击，避免关联噪声压过直接命中。
        let expansionTerms = ScreenMemoryQueryExpansion.associatedTerms(for: Array(queryTokens))
            .union(ScreenMemoryTextIndex.tokens(for: extraExpandedTerms.joined(separator: " ")))
            .subtracting(queryTokens)
        let allTerms = Array(queryTokens.union(expansionTerms)).filter { !$0.isEmpty }
        let queryEmbedding = LightweightTextEmbedder.embed(([query] + expansionTerms.sorted()).joined(separator: " "))

        let writer = try dbProvider()
        return try writer.read { db in
            // bigram FTS 召回：查询词用统一分词器切分，命中 searchTokens 列。
            // ORDER BY rank 让 SQLite FTS5 的 bm25 排序生效（rank 升序 = 相关性最高在前），
            // 否则行序是写入序，ftsRank 分数会失真。
            var ftsRank: [String: Int] = [:]
            var inputHitFrames: Set<String> = []
            // 1. 精准 AND 合取召回：只要核心词 >= 2（含中英混排，如 ["hashmap", "原理"]），始终优先执行。
            if queryTokens.count >= 2 {
                let focused = Array(parsed.keywords.filter { $0.count >= 2 }.prefix(3))
                if focused.count >= 2, let andExpr = ScreenMemoryTextIndex.ftsAndExpression(for: focused) {
                    let andRows = try Row.fetchAll(
                        db,
                        sql: "SELECT frameId FROM screen_memory_fts WHERE screen_memory_fts MATCH ? ORDER BY rank LIMIT 80",
                        arguments: [andExpr]
                    )
                    for (idx, row) in andRows.enumerated() {
                        if let fid: String = row["frameId"], ftsRank[fid] == nil {
                            ftsRank[fid] = idx + 1
                        }
                    }
                }
            }
            // 2. 主体词 + 跨语言同义词召回（如 hashmap / 哈希表 / 散列表），防止泛化 OR 词挤掉主体文档。
            if !effectiveSubjectTerms.isEmpty, let subjExpr = ScreenMemoryTextIndex.ftsExpression(for: effectiveSubjectTerms) {
                let baseRank = ftsRank.count
                let subjRows = try Row.fetchAll(
                    db,
                    sql: "SELECT frameId FROM screen_memory_fts WHERE screen_memory_fts MATCH ? ORDER BY rank LIMIT 100",
                    arguments: [subjExpr]
                )
                for (idx, row) in subjRows.enumerated() {
                    if let fid: String = row["frameId"], ftsRank[fid] == nil {
                        ftsRank[fid] = baseRank + idx + 1
                    }
                }
            }

            if let ftsExpr = ScreenMemoryTextIndex.ftsExpression(for: allTerms) {
                let baseRank = ftsRank.count
                let rows = try Row.fetchAll(
                    db,
                    sql: "SELECT frameId FROM screen_memory_fts WHERE screen_memory_fts MATCH ? ORDER BY rank LIMIT 160",
                    arguments: [ftsExpr]
                )
                for (idx, row) in rows.enumerated() {
                    if let fid: String = row["frameId"], ftsRank[fid] == nil {
                        ftsRank[fid] = baseRank + idx + 1
                    }
                }
                // 用户亲手输入的文字单独召回（权重更高）。
                let inputRows = try Row.fetchAll(
                    db,
                    sql: "SELECT frameId FROM screen_memory_fts WHERE inputText MATCH ? ORDER BY rank LIMIT 80",
                    arguments: [ftsExpr]
                )
                for row in inputRows {
                    if let fid: String = row["frameId"] { inputHitFrames.insert(fid) }
                }
            }

            // 候选帧加载（带来源、时间与颜色过滤；放宽重检索时去掉时间约束）
            func applyFilters(_ base: QueryInterfaceRequest<ScreenMemoryFrameRecord>) -> QueryInterfaceRequest<ScreenMemoryFrameRecord> {
                var req = base
                if let sourceTypes, !sourceTypes.isEmpty {
                    req = req.filter(sourceTypes.contains(Column("sourceType")))
                }
                if !ignoreTimeFilter {
                    if let start = parsed.startTime {
                        req = req.filter(Column("capturedAt") >= start)
                    }
                    if let end = parsed.endTime {
                        req = req.filter(Column("capturedAt") <= end)
                    }
                }
                if let color = parsed.colorFilter {
                    req = req.filter(Column("dominantColors").like("%\(color)%"))
                }
                return req
            }

            var candidates = try applyFilters(ScreenMemoryFrameRecord.order(Column("capturedAt").desc)).limit(300).fetchAll(db)
            // Tier 1 全库 Top-K 语义向量召回：突破「仅最新 300 帧」限制，让历史文档也能凭语义命中。
            let semanticThreshold = relaxedThresholds ? 0.30 : 0.42
            var modelVectors: [String: [Float]] = [:]
            var frameModelSims: [String: Float] = [:]
            var semanticTopIDs: Set<String> = []
            if let qv = queryModelVector, qv.count == ScreenMemorySemanticEmbedder.embeddingDim {
                var topMatches: [(id: String, sim: Float)] = []
                let rows = try Row.fetchCursor(
                    db,
                    sql: "SELECT frameId, vector FROM screen_memory_vectors WHERE modelTag = ?",
                    arguments: [ScreenMemorySemanticEmbedder.modelTag]
                )
                while let row = try rows.next() {
                    guard let fid: String = row["frameId"],
                          let blob: Data = row["vector"],
                          let vec = ScreenMemoryVectorCodec.decode(blob) else { continue }
                    let sim = ScreenMemoryVectorCodec.cosine(qv, vec)
                    modelVectors[fid] = vec
                    frameModelSims[fid] = sim
                    if sim >= Float(semanticThreshold) {
                        topMatches.append((fid, sim))
                    }
                }
                if topMatches.count > 40 {
                    topMatches.sort { $0.sim > $1.sim }
                    semanticTopIDs = Set(topMatches.prefix(40).map(\.id))
                } else {
                    semanticTopIDs = Set(topMatches.map(\.id))
                }
            }

            // 解除 300 帧截断：把 FTS / 输入命中 / 实体命中 / 全库向量 Top-40 中超出最新 300 帧的历史记录与旧文件并入候选。
            let loadedIDs = Set(candidates.map(\.id))
            let extraIDs = Set(ftsRank.keys)
                .union(inputHitFrames)
                .union(boostFrameIDs)
                .union(semanticTopIDs)
                .subtracting(loadedIDs)
            if !extraIDs.isEmpty {
                let extraFrames = try applyFilters(ScreenMemoryFrameRecord.filter(extraIDs.contains(Column("id")))).fetchAll(db)
                candidates.append(contentsOf: extraFrames)
            }

            // 「在 X 里」显式 App 过滤：候选里存在 App 名匹配的帧才硬过滤，避免误伤。
            if let appFilter = Self.extractAppFilter(from: parsed.rawQuery) {
                let filtered = candidates.filter { $0.appName.localizedCaseInsensitiveContains(appFilter) }
                if !filtered.isEmpty { candidates = filtered }
            }

            let sessionIDs = Set(candidates.compactMap(\.sessionId))
            var sessionMap: [String: ScreenMemorySessionRecord] = [:]
            if !sessionIDs.isEmpty {
                let sessions = try ScreenMemorySessionRecord.filter(sessionIDs.contains(Column("id"))).fetchAll(db)
                for s in sessions { sessionMap[s.id] = s }
            }

            var scored: [ScreenMemorySearchHit] = []
            let vectorThreshold = relaxedThresholds ? 0.25 : 0.32

            // 第一遍：只对强信号预筛通过的帧做分词（FTS 召回 / 输入命中 / 向量过门槛）。
            // 逐帧现场 bigram 分词是检索里最重的 CPU 开销，300 帧全量切没有意义——
            // 未通过预筛的帧除非直击/近似命中（需要 token）才可能过 guard，见下方回退。
            func combinedTokens(for frame: ScreenMemoryFrameRecord) -> Set<String> {
                let session = frame.sessionId.flatMap { sessionMap[$0] }
                let urlText = (frame.urlOrPath?.removingPercentEncoding ?? frame.urlOrPath) ?? ""
                let combinedText = [
                    frame.ocrText ?? "", frame.inputText ?? "",
                    frame.appName, frame.windowTitle, session?.summary ?? "", session?.expandedTags ?? "",
                    urlText,
                ].joined(separator: "\n")
                return Set(ScreenMemoryTextIndex.tokens(for: combinedText))
            }

            var frameTokenSets: [String: Set<String>] = [:]
            var tokenDictionary: Set<String> = []
            var prefilteredIDs: Set<String> = []
            for frame in candidates {
                let vecSim = LightweightTextEmbedder.cosineSimilarity(queryEmbedding, frame.embedding)
                let modelSim = frameModelSims[frame.id]
                let hasStrongSignal = inputHitFrames.contains(frame.id) || ftsRank[frame.id] != nil || vecSim >= vectorThreshold
                    || (modelSim.map { $0 >= Float(semanticThreshold) } ?? false)
                if hasStrongSignal {
                    let tokens = combinedTokens(for: frame)
                    frameTokenSets[frame.id] = tokens
                    tokenDictionary.formUnion(tokens)
                    prefilteredIDs.insert(frame.id)
                }
            }
            // 预筛一无所获但有查询词：回退全量分词，保住「只有直击/近似命中」的边缘场景
            // （如 FTS LIMIT 截断后靠关键词兜底的帧），行为与旧实现一致。
            if prefilteredIDs.isEmpty && !allTerms.isEmpty {
                for frame in candidates {
                    let tokens = combinedTokens(for: frame)
                    frameTokenSets[frame.id] = tokens
                    tokenDictionary.formUnion(tokens)
                }
            }

            // 查询词没有精确命中任何帧时才做近似匹配（搜 gem 命中 gemini、打错 gemni 也能命中），
            // 权重 0.55/0.45 低于精确命中 0.8，直击优先级不变。
            var approximateWeights: [String: Double] = [:]
            for token in queryTokens where !tokenDictionary.contains(token) {
                for match in ScreenMemoryTextIndex.approximateMatches(for: token, in: tokenDictionary) {
                    approximateWeights[match.token] = max(approximateWeights[match.token] ?? 0, match.weight)
                }
            }

            for frame in candidates {
                if !allTerms.isEmpty, !isDirectClipboardQuery,
                   Self.isQueryEchoClipboard(frame: frame, rawQuery: parsed.rawQuery, queryTokens: queryTokens) {
                    continue
                }
                let session = frame.sessionId.flatMap { sessionMap[$0] }
                let ftsHit = ftsRank[frame.id]
                let inputHit = inputHitFrames.contains(frame.id)
                let vecSim = LightweightTextEmbedder.cosineSimilarity(queryEmbedding, frame.embedding)

                let frameTokens = frameTokenSets[frame.id] ?? []
                let directMatches = queryTokens.filter { frameTokens.contains($0) }
                let expansionMatches = expansionTerms.filter { frameTokens.contains($0) }
                let modelSim = frameModelSims[frame.id]
                var fuzzyWeight = 0.0
                var fuzzyCount = 0
                if !approximateWeights.isEmpty {
                    for frameToken in frameTokens {
                        if let weight = approximateWeights[frameToken] {
                            fuzzyWeight += weight
                            fuzzyCount += 1
                        }
                    }
                }

                // 空查询 = 时间轴浏览模式：不过滤，按 capturedAt 排序直接展示最新帧。
                // 有查询时才要求命中信号，避免低置信向量噪声；实体命中帧（问答实体表直查）直接放行。
                if !allTerms.isEmpty {
                    guard inputHit || ftsHit != nil || directMatches.count > 0 || expansionMatches.count > 0 || fuzzyCount > 0 || vecSim >= vectorThreshold
                        || (modelSim.map { $0 >= Float(semanticThreshold) } ?? false)
                        || boostFrameIDs.contains(frame.id) else { continue }
                }

                var score = 0.0
                var reason = "时间轴"
                var source: String? = nil
                if boostFrameIDs.contains(frame.id) {
                    // 实体表直查命中（如问「和谁聊过天」先查到联系人吴林鑫）：
                    // 权重高于联想、与「你输入过」同量级以下，保证实体帧稳定进入证据。
                    score += 2.5
                    reason = "实体命中"
                }
                if inputHit {
                    score += 4.0
                    reason = "你输入过"
                    source = "input"
                }
                if let r = ftsHit {
                    score += 1.0 / Double(20 + r) * 30.0
                    if reason == "时间轴" { reason = "文字命中" }
                }
                if directMatches.count > 0 {
                    score += Double(directMatches.count) * 0.8
                    let coverage = Double(directMatches.count) / Double(max(1, queryTokens.count))
                    score += coverage * 2.5
                    if queryTokens.count >= 2 && directMatches.count == queryTokens.count {
                        score += 2.5
                    }
                    if reason == "时间轴" { reason = "关键词命中" }
                }
                if corePhrase.count >= 2 {
                    let haystack = [frame.windowTitle, frame.ocrText ?? "", frame.inputText ?? ""].joined(separator: "\n")
                    if haystack.localizedCaseInsensitiveContains(corePhrase) {
                        score += 6.0
                        if reason == "时间轴" { reason = "文字命中" }
                    }
                }
                if !effectiveSubjectTerms.isEmpty {
                    let searchable = [frame.windowTitle, frame.urlOrPath ?? "", frame.ocrText ?? "", frame.inputText ?? ""]
                        .joined(separator: "\n")
                        .lowercased()
                    let matchedPrimarySubjects = subjectTokens.filter { searchable.contains($0) }.count
                    let matchedAnySubject = effectiveSubjectTerms.contains { searchable.contains($0) }
                    if matchedPrimarySubjects == subjectTokens.count && !subjectTokens.isEmpty {
                        score += 4.0
                    } else if matchedAnySubject {
                        score += 2.8
                    } else {
                        // 查询带有明确英文/技术主体词（如 java），完全不含该主体词及同义词的记录大幅降权
                        score *= 0.25
                    }

                    let titleAndName = ([frame.windowTitle, frame.urlOrPath.map { URL(fileURLWithPath: $0).deletingPathExtension().lastPathComponent } ?? ""])
                        .joined(separator: " ")
                        .lowercased()
                    if effectiveSubjectTerms.contains(where: { titleAndName.contains($0) }) {
                        score += 3.0
                    }
                }
                if fuzzyCount > 0 {
                    score += fuzzyWeight
                    if reason == "时间轴" { reason = "关键词命中" }
                }
                if expansionMatches.count > 0 {
                    // 联想命中（如搜 ai 命中含 gemini 的帧）：单独权重，不与直击混淆。
                    score += Double(expansionMatches.count) * 0.5
                    if reason == "时间轴" { reason = "语义关联" }
                }
                if let sim = modelSim, sim >= Float(semanticThreshold) {
                    // Tier 1 语义命中（如搜「打车软件」命中只有「滴滴」的画面）：
                    // 0.42 门槛经评测集标定，贡献权重与直击同量级。
                    score += Double((sim - Float(semanticThreshold))) * 6.0
                    if reason == "时间轴" { reason = "语义命中" }
                }
                if vecSim >= vectorThreshold {
                    score += (vecSim - vectorThreshold) * 2.0
                    if source == nil { source = "ocr" }
                }
                if frame.sourceType == 1, let path = frame.urlOrPath {
                    let ext = URL(fileURLWithPath: path).pathExtension.lowercased()
                    let lowerPath = path.lowercased()
                    if lowerPath.hasSuffix(".min.js") || lowerPath.hasSuffix(".min.css")
                        || lowerPath.hasSuffix(".bundle.js") || ext == "log" {
                        score *= 0.15
                    } else if !isExplicitTestQuery && Self.isTestSourcePath(lowerPath) {
                        score *= 0.25
                    } else if ScreenMemoryFileIndexer.documentExtensions.contains(ext) {
                        score *= 1.35
                    } else if !isExplicitCodeQuery && ScreenMemoryFileIndexer.codeAndConfigExtensions.contains(ext) {
                        score *= 0.45
                    }
                }
                if frame.captureIntent == 1 || frame.captureIntent == 4 { score += 0.3 }
                if parsed.colorFilter != nil { score += 0.35 }
                if allTerms.isEmpty {
                    score = frame.capturedAt / 1_000_000_000.0
                } else if !(!ignoreTimeFilter && parsed.isExplicitHistoricalTime) {
                    // 新近度加成：画面/剪贴板以 6 小时为尺度最多 +1.2；知识类文档大幅弱化近因，避免刚编辑的源码顶掉老笔记。
                    let ageHours = max(0, (Date().timeIntervalSince1970 - frame.capturedAt) / 3600)
                    if frame.sourceType == 1 {
                        score += 0.25 * exp(-ageHours / 24)
                    } else {
                        score += 1.2 * exp(-ageHours / 6)
                    }
                }

                let snippetTerms = allTerms + Array(approximateWeights.keys.prefix(20))
                let snippet = ScreenMemoryTextIndex.matchedSnippet(
                    in: frame.inputText.map { "你输入：\($0)\n" + (frame.ocrText ?? "") } ?? frame.ocrText,
                    matching: snippetTerms
                )

                scored.append(ScreenMemorySearchHit(
                    frame: frame,
                    sessionSummary: session?.summary,
                    expandedTags: session?.expandedTags,
                    score: score,
                    matchReason: reason,
                    matchedSnippet: snippet,
                    matchSource: source,
                    groupedCount: 0
                ))
            }

            // 宽松兜底：严格信号一无所获时（OCR 识别误差、生僻查询词、查询词与画面零词面重叠），
            // 降向量门槛再捞一次，标「语义相近」，让用户至少看到相近画面而不是空结果。
            if scored.isEmpty && !allTerms.isEmpty {
                let relaxedThreshold = 0.22
                for frame in candidates {
                    // Tier 1 模型向量放宽到 0.35（bge 无关句对典型 < 0.3）。
                    if let sim = frameModelSims[frame.id], sim >= 0.35 {
                        let session = frame.sessionId.flatMap { sessionMap[$0] }
                        let ageHours = max(0, (Date().timeIntervalSince1970 - frame.capturedAt) / 3600)
                        let score = Double(sim - 0.35) * 4.0 + 1.2 * exp(-ageHours / 6)
                        scored.append(ScreenMemorySearchHit(
                            frame: frame,
                            sessionSummary: session?.summary,
                            expandedTags: session?.expandedTags,
                            score: score,
                            matchReason: "语义相近",
                            matchedSnippet: ScreenMemoryTextIndex.matchedSnippet(
                                in: frame.ocrText, matching: Array(queryTokens)),
                            matchSource: nil,
                            groupedCount: 0
                        ))
                        continue
                    }
                    let vecSim = LightweightTextEmbedder.cosineSimilarity(queryEmbedding, frame.embedding)
                    guard vecSim >= relaxedThreshold else { continue }
                    let session = frame.sessionId.flatMap { sessionMap[$0] }
                    let ageHours = max(0, (Date().timeIntervalSince1970 - frame.capturedAt) / 3600)
                    let score = (vecSim - relaxedThreshold) * 2.0 + 1.2 * exp(-ageHours / 6)
                    scored.append(ScreenMemorySearchHit(
                        frame: frame,
                        sessionSummary: session?.summary,
                        expandedTags: session?.expandedTags,
                        score: score,
                        matchReason: "语义相近",
                        matchedSnippet: ScreenMemoryTextIndex.matchedSnippet(
                            in: frame.ocrText, matching: Array(queryTokens)),
                        matchSource: nil,
                        groupedCount: 0
                    ))
                }
            }

            // 最终兜底：字面、近似与向量全部无命中（查询词与所有画面零重叠，如生僻查询或
            // 识别失败帧）时，退回最近画面列表并如实标注——绝不给用户空白结果页。
            if scored.isEmpty && !allTerms.isEmpty {
                for frame in candidates.prefix(limit) {
                    scored.append(ScreenMemorySearchHit(
                        frame: frame,
                        sessionSummary: sessionMap[frame.sessionId ?? ""]?.summary,
                        expandedTags: sessionMap[frame.sessionId ?? ""]?.expandedTags,
                        score: frame.capturedAt / 1_000_000_000.0,
                        matchReason: "暂无直接命中",
                        matchedSnippet: nil,
                        matchSource: nil,
                        groupedCount: 0
                    ))
                }
            }

            // 若查询带有明确的英文/技术主体词（如 hashmap），且命中结果中已有包含该主体词或跨语言同义词的记录，
            // 则过滤掉完全不含任何主体词的噪音记录，避免无关文档污染问答上下文。
            if !effectiveSubjectTerms.isEmpty && !scored.isEmpty {
                func matchesAnySubject(_ hit: ScreenMemorySearchHit) -> Bool {
                    let haystack = [
                        hit.frame.windowTitle,
                        hit.frame.urlOrPath ?? "",
                        hit.frame.ocrText ?? "",
                        hit.frame.inputText ?? ""
                    ].joined(separator: "\n").lowercased()
                    return effectiveSubjectTerms.contains { haystack.contains($0) }
                }
                let subjectMatched = scored.filter(matchesAnySubject)
                if !subjectMatched.isEmpty {
                    scored = subjectMatched
                }
            }

            scored.sort { lhs, rhs in
                if lhs.score != rhs.score { return lhs.score > rhs.score }
                return lhs.frame.capturedAt > rhs.frame.capturedAt
            }

            // MMR 去冗余：同文件多分块、同屏幕会话、高度重叠文本分别精确折叠到对应的代表帧。
            var result: [ScreenMemorySearchHit] = []
            var keptTokens: [Set<String>] = []
            var keptFilePaths: [String: Int] = [:]
            func foldIntoResult(at targetIndex: Int, from duplicate: ScreenMemorySearchHit) {
                result[targetIndex] = ScreenMemorySearchHit(
                    frame: result[targetIndex].frame,
                    sessionSummary: result[targetIndex].sessionSummary,
                    expandedTags: result[targetIndex].expandedTags,
                    score: max(result[targetIndex].score, duplicate.score),
                    matchReason: result[targetIndex].matchReason,
                    matchedSnippet: result[targetIndex].matchedSnippet,
                    matchSource: result[targetIndex].matchSource,
                    groupedCount: result[targetIndex].groupedCount + 1
                )
            }
            for hit in scored {
                if hit.frame.sourceType == 1,
                   let path = hit.frame.urlOrPath?.lowercased(), !path.isEmpty,
                   let existingIdx = keptFilePaths[path] {
                    foldIntoResult(at: existingIdx, from: hit)
                    continue
                }

                let text = [hit.frame.inputText ?? "", hit.frame.ocrText ?? ""].joined(separator: " ")
                let tokens = Set(ScreenMemoryTextIndex.tokens(for: text))

                if hit.frame.sourceType == 0, let sid = hit.frame.sessionId, !sid.isEmpty,
                   let sessionIdx = result.lastIndex(where: {
                       $0.frame.sourceType == 0 && $0.frame.sessionId == sid && abs($0.frame.capturedAt - hit.frame.capturedAt) < 180
                   }) {
                    foldIntoResult(at: sessionIdx, from: hit)
                    continue
                }

                var bestMatchIdx: Int?
                var bestRedundancy = 0.0
                for (idx, kept) in keptTokens.enumerated() {
                    let sameSource = result[idx].frame.sourceType == hit.frame.sourceType
                    // 短文本（token < 8）且跨来源不做内容吞噬，防止 2-token 剪贴板吞掉长文档
                    guard sameSource || (tokens.count >= 8 && kept.count >= 8) else { continue }
                    let sim = ScreenMemoryTextIndex.jaccardSimilarity(tokens, kept)
                    if sim > bestRedundancy {
                        bestRedundancy = sim
                        bestMatchIdx = idx
                    }
                }
                if bestRedundancy > 0.72, let matchIdx = bestMatchIdx {
                    foldIntoResult(at: matchIdx, from: hit)
                    continue
                }

                let newIndex = result.count
                result.append(hit)
                keptTokens.append(tokens)
                if hit.frame.sourceType == 1, let path = hit.frame.urlOrPath?.lowercased(), !path.isEmpty {
                    keptFilePaths[path] = newIndex
                }
                if result.count >= limit { break }
            }
            return result
        }
    }

    /// 立即抹除最近 N 分钟的屏幕记忆与对应图片文件。
    @discardableResult
    func eraseRecent(minutes: Int) throws -> Int {
        let cutoff = Date().timeIntervalSince1970 - Double(max(1, minutes) * 60)
        let writer = try dbProvider()
        var pathsToDelete: [String] = []
        let deletedCount = try writer.write { db -> Int in
            let frames = try ScreenMemoryFrameRecord
                .filter(Column("capturedAt") >= cutoff)
                .fetchAll(db)
            // 文件/剪贴板条目没有图片文件（imageRelPath 为空），不能进文件删除列表。
            pathsToDelete = frames.map(\.imageRelPath).filter { !$0.isEmpty }
            for frame in frames {
                try db.execute(sql: "DELETE FROM screen_memory_fts WHERE frameId = ?", arguments: [frame.id])
                try db.execute(sql: "DELETE FROM screen_memory_vectors WHERE frameId = ?", arguments: [frame.id])
                try db.execute(sql: "DELETE FROM memory_entities WHERE frameId = ?", arguments: [frame.id])
            }
            let count = try ScreenMemoryFrameRecord.filter(Column("capturedAt") >= cutoff).deleteAll(db)
            _ = try ScreenMemorySessionRecord.filter(Column("startedAt") >= cutoff).deleteAll(db)
            return count
        }

        let fm = FileManager.default
        for rel in pathsToDelete {
            let url = Self.framesDirectory.appendingPathComponent(rel)
            try? fm.removeItem(at: url)
        }
        Self.notifyChange()
        return deletedCount
    }

    /// 分层滚动清理（v3）：
    /// - L1 画面原图（retentionDays，默认 7 天）：仅清理 sourceType==0 过期画面的加密 HEIC；含用户手打 inputText 的帧保留纯文本记录，纯视觉旧帧删帧但保留 L2 会话摘要与实体；
    /// - L2 会话摘要与实体（sessionRetentionDays，默认 180 天）：独立淘汰超期会话与过期实体；
    /// - 文件索引（sourceType==1）与 L3 个人知识库（memory_facts）绝不按时间误删。
    func pruneExpired(
        retentionDays: Int = 7,
        sessionRetentionDays: Int = 180,
        maxDiskBytes: Int64 = 2 * 1024 * 1024 * 1024
    ) throws {
        let now = Date().timeIntervalSince1970
        let frameCutoff = now - Double(max(1, retentionDays) * 86_400)
        let sessionCutoff = now - Double(max(retentionDays, sessionRetentionDays) * 86_400)
        let writer = try dbProvider()
        var stalePaths: [String] = []
        try writer.write { db in
            let expiredVisual = try ScreenMemoryFrameRecord
                .filter(Column("sourceType") == 0 && Column("capturedAt") < frameCutoff)
                .fetchAll(db)
            stalePaths = expiredVisual.map(\.imageRelPath).filter { !$0.isEmpty }
            for frame in expiredVisual {
                let hasInput = !(frame.inputText?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
                if hasInput {
                    if !frame.imageRelPath.isEmpty {
                        try db.execute(
                            sql: "UPDATE screen_memory_frames SET imageRelPath = '' WHERE id = ?",
                            arguments: [frame.id]
                        )
                    }
                } else {
                    try db.execute(sql: "DELETE FROM screen_memory_fts WHERE frameId = ?", arguments: [frame.id])
                    try db.execute(sql: "DELETE FROM screen_memory_vectors WHERE frameId = ?", arguments: [frame.id])
                    try db.execute(sql: "DELETE FROM screen_memory_frames WHERE id = ?", arguments: [frame.id])
                }
            }
            let expiredClips = try ScreenMemoryFrameRecord
                .filter(Column("sourceType") == 2 && Column("capturedAt") < sessionCutoff)
                .fetchAll(db)
            for clip in expiredClips {
                try db.execute(sql: "DELETE FROM screen_memory_fts WHERE frameId = ?", arguments: [clip.id])
                try db.execute(sql: "DELETE FROM screen_memory_vectors WHERE frameId = ?", arguments: [clip.id])
                try db.execute(sql: "DELETE FROM memory_entities WHERE frameId = ?", arguments: [clip.id])
                try db.execute(sql: "DELETE FROM screen_memory_frames WHERE id = ?", arguments: [clip.id])
            }
            _ = try ScreenMemorySessionRecord.filter(Column("endedAt") < sessionCutoff).deleteAll(db)
            try db.execute(sql: "DELETE FROM memory_entities WHERE createdAt < ?", arguments: [sessionCutoff])
        }
        let fm = FileManager.default
        for rel in stalePaths {
            try? fm.removeItem(at: Self.framesDirectory.appendingPathComponent(rel))
        }

        // 若目录总大小仍超上限，按修改时间从旧到新清理
        let files = (try? fm.contentsOfDirectory(
            at: Self.framesDirectory,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        var sized: [(url: URL, size: Int64, date: Date)] = files.compactMap { url in
            guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]) else { return nil }
            return (url, Int64(values.fileSize ?? 0), values.contentModificationDate ?? .distantPast)
        }
        var total = sized.reduce(0) { $0 + $1.size }
        if total > maxDiskBytes {
            sized.sort { $0.date < $1.date }
            for item in sized where total > maxDiskBytes {
                try? fm.removeItem(at: item.url)
                total -= item.size
            }
        }
    }

    private func upsertFTS(_ db: Database, frame: ScreenMemoryFrameRecord, summary: String?, expandedTags: String?) throws {
        try Self.upsertFTSStatic(db, frame: frame, summary: summary, expandedTags: expandedTags)
    }

    /// 帧写入/删除走的串行后台队列：GRDB 写事务 + FTS bigram 分词有 CPU 开销，
    /// 采集与 UI 入口都在主线程，直接同步调会卡顿。
    private static let ioQueue = DispatchQueue(label: "com.oneboard.screenmemory.io", qos: .utility)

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
    @discardableResult
    func eraseRecentAsync(minutes: Int) async throws -> Int {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Int, Error>) in
            Self.ioQueue.async { [self] in
                do {
                    let count = try eraseRecent(minutes: minutes)
                    cont.resume(returning: count)
                } catch {
                    cont.resume(throwing: error)
                }
            }
        }
    }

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
                  AND f.id NOT IN (SELECT frameId FROM screen_memory_vectors WHERE modelTag = ?)
                ORDER BY CASE WHEN f.sourceType = 1 THEN 0 ELSE 1 END ASC, f.capturedAt DESC
                LIMIT ?
                """, arguments: [ScreenMemorySemanticEmbedder.modelTag, limit])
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

    /// 检索异步入口：先取查询向量（Tier 1，模型未装返回 nil 自动回退 hash bucket），再走融合评分。
    func searchAsync(
        query: String,
        extraExpandedTerms: [String] = [],
        limit: Int = 24,
        boostFrameIDs: Set<String> = [],
        sourceTypes: Set<Int>? = nil
    ) async throws -> [ScreenMemorySearchHit] {
        let queryVector = await ScreenMemorySemanticEmbedder.shared.embedQuery(query)
        return try search(
            query: query,
            extraExpandedTerms: extraExpandedTerms,
            limit: limit,
            queryModelVector: queryVector,
            boostFrameIDs: boostFrameIDs,
            sourceTypes: sourceTypes
        )
    }

    /// 问答管线的放宽重检索：严格条件没找到时，去时间过滤 + 降向量门槛再试一轮，
    /// 而不是直接进「没找到」。返回 (结果, 是否来自放宽轮)。
    func searchRelaxedAsync(
        query: String,
        extraExpandedTerms: [String] = [],
        limit: Int = 24,
        boostFrameIDs: Set<String> = [],
        sourceTypes: Set<Int>? = nil
    ) async throws -> (hits: [ScreenMemorySearchHit], usedRelaxed: Bool) {
        let queryVector = await ScreenMemorySemanticEmbedder.shared.embedQuery(query)
        let strict = try search(
            query: query,
            extraExpandedTerms: extraExpandedTerms,
            limit: limit,
            queryModelVector: queryVector,
            boostFrameIDs: boostFrameIDs,
            sourceTypes: sourceTypes
        )
        // 「暂无直接命中」= 兜底最近画面，等价于没找到，同样值得放宽再试。
        let strictFound = strict.contains { $0.matchReason != "暂无直接命中" }
        guard !strictFound else { return (strict, false) }
        let relaxed = try search(
            query: query,
            extraExpandedTerms: extraExpandedTerms,
            limit: limit,
            queryModelVector: queryVector,
            boostFrameIDs: boostFrameIDs,
            ignoreTimeFilter: true,
            relaxedThresholds: true,
            sourceTypes: sourceTypes
        )
        let relaxedFound = relaxed.contains { $0.matchReason != "暂无直接命中" }
        return relaxedFound ? (relaxed, true) : (strict, false)
    }

    /// 写入用户亲手输入的文字（输入触发采集），落盘前过脱敏，并刷新索引。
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
    func saveClipboardMemoryFrame(text: String, title: String, sourceAppBundleID: String?, capturedAt: TimeInterval) throws {
        let writer = try dbProvider()
        try writer.write { db in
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
        }
        Self.notifyChange()
    }

    // MARK: - 细粒度遗忘（单条 / 按应用 / 单文件，严格级联清理）

    func deleteFrame(id: String) throws {
        let writer = try dbProvider()
        var imageRelPath: String? = nil
        try writer.write { db in
            if let frame = try ScreenMemoryFrameRecord.fetchOne(db, key: id) {
                imageRelPath = frame.imageRelPath.isEmpty ? nil : frame.imageRelPath
            }
            try db.execute(sql: "DELETE FROM screen_memory_fts WHERE frameId = ?", arguments: [id])
            try db.execute(sql: "DELETE FROM screen_memory_vectors WHERE frameId = ?", arguments: [id])
            try db.execute(sql: "DELETE FROM memory_entities WHERE frameId = ?", arguments: [id])
            try db.execute(sql: "DELETE FROM screen_memory_frames WHERE id = ?", arguments: [id])
        }
        if let rel = imageRelPath {
            try? FileManager.default.removeItem(at: Self.framesDirectory.appendingPathComponent(rel))
        }
        Self.notifyChange()
    }

    func deleteFrameAsync(id: String) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            Self.ioQueue.async { [self] in
                do {
                    try deleteFrame(id: id)
                    cont.resume()
                } catch {
                    cont.resume(throwing: error)
                }
            }
        }
    }

    @discardableResult
    func eraseByApp(bundleID: String) throws -> Int {
        guard !bundleID.isEmpty else { return 0 }
        let writer = try dbProvider()
        var pathsToDelete: [String] = []
        let deleted = try writer.write { db -> Int in
            let frames = try ScreenMemoryFrameRecord.filter(Column("appBundleID") == bundleID).fetchAll(db)
            pathsToDelete = frames.map(\.imageRelPath).filter { !$0.isEmpty }
            for frame in frames {
                try db.execute(sql: "DELETE FROM screen_memory_fts WHERE frameId = ?", arguments: [frame.id])
                try db.execute(sql: "DELETE FROM screen_memory_vectors WHERE frameId = ?", arguments: [frame.id])
                try db.execute(sql: "DELETE FROM memory_entities WHERE frameId = ?", arguments: [frame.id])
            }
            let count = try ScreenMemoryFrameRecord.filter(Column("appBundleID") == bundleID).deleteAll(db)
            _ = try ScreenMemorySessionRecord.filter(Column("appBundleID") == bundleID).deleteAll(db)
            return count
        }
        for rel in pathsToDelete {
            try? FileManager.default.removeItem(at: Self.framesDirectory.appendingPathComponent(rel))
        }
        Self.notifyChange()
        return deleted
    }

    @discardableResult
    func eraseByAppAsync(bundleID: String) async throws -> Int {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Int, Error>) in
            Self.ioQueue.async { [self] in
                do {
                    let count = try eraseByApp(bundleID: bundleID)
                    cont.resume(returning: count)
                } catch {
                    cont.resume(throwing: error)
                }
            }
        }
    }

    /// 统计已记录的画面来源应用列表（按记录条数倒序，供「按应用批量遗忘」选择）。
    func recordedApps(limit: Int = 50) throws -> [(bundleID: String, appName: String, count: Int)] {
        let writer = try dbProvider()
        return try writer.read { db in
            let rows = try Row.fetchAll(
                db,
                sql: """
                    SELECT appBundleID, appName, COUNT(*) AS cnt
                    FROM screen_memory_frames
                    WHERE sourceType = 0 AND appBundleID != ''
                    GROUP BY appBundleID
                    ORDER BY cnt DESC
                    LIMIT ?
                    """,
                arguments: [limit]
            )
            return rows.compactMap { row in
                guard let bid: String = row["appBundleID"], !bid.isEmpty else { return nil }
                let name: String = row["appName"] ?? bid
                let cnt: Int = row["cnt"] ?? 0
                return (bid, name, cnt)
            }
        }
    }

    func recordedAppsAsync(limit: Int = 50) async -> [(bundleID: String, appName: String, count: Int)] {
        await withCheckedContinuation { cont in
            Self.ioQueue.async { [self] in
                cont.resume(returning: (try? recordedApps(limit: limit)) ?? [])
            }
        }
    }

    func deleteFileIndex(path: String) throws {
        let writer = try dbProvider()
        try writer.write { db in
            let rows = try Row.fetchAll(
                db,
                sql: "SELECT id FROM screen_memory_frames WHERE sourceType = 1 AND urlOrPath = ?",
                arguments: [path]
            )
            for row in rows {
                guard let id: String = row["id"] else { continue }
                try db.execute(sql: "DELETE FROM screen_memory_fts WHERE frameId = ?", arguments: [id])
                try db.execute(sql: "DELETE FROM screen_memory_vectors WHERE frameId = ?", arguments: [id])
                try db.execute(sql: "DELETE FROM memory_entities WHERE frameId = ?", arguments: [id])
                try db.execute(sql: "DELETE FROM screen_memory_frames WHERE id = ?", arguments: [id])
            }
        }
        Self.notifyChange()
    }

    func deleteFileIndexAsync(path: String) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            Self.ioQueue.async { [self] in
                do {
                    try deleteFileIndex(path: path)
                    cont.resume()
                } catch {
                    cont.resume(throwing: error)
                }
            }
        }
    }

    // MARK: - 文件索引（sourceType=1，支持长文档分块）

    /// 文件路径 → 确定性帧 ID（chunk 0 保持原有 `file-<md5>` 稳定 ID，后续块追加 `#N`）。
    static func fileFrameID(path: String, chunkIndex: Int = 0) -> String {
        let digest = Insecure.MD5.hash(data: Data(path.utf8))
        let base = "file-" + digest.map { String(format: "%02x", $0) }.joined()
        return chunkIndex == 0 ? base : "\(base)#\(chunkIndex)"
    }

    /// 该路径是否已按当前 mtime 索引过（未变化直接跳过）。
    func fileFrameExists(path: String, modifiedAt: TimeInterval) throws -> Bool {
        let writer = try dbProvider()
        return try writer.read { db in
            let rows = try Row.fetchAll(
                db,
                sql: "SELECT capturedAt FROM screen_memory_frames WHERE id = ?",
                arguments: [Self.fileFrameID(path: path, chunkIndex: 0)]
            )
            guard let capturedAt: Double = rows.first?["capturedAt"] else { return false }
            return abs(capturedAt - modifiedAt) < 1.0
        }
    }

    /// 返回某文件当前已入库的分块数（用于判断旧 16 块上限截断的 PDF 是否需重扫）。
    func fileChunkCount(path: String) throws -> Int {
        let writer = try dbProvider()
        return try writer.read { db in
            try Int.fetchOne(
                db,
                sql: "SELECT COUNT(*) FROM screen_memory_frames WHERE sourceType = 1 AND urlOrPath = ?",
                arguments: [path]
            ) ?? 0
        }
    }

    /// 写入/更新文件索引条目（兼容单文本调用）。
    func saveFileFrame(path: String, fileName: String, modifiedAt: TimeInterval, text: String) throws {
        try saveFileChunks(path: path, fileName: fileName, modifiedAt: modifiedAt, chunks: [text])
    }

    /// 写入/更新文件分块索引条目（sourceType=1，无图片，ocrStatus 直接 1 免 OCR 队列）。
    func saveFileChunks(path: String, fileName: String, modifiedAt: TimeInterval, chunks: [String]) throws {
        let validChunks = chunks.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard !validChunks.isEmpty else { return }
        let writer = try dbProvider()
        try writer.write { db in
            let existingRows = try Row.fetchAll(
                db,
                sql: "SELECT id FROM screen_memory_frames WHERE sourceType = 1 AND urlOrPath = ?",
                arguments: [path]
            )
            for row in existingRows {
                guard let oldID: String = row["id"] else { continue }
                try db.execute(sql: "DELETE FROM screen_memory_fts WHERE frameId = ?", arguments: [oldID])
                try db.execute(sql: "DELETE FROM screen_memory_vectors WHERE frameId = ?", arguments: [oldID])
                try db.execute(sql: "DELETE FROM memory_entities WHERE frameId = ?", arguments: [oldID])
                try db.execute(sql: "DELETE FROM screen_memory_frames WHERE id = ?", arguments: [oldID])
            }

            let totalChunks = validChunks.count
            for (index, chunkText) in validChunks.enumerated() {
                let id = Self.fileFrameID(path: path, chunkIndex: index)
                let title = totalChunks > 1 ? "\(fileName)（片段 \(index + 1)/\(totalChunks)）" : fileName
                let frame = ScreenMemoryFrameRecord(
                    id: id,
                    capturedAt: modifiedAt,
                    sessionId: nil,
                    appBundleID: "",
                    appName: "文件",
                    windowTitle: title,
                    urlOrPath: path,
                    imageRelPath: "",
                    dominantColors: "",
                    ocrText: chunkText,
                    ocrStatus: 1,
                    embedding: LightweightTextEmbedder.embed("\(fileName)\n\(chunkText)"),
                    isEncrypted: 0,
                    inputText: nil,
                    captureIntent: 0,
                    displayID: 0,
                    sourceType: 1
                )
                try frame.insert(db)
                try Self.upsertFTSStatic(db, frame: frame, summary: nil, expandedTags: nil)
                if index == 0 {
                    let entities = ScreenMemoryEntityExtractor.extract(appName: "文件", windowTitle: fileName, urlOrPath: path)
                    if !entities.isEmpty {
                        let now = Date().timeIntervalSince1970
                        for entity in entities {
                            try db.execute(
                                sql: "INSERT INTO memory_entities(frameId, type, value, createdAt) VALUES (?, ?, ?, ?)",
                                arguments: [id, entity.type.rawValue, entity.value, now]
                            )
                        }
                    }
                }
            }
        }
        Self.notifyChange()
    }

    /// 删除已不存在于磁盘的文件索引条目（全量清单扫描轮调用）。
    /// `preservingPrefixes` 用于保护暂时断开连接的 NAS / 网络存储目录，避免离线时误删已有索引。
    func pruneFileIndex(validPaths: Set<String>, preservingPrefixes: Set<String> = []) throws -> Int {
        let normalizedPrefixes = preservingPrefixes.map { $0.hasSuffix("/") ? $0 : ($0 + "/") }
        let writer = try dbProvider()
        return try writer.write { db -> Int in
            let rows = try Row.fetchAll(
                db,
                sql: "SELECT id, urlOrPath FROM screen_memory_frames WHERE sourceType = 1"
            )
            var removed = 0
            for row in rows {
                guard let id: String = row["id"], let path: String = row["urlOrPath"] else { continue }
                if validPaths.contains(path) { continue }
                if normalizedPrefixes.contains(where: { path.hasPrefix($0) || path + "/" == $0 }) { continue }
                try db.execute(sql: "DELETE FROM screen_memory_fts WHERE frameId = ?", arguments: [id])
                try db.execute(sql: "DELETE FROM screen_memory_vectors WHERE frameId = ?", arguments: [id])
                try db.execute(sql: "DELETE FROM memory_entities WHERE frameId = ?", arguments: [id])
                try db.execute(sql: "DELETE FROM screen_memory_frames WHERE id = ?", arguments: [id])
                removed += 1
            }
            return removed
        }
    }

    /// 清理历史已入库但不再符合当前索引规则的文件帧（如压缩 JS、日志、敏感恢复码、关闭源码开关后的代码文件）。
    @discardableResult
    func pruneExcludedFileFrames(includeCodeFiles: Bool, documentExtensions: Set<String>) throws -> Int {
        let writer = try dbProvider()
        var removed = 0
        try writer.write { db in
            let rows = try Row.fetchAll(
                db,
                sql: "SELECT id, urlOrPath FROM screen_memory_frames WHERE sourceType = 1 AND urlOrPath IS NOT NULL"
            )
            for row in rows {
                guard let id: String = row["id"], let path: String = row["urlOrPath"] else { continue }
                let url = URL(fileURLWithPath: path)
                let ext = url.pathExtension.lowercased()
                let shouldRemove = ScreenMemoryFileIndexer.shouldExcludeFile(url: url)
                    || (!includeCodeFiles && !documentExtensions.contains(ext))
                guard shouldRemove else { continue }
                try db.execute(sql: "DELETE FROM screen_memory_fts WHERE frameId = ?", arguments: [id])
                try db.execute(sql: "DELETE FROM screen_memory_vectors WHERE frameId = ?", arguments: [id])
                try db.execute(sql: "DELETE FROM memory_entities WHERE frameId = ?", arguments: [id])
                try db.execute(sql: "DELETE FROM screen_memory_frames WHERE id = ?", arguments: [id])
                removed += 1
            }
        }
        if removed > 0 { Self.notifyChange() }
        return removed
    }

    /// 清理孤儿语义向量（对应帧已被删除或清理）。
    @discardableResult
    func pruneOrphanVectors() throws -> Int {
        let writer = try dbProvider()
        return try writer.write { db in
            try db.execute(sql: "DELETE FROM screen_memory_vectors WHERE frameId NOT IN (SELECT id FROM screen_memory_frames)")
            return db.changesCount
        }
    }

    /// 已索引文件统计（供「文件与范围」标签页展示）。
    func indexedFilesSummary() throws -> ScreenMemoryFileIndexSummary {
        let writer = try dbProvider()
        return try writer.read { db in
            let rows = try Row.fetchAll(
                db,
                sql: """
                    SELECT urlOrPath, COUNT(*) AS chunks, MAX(capturedAt) AS latestAt
                    FROM screen_memory_frames
                    WHERE sourceType = 1 AND urlOrPath IS NOT NULL
                    GROUP BY urlOrPath
                    """
            )
            var summary = ScreenMemoryFileIndexSummary()
            summary.totalFiles = rows.count
            var extMap: [String: Int] = [:]
            var latest: TimeInterval? = nil
            for row in rows {
                let path: String = row["urlOrPath"] ?? ""
                let chunks: Int = row["chunks"] ?? 1
                let at: Double = row["latestAt"] ?? 0
                summary.totalChunks += chunks
                let ext = URL(fileURLWithPath: path).pathExtension.lowercased()
                if !ext.isEmpty { extMap[ext, default: 0] += 1 }
                if at > (latest ?? 0) { latest = at }
            }
            summary.extensionCounts = extMap.map { ($0.key, $0.value) }.sorted { $0.count > $1.count }
            summary.latestModifiedAt = latest
            return summary
        }
    }

    func indexedFilesSummaryAsync() async -> ScreenMemoryFileIndexSummary {
        await Task.detached(priority: .userInitiated) { [self] in
            (try? indexedFilesSummary()) ?? ScreenMemoryFileIndexSummary()
        }.value
    }

    /// 列出已索引文档（按修改时间倒序，支持关键词过滤与分页）。
    /// 先走覆盖索引分组分页并取首块 ID，再仅对当前页最多 `limit` 条查 snippet，避免 `MIN(ocrText)` 全表大文本比较。
    func listIndexedFiles(query: String = "", limit: Int = 50, offset: Int = 0) throws -> [ScreenMemoryIndexedFileItem] {
        let writer = try dbProvider()
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let safeLimit = max(1, limit)
        let safeOffset = max(0, offset)
        return try writer.read { db in
            let rows: [Row]
            if trimmed.isEmpty {
                rows = try Row.fetchAll(
                    db,
                    sql: """
                        SELECT urlOrPath, COUNT(*) AS chunks, MAX(capturedAt) AS latestAt, MIN(id) AS firstId
                        FROM screen_memory_frames
                        WHERE sourceType = 1 AND urlOrPath IS NOT NULL
                        GROUP BY urlOrPath
                        ORDER BY latestAt DESC
                        LIMIT ? OFFSET ?
                        """,
                    arguments: [safeLimit, safeOffset]
                )
            } else {
                let escaped = trimmed
                    .replacingOccurrences(of: "\\", with: "\\\\")
                    .replacingOccurrences(of: "%", with: "\\%")
                    .replacingOccurrences(of: "_", with: "\\_")
                let pattern = "%\(escaped)%"
                rows = try Row.fetchAll(
                    db,
                    sql: """
                        SELECT urlOrPath, COUNT(*) AS chunks, MAX(capturedAt) AS latestAt, MIN(id) AS firstId
                        FROM screen_memory_frames
                        WHERE sourceType = 1 AND urlOrPath IS NOT NULL
                          AND (LOWER(urlOrPath) LIKE ? ESCAPE '\\' OR LOWER(COALESCE(ocrText, '')) LIKE ? ESCAPE '\\')
                        GROUP BY urlOrPath
                        ORDER BY latestAt DESC
                        LIMIT ? OFFSET ?
                        """,
                    arguments: [pattern, pattern, safeLimit, safeOffset]
                )
            }
            let firstIDs: [String] = rows.compactMap { $0["firstId"] as String? }
            var snippetByID: [String: String] = [:]
            if !firstIDs.isEmpty {
                let placeholders = firstIDs.map { _ in "?" }.joined(separator: ",")
                let snippetRows = try Row.fetchAll(
                    db,
                    sql: "SELECT id, substr(COALESCE(ocrText, ''), 1, 160) AS snippet FROM screen_memory_frames WHERE id IN (\(placeholders))",
                    arguments: StatementArguments(firstIDs)
                )
                for row in snippetRows {
                    if let id: String = row["id"] {
                        snippetByID[id] = row["snippet"] ?? ""
                    }
                }
            }
            return rows.compactMap { row in
                guard let path: String = row["urlOrPath"], !path.isEmpty else { return nil }
                let url = URL(fileURLWithPath: path)
                let firstID: String? = row["firstId"]
                let snippet = firstID.flatMap { snippetByID[$0] } ?? ""
                return ScreenMemoryIndexedFileItem(
                    path: path,
                    fileName: url.lastPathComponent,
                    fileExtension: url.pathExtension.lowercased(),
                    modifiedAt: row["latestAt"] ?? 0,
                    chunkCount: row["chunks"] ?? 1,
                    snippet: snippet
                )
            }
        }
    }

    func listIndexedFilesAsync(query: String = "", limit: Int = 50, offset: Int = 0) async -> [ScreenMemoryIndexedFileItem] {
        await Task.detached(priority: .userInitiated) { [self] in
            (try? listIndexedFiles(query: query, limit: limit, offset: offset)) ?? []
        }.value
    }

    /// 读取近期已分析的会话（供空闲期提炼个人知识库用）。
    func recentAnalyzedSessions(since: TimeInterval, limit: Int = 24) throws -> [ScreenMemorySessionRecord] {
        let writer = try dbProvider()
        return try writer.read { db in
            try ScreenMemorySessionRecord
                .filter(Column("analysisStatus") == 1 && Column("endedAt") >= since)
                .order(Column("endedAt").desc)
                .limit(limit)
                .fetchAll(db)
        }
    }

    /// 读取近期修改过的个人文档首块（供空闲期提炼文档知识用；严格排除源码、日志、README/CHANGELOG 与高敏文件）。
    func recentFileFramesForDistillation(limit: Int = 6) throws -> [ScreenMemoryFrameRecord] {
        let writer = try dbProvider()
        return try writer.read { db in
            let candidates = try ScreenMemoryFrameRecord
                .filter(Column("sourceType") == 1 && !Column("id").like("%#%"))
                .order(Column("capturedAt").desc)
                .limit(max(limit * 6, 36))
                .fetchAll(db)
            var filtered: [ScreenMemoryFrameRecord] = []
            for frame in candidates {
                guard let path = frame.urlOrPath else { continue }
                let url = URL(fileURLWithPath: path)
                let ext = url.pathExtension.lowercased()
                guard ScreenMemoryFileIndexer.documentExtensions.contains(ext) else { continue }
                guard !ScreenMemoryFileIndexer.shouldExcludeFile(url: url) else { continue }
                let lowerName = url.lastPathComponent.lowercased()
                if lowerName == "readme.md" || lowerName == "changelog.md"
                    || lowerName.contains("password") || lowerName.contains("secret") || lowerName.contains("key") {
                    continue
                }
                filtered.append(frame)
                if filtered.count >= limit { break }
            }
            return filtered
        }
    }

    // MARK: - L3 个人知识库（memory_facts）

    nonisolated private static func upsertFactFTS(_ db: Database, fact: ScreenMemoryFactRecord) throws {
        let combined = [fact.categoryEnum.displayName, fact.subject, fact.fact].joined(separator: " ")
        let tokens = ScreenMemoryTextIndex.tokens(for: combined).joined(separator: " ")
        try db.execute(sql: "DELETE FROM memory_facts_fts WHERE factId = ?", arguments: [fact.id])
        guard fact.status == "active" else { return }
        try db.execute(
            sql: """
                INSERT INTO memory_facts_fts(factId, category, subject, fact, searchTokens)
                VALUES (?, ?, ?, ?, ?)
                """,
            arguments: [fact.id, fact.category, fact.subject, fact.fact, tokens]
        )
    }

    /// 写入或合并一条长期事实：同分类+同主体且内容高度重叠时累加印证次数，避免重复堆砌。
    @discardableResult
    func upsertFact(
        category: ScreenMemoryFactCategory,
        subject: String,
        fact: String,
        sourceType: String = "session",
        sourceRefs: [String] = [],
        confidence: Double = 0.75,
        pinned: Bool = false
    ) throws -> ScreenMemoryFactRecord {
        let cleanSubject = subject.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanFact = fact.trimmingCharacters(in: .whitespacesAndNewlines)
        let now = Date().timeIntervalSince1970
        let writer = try dbProvider()
        let saved = try writer.write { db -> ScreenMemoryFactRecord in
            let existingList = try ScreenMemoryFactRecord
                .filter(Column("status") == "active" && Column("category") == category.rawValue)
                .fetchAll(db)
            if var existing = existingList.first(where: { item in
                let sameSubject = !cleanSubject.isEmpty && item.subject.lowercased() == cleanSubject.lowercased()
                let overlap = ScreenMemoryTextIndex.overlap(item.fact, cleanFact)
                return (sameSubject && overlap >= 0.45) || overlap >= 0.75
            }) {
                existing.evidenceCount += 1
                existing.lastConfirmedAt = now
                existing.confidence = min(0.99, max(existing.confidence, confidence) + 0.05)
                if cleanFact.count > existing.fact.count {
                    existing.fact = cleanFact
                }
                var refs = existing.decodedSourceRefs
                for ref in sourceRefs where !refs.contains(ref) {
                    refs.append(ref)
                }
                if let data = try? JSONEncoder().encode(Array(refs.suffix(8))),
                   let json = String(data: data, encoding: .utf8) {
                    existing.sourceRefs = json
                }
                if pinned { existing.pinned = 1 }
                try existing.update(db)
                try Self.upsertFactFTS(db, fact: existing)
                return existing
            }

            let refsJSON = (try? JSONEncoder().encode(Array(sourceRefs.prefix(8))))
                .flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
            let record = ScreenMemoryFactRecord(
                id: "fact-" + UUID().uuidString,
                category: category.rawValue,
                subject: cleanSubject.isEmpty ? category.displayName : cleanSubject,
                fact: cleanFact,
                confidence: min(0.99, max(0.1, confidence)),
                evidenceCount: 1,
                sourceType: sourceType,
                sourceRefs: refsJSON,
                pinned: pinned ? 1 : 0,
                status: "active",
                createdAt: now,
                lastConfirmedAt: now
            )
            try record.insert(db)
            try Self.upsertFactFTS(db, fact: record)
            return record
        }
        Self.notifyChange()
        return saved
    }

    func updateFact(id: String, category: ScreenMemoryFactCategory, subject: String, fact: String, pinned: Bool) throws {
        let writer = try dbProvider()
        try writer.write { db in
            guard var record = try ScreenMemoryFactRecord.fetchOne(db, key: id) else { return }
            record.category = category.rawValue
            record.subject = subject.trimmingCharacters(in: .whitespacesAndNewlines)
            record.fact = fact.trimmingCharacters(in: .whitespacesAndNewlines)
            record.pinned = pinned ? 1 : 0
            record.lastConfirmedAt = Date().timeIntervalSince1970
            try record.update(db)
            try Self.upsertFactFTS(db, fact: record)
        }
        Self.notifyChange()
    }

    func togglePinFact(id: String) throws {
        let writer = try dbProvider()
        try writer.write { db in
            guard var record = try ScreenMemoryFactRecord.fetchOne(db, key: id) else { return }
            record.pinned = record.pinned == 0 ? 1 : 0
            try record.update(db)
        }
        Self.notifyChange()
    }

    func deleteFact(id: String) throws {
        let writer = try dbProvider()
        try writer.write { db in
            try db.execute(sql: "DELETE FROM memory_facts_fts WHERE factId = ?", arguments: [id])
            try db.execute(sql: "DELETE FROM memory_facts WHERE id = ?", arguments: [id])
        }
        Self.notifyChange()
    }

    /// 清理历史误判为联系人的非真人条目（如「微信」「Gemini」等应用名）。
    func pruneNonPersonContacts() throws {
        let writer = try dbProvider()
        var deletedAny = false
        try writer.write { db in
            let personFacts = try Row.fetchAll(db, sql: "SELECT id, subject FROM memory_facts WHERE category = 'person'")
            for row in personFacts {
                guard let id: String = row["id"], let subject: String = row["subject"] else { continue }
                if ScreenMemoryEntityExtractor.isLikelyNonPersonName(subject) {
                    try db.execute(sql: "DELETE FROM memory_facts_fts WHERE factId = ?", arguments: [id])
                    try db.execute(sql: "DELETE FROM memory_facts WHERE id = ?", arguments: [id])
                    deletedAny = true
                }
            }
            let personEntities = try Row.fetchAll(db, sql: "SELECT rowid, value FROM memory_entities WHERE type = 'person'")
            for row in personEntities {
                guard let rowid: Int64 = row["rowid"], let value: String = row["value"] else { continue }
                if ScreenMemoryEntityExtractor.isLikelyNonPersonName(value) {
                    try db.execute(sql: "DELETE FROM memory_entities WHERE rowid = ?", arguments: [rowid])
                }
            }
        }
        if deletedAny { Self.notifyChange() }
    }

    /// 精确清理历史误入知识库的敏感文件（如 recovery-codes/recovery-key）、源码首行（如 import AppKit）与非真人条目。
    /// 仅清理未钉选（`pinned = 0`）的活跃条目，保留用户手动钉选或正常沉淀的个人知识。
    @discardableResult
    func prunePollutedFacts() throws -> Int {
        let writer = try dbProvider()
        var removed = 0
        let sensitiveMarkers = [
            "recovery-key", "recovery_key", "recovery-code", "recovery_code",
            "recovery-codes", "recovery_codes", "backup-code", "backup_code",
            "private-key", "private_key", "seed-phrase", "seed_phrase", ".env",
        ]
        let codeExtensions: Set<String> = ["swift", "java", "js", "ts", "tsx", "jsx", "py", "go", "rs", "log"]
        let codeLinePrefixes = ["import ", "// swift-tools-version", "package ", "#include ", "#!/", "<dependency_failed"]

        try writer.write { db in
            let rows = try Row.fetchAll(
                db,
                sql: "SELECT id, category, subject, fact, sourceRefs FROM memory_facts WHERE status = 'active' AND pinned = 0"
            )
            for row in rows {
                guard let id: String = row["id"],
                      let category: String = row["category"],
                      let subject: String = row["subject"],
                      let fact: String = row["fact"] else { continue }
                let sourceRefs: String = row["sourceRefs"] ?? ""
                let lowerSubject = subject.lowercased()
                let lowerRefs = sourceRefs.lowercased()
                let trimmedFact = fact.trimmingCharacters(in: .whitespacesAndNewlines)
                let lowerFact = trimmedFact.lowercased()

                let isSensitive = sensitiveMarkers.contains { lowerSubject.contains($0) || lowerRefs.contains($0) }
                let isNonPerson = category == "person" && ScreenMemoryEntityExtractor.isLikelyNonPersonName(subject)
                let subjectExt = URL(fileURLWithPath: lowerSubject.components(separatedBy: "（").first ?? lowerSubject).pathExtension
                let isCodeArtifact = category == "doc_knowledge" && (
                    codeExtensions.contains(subjectExt)
                    || codeLinePrefixes.contains { lowerFact.hasPrefix($0) }
                    || lowerSubject == "readme.md"
                    || lowerSubject.hasPrefix("readme.md（")
                )

                guard isSensitive || isNonPerson || isCodeArtifact else { continue }
                try db.execute(sql: "DELETE FROM memory_facts_fts WHERE factId = ?", arguments: [id])
                try db.execute(sql: "DELETE FROM memory_facts WHERE id = ?", arguments: [id])
                removed += 1
            }
        }
        if removed > 0 { Self.notifyChange() }
        return removed
    }

    /// 将已被新事实取代的旧知识标记为 superseded，并移出 FTS 检索索引。
    func supersedeFact(id: String) throws {
        let writer = try dbProvider()
        try writer.write { db in
            try db.execute(sql: "DELETE FROM memory_facts_fts WHERE factId = ?", arguments: [id])
            try db.execute(
                sql: "UPDATE memory_facts SET status = 'superseded', lastConfirmedAt = ? WHERE id = ?",
                arguments: [Date().timeIntervalSince1970, id]
            )
        }
        Self.notifyChange()
    }

    func fetchFacts(category: ScreenMemoryFactCategory? = nil, query: String = "", limit: Int = 200) throws -> [ScreenMemoryFactRecord] {
        let writer = try dbProvider()
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return try writer.read { db in
            guard try db.tableExists("memory_facts") else { return [] }
            var req = ScreenMemoryFactRecord.filter(Column("status") == "active")
            if let category {
                req = req.filter(Column("category") == category.rawValue)
            }
            let all = try req
                .order(Column("pinned").desc, Column("evidenceCount").desc, Column("lastConfirmedAt").desc)
                .limit(trimmed.isEmpty ? limit : 500)
                .fetchAll(db)
            guard !trimmed.isEmpty else { return all }
            return Array(all.filter { item in
                item.subject.lowercased().contains(trimmed)
                    || item.fact.lowercased().contains(trimmed)
                    || item.categoryEnum.displayName.contains(trimmed)
            }.prefix(limit))
        }
    }

    /// 问答与命令面板用：按问题召回最相关的个人知识事实；问「关于我」类宽泛问题时兜底返回高置信/置顶事实。
    func searchRelevantFacts(query: String, limit: Int = 6) throws -> [ScreenMemoryFactRecord] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let writer = try dbProvider()
        return try writer.read { db in
            guard try db.tableExists("memory_facts") else { return [] }
            let rawTokens = ScreenMemoryTextIndex.tokens(for: trimmed)
            let factStopwords: Set<String> = [
                "怎么", "如何", "使用", "什么", "为什么", "哪里", "哪些", "可以", "能否",
                "安装", "配置", "设置", "查看", "打开", "介绍", "说明", "指南", "方法", "步骤", "教程",
                "的", "了", "吗", "呢", "是", "在", "有", "和", "与",
                "how", "use", "using", "what", "why", "where", "when", "guide", "install"
            ]
            let focusedTokens = rawTokens.filter { !factStopwords.contains($0.lowercased()) }
            let tokens = focusedTokens.isEmpty ? rawTokens : focusedTokens
            var matchedIDs: [String] = []
            if let ftsExpr = ScreenMemoryTextIndex.ftsExpression(for: tokens) {
                let rows = try Row.fetchAll(
                    db,
                    sql: "SELECT factId FROM memory_facts_fts WHERE memory_facts_fts MATCH ? ORDER BY rank LIMIT ?",
                    arguments: [ftsExpr, limit * 2]
                )
                matchedIDs = rows.compactMap { $0["factId"] as String? }
            }
            let subjectTokens = Self.extractSubjectTokens(from: trimmed)
            var results: [ScreenMemoryFactRecord] = []
            if !matchedIDs.isEmpty {
                let fetched = try ScreenMemoryFactRecord
                    .filter(Column("status") == "active" && matchedIDs.contains(Column("id")))
                    .fetchAll(db)
                let byID = Dictionary(uniqueKeysWithValues: fetched.map { ($0.id, $0) })
                results = matchedIDs.compactMap { byID[$0] }
                if !subjectTokens.isEmpty {
                    results = results.filter { item in
                        let text = (item.subject + "\n" + item.fact).lowercased()
                        return subjectTokens.contains { text.contains($0) }
                    }
                }
            }
            let selfMarkers = ["关于我", "我平时", "我最近", "我常", "我喜欢", "我习惯", "我在做", "我的项目", "我的工作", "我是谁"]
            if results.count < limit && (selfMarkers.contains(where: { trimmed.contains($0) }) || trimmed.isEmpty) {
                let top = try ScreenMemoryFactRecord
                    .filter(Column("status") == "active")
                    .order(Column("pinned").desc, Column("evidenceCount").desc, Column("lastConfirmedAt").desc)
                    .limit(limit)
                    .fetchAll(db)
                let seen = Set(results.map(\.id))
                for item in top where !seen.contains(item.id) {
                    results.append(item)
                    if results.count >= limit { break }
                }
            }
            return Array(results.prefix(limit))
        }
    }

    func fetchFactsAsync(category: ScreenMemoryFactCategory? = nil, query: String = "", limit: Int = 200) async -> [ScreenMemoryFactRecord] {
        await withCheckedContinuation { cont in
            Self.ioQueue.async { [self] in
                cont.resume(returning: (try? fetchFacts(category: category, query: query, limit: limit)) ?? [])
            }
        }
    }

    func searchRelevantFactsAsync(query: String, limit: Int = 6) async -> [ScreenMemoryFactRecord] {
        await withCheckedContinuation { cont in
            Self.ioQueue.async { [self] in
                cont.resume(returning: (try? searchRelevantFacts(query: query, limit: limit)) ?? [])
            }
        }
    }

    func upsertFactAsync(
        category: ScreenMemoryFactCategory,
        subject: String,
        fact: String,
        sourceType: String = "manual",
        sourceRefs: [String] = [],
        confidence: Double = 0.9,
        pinned: Bool = false
    ) async throws -> ScreenMemoryFactRecord {
        try await withCheckedThrowingContinuation { cont in
            Self.ioQueue.async { [self] in
                do {
                    let saved = try upsertFact(
                        category: category,
                        subject: subject,
                        fact: fact,
                        sourceType: sourceType,
                        sourceRefs: sourceRefs,
                        confidence: confidence,
                        pinned: pinned
                    )
                    cont.resume(returning: saved)
                } catch {
                    cont.resume(throwing: error)
                }
            }
        }
    }

    func updateFactAsync(id: String, category: ScreenMemoryFactCategory, subject: String, fact: String, pinned: Bool) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            Self.ioQueue.async { [self] in
                do {
                    try updateFact(id: id, category: category, subject: subject, fact: fact, pinned: pinned)
                    cont.resume()
                } catch {
                    cont.resume(throwing: error)
                }
            }
        }
    }

    func togglePinFactAsync(id: String) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            Self.ioQueue.async { [self] in
                do {
                    try togglePinFact(id: id)
                    cont.resume()
                } catch {
                    cont.resume(throwing: error)
                }
            }
        }
    }

    func deleteFactAsync(id: String) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            Self.ioQueue.async { [self] in
                do {
                    try deleteFact(id: id)
                    cont.resume()
                } catch {
                    cont.resume(throwing: error)
                }
            }
        }
    }

    /// 导出全部活跃的 L3 个人知识库条目，供 iCloud 备份快照打包。
    func exportActiveFacts() throws -> [ScreenMemoryFactRecord] {
        let writer = try dbProvider()
        return try writer.read { db in
            guard try db.tableExists("memory_facts") else { return [] }
            return try ScreenMemoryFactRecord
                .filter(Column("status") == "active")
                .order(Column("pinned").desc, Column("lastConfirmedAt").desc)
                .fetchAll(db)
        }
    }

    /// 从 iCloud 备份恢复 L3 个人知识库条目（按 ID 合并，保留更新时间戳较新的版本并重建 FTS）。
    func importBackupFacts(_ facts: [ScreenMemoryFactRecord]) throws {
        guard !facts.isEmpty else { return }
        let writer = try dbProvider()
        try writer.write { db in
            guard try db.tableExists("memory_facts") else { return }
            for fact in facts {
                if let existing = try ScreenMemoryFactRecord.fetchOne(db, key: fact.id) {
                    if fact.lastConfirmedAt >= existing.lastConfirmedAt {
                        try fact.update(db)
                        try Self.upsertFactFTS(db, fact: fact)
                    }
                } else {
                    try fact.insert(db)
                    try Self.upsertFactFTS(db, fact: fact)
                }
            }
        }
        Self.notifyChange()
    }

    /// 仅清理 L1 加密 HEIC 回想原图释放空间；保留 L2 会话摘要、L3 个人知识库与电脑文件索引。
    @discardableResult
    func clearL1FramesOnly() throws -> (deletedFiles: Int, freedBytes: Int64) {
        let writer = try dbProvider()
        var relPaths: [String] = []
        try writer.write { db in
            let rows = try Row.fetchAll(
                db,
                sql: "SELECT imageRelPath FROM screen_memory_frames WHERE sourceType = 0 AND imageRelPath != ''"
            )
            relPaths = rows.compactMap { $0["imageRelPath"] as String? }.filter { !$0.isEmpty }
            try db.execute(sql: "UPDATE screen_memory_frames SET imageRelPath = '' WHERE sourceType = 0 AND imageRelPath != ''")
        }

        let fm = FileManager.default
        var deletedFiles = 0
        var freedBytes: Int64 = 0
        var handled = Set<String>()

        for rel in relPaths {
            let url = Self.framesDirectory.appendingPathComponent(rel)
            handled.insert(url.standardizedFileURL.path)
            if let values = try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .fileSizeKey]) {
                freedBytes += Int64(values.totalFileAllocatedSize ?? values.fileSize ?? 0)
            }
            if (try? fm.removeItem(at: url)) != nil {
                deletedFiles += 1
            }
        }

        // 同步清理可能残留的孤立 .heic 文件（不触碰任何子目录）
        if let items = try? fm.contentsOfDirectory(
            at: Self.framesDirectory,
            includingPropertiesForKeys: [.isRegularFileKey, .totalFileAllocatedSizeKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) {
            for item in items where item.pathExtension.lowercased() == "heic" {
                guard !handled.contains(item.standardizedFileURL.path) else { continue }
                let values = try? item.resourceValues(forKeys: [.isRegularFileKey, .totalFileAllocatedSizeKey, .fileSizeKey])
                guard values?.isRegularFile == true else { continue }
                let size = Int64(values?.totalFileAllocatedSize ?? values?.fileSize ?? 0)
                if (try? fm.removeItem(at: item)) != nil {
                    deletedFiles += 1
                    freedBytes += size
                }
            }
        }

        Self.notifyChange()
        return (deletedFiles, freedBytes)
    }

    @discardableResult
    func clearL1FramesOnlyAsync() async throws -> (deletedFiles: Int, freedBytes: Int64) {
        try await withCheckedThrowingContinuation { cont in
            Self.ioQueue.async { [self] in
                do {
                    let result = try clearL1FramesOnly()
                    cont.resume(returning: result)
                } catch {
                    cont.resume(throwing: error)
                }
            }
        }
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
