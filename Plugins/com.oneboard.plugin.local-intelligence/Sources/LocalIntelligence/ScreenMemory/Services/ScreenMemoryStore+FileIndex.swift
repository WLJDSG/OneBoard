import GRDB
import CryptoKit
import Foundation

extension ScreenMemoryStore {
    // MARK: - 文件索引（sourceType=1，支持长文档分块）

    // 指纹与文件首帧同生共灭，不另存原图、OCR 正文或缩略图。
    static func migrateV23(_ db: Database) throws {
        try db.execute(sql: """
            CREATE TABLE IF NOT EXISTS screen_memory_image_fingerprints (
                frameId TEXT PRIMARY KEY NOT NULL REFERENCES screen_memory_frames(id) ON DELETE CASCADE,
                digest BLOB NOT NULL
            );
            CREATE INDEX IF NOT EXISTS idx_image_fingerprints_digest ON screen_memory_image_fingerprints(digest);
            """)
    }

    func indexedImageText(digest: Data) throws -> String? {
        try dbProvider().read { db in
            try String.fetchOne(db, sql: """
                SELECT f.ocrText FROM screen_memory_image_fingerprints i
                JOIN screen_memory_frames f ON f.id = i.frameId
                WHERE i.digest = ? AND f.sourceType = 1 AND f.isEncrypted = 0 LIMIT 1
                """, arguments: [digest])
        }
    }

    /// 文件路径 → 确定性帧 ID（chunk 0 保持原有 `file-<md5>` 稳定 ID，后续块追加 `#N`）。
    static func fileFrameID(path: String, chunkIndex: Int = 0) -> String {
        let digest = Insecure.MD5.hash(data: Data(path.utf8))
        let base = "file-" + digest.map { String(format: "%02x", $0) }.joined()
        return chunkIndex == 0 ? base : "\(base)#\(chunkIndex)"
    }

    func indexedPresentationIDs() throws -> Set<String> {
        let writer = try dbProvider()
        return try writer.read { db in
            Set(try String.fetchAll(db, sql: """
                SELECT id FROM screen_memory_frames WHERE sourceType = 1
                  AND urlOrPath LIKE '%.pptx' AND id NOT LIKE '%#%' LIMIT 40000
                """))
        }
    }

    /// 只读取本轮候选的时间与分块数，每批复用路径索引，避免逐文件打开读事务。
    func indexedMetadata(paths: [String]) throws -> [String: (time: Double, count: Int)] {
        let writer = try dbProvider()
        return try writer.read { db in
            var result: [String: (time: Double, count: Int)] = [:]
            for start in stride(from: 0, to: paths.count, by: 400) {
                try Task.checkCancellation()
                let batch = paths[start...].prefix(400)
                let placeholders = Array(repeating: "?", count: batch.count).joined(separator: ",")
                let rows = try Row.fetchAll(db, sql: """
                    SELECT urlOrPath, MAX(capturedAt) AS modified, COUNT(*) AS chunks
                    FROM screen_memory_frames WHERE sourceType = 1 AND urlOrPath IN (\(placeholders))
                    GROUP BY urlOrPath
                    """, arguments: StatementArguments(Array(batch)))
                for row in rows {
                    let path: String = row["urlOrPath"]
                    result[path] = (row["modified"], row["chunks"])
                }
            }
            return result
        }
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

    /// 解析文件帧 ID 中的分块序号（0-based）。
    static func chunkIndex(fromFrameID id: String) -> Int {
        guard let hashIdx = id.lastIndex(of: "#") else { return 0 }
        return Int(id[id.index(after: hashIdx)...]) ?? 0
    }

    /// 读取指定已索引文件的全部或指定范围分块（1-based 闭区间，供 Agentic RAG 与邻接上下文展开使用）。
    func fetchFileChunks(path: String, range: ClosedRange<Int>? = nil) throws -> [(chunkNumber: Int, text: String)] {
        let writer = try dbProvider()
        let normalized = URL(fileURLWithPath: path).standardizedFileURL.path
        return try writer.read { db in
            let rows = try ScreenMemoryFrameRecord
                .filter(Column("sourceType") == 1 && (Column("urlOrPath") == path || Column("urlOrPath") == normalized))
                .fetchAll(db)
            let sorted = rows
                .map { (chunkNumber: Self.chunkIndex(fromFrameID: $0.id) + 1, text: $0.ocrText ?? "") }
                .sorted { $0.chunkNumber < $1.chunkNumber }
            guard let range else { return sorted }
            return sorted.filter { range.contains($0.chunkNumber) }
        }
    }

    /// 命中后自动扩展相邻块上下文（Parent/Neighbor Chunk Expansion）：
    /// 为高分文件命中补充不在现有命中列表中的前/后相邻分块首尾摘录。
    func fetchNeighborContext(
        for hits: [ScreenMemorySearchHit],
        maxDocuments: Int = 2,
        neighborSnippetChars: Int = 320
    ) throws -> [String: (prev: String?, next: String?)] {
        guard maxDocuments > 0, neighborSnippetChars > 0 else { return [:] }
        var presentChunkNumbersByPath: [String: Set<Int>] = [:]
        for hit in hits where hit.frame.sourceType == 1 {
            guard let path = hit.frame.urlOrPath, !path.isEmpty else { continue }
            let key = URL(fileURLWithPath: path).standardizedFileURL.path
            presentChunkNumbersByPath[key, default: []].insert(Self.chunkIndex(fromFrameID: hit.frame.id) + 1)
        }

        var result: [String: (prev: String?, next: String?)] = [:]
        var handledDocs = Set<String>()
        for hit in hits where hit.frame.sourceType == 1 && hit.matchReason != "暂无直接命中" {
            guard let path = hit.frame.urlOrPath, !path.isEmpty else { continue }
            let normPath = URL(fileURLWithPath: path).standardizedFileURL.path
            guard handledDocs.insert(normPath).inserted else { continue }
            if handledDocs.count > maxDocuments { break }

            let chunkNum = Self.chunkIndex(fromFrameID: hit.frame.id) + 1
            let present = presentChunkNumbersByPath[normPath] ?? []
            let needPrev = chunkNum > 1 && !present.contains(chunkNum - 1)
            let needNext = !present.contains(chunkNum + 1)
            guard needPrev || needNext else { continue }

            let start = max(1, chunkNum - 1)
            let end = chunkNum + 1
            guard let neighbors = try? fetchFileChunks(path: path, range: start...end), !neighbors.isEmpty else { continue }
            let byNum = Dictionary(uniqueKeysWithValues: neighbors.map { ($0.chunkNumber, $0.text) })

            let prevSnippet: String? = needPrev ? byNum[chunkNum - 1].map {
                String($0.suffix(neighborSnippetChars)).trimmingCharacters(in: .whitespacesAndNewlines)
            }.flatMap { $0.isEmpty ? nil : $0 } : nil
            let nextSnippet: String? = needNext ? byNum[chunkNum + 1].map {
                String($0.prefix(neighborSnippetChars)).trimmingCharacters(in: .whitespacesAndNewlines)
            }.flatMap { $0.isEmpty ? nil : $0 } : nil

            if prevSnippet != nil || nextSnippet != nil {
                result[hit.frame.id] = (prev: prevSnippet, next: nextSnippet)
            }
        }
        return result
    }

    /// 提取已索引文档的章节大纲（PageIndex 思路：按分块提取标题或首行摘要，便于 Agent 先定位再精读）。
    func extractDocumentOutline(path: String, maxEntries: Int = 30) throws -> [String] {
        let chunks = try fetchFileChunks(path: path)
        guard !chunks.isEmpty else { return [] }
        var headingEntries: [String] = []
        var fallbackEntries: [String] = []
        var seenHeadings = Set<String>()
        let chapterPattern = #"^第[0-9零一二三四五六七八九十百千]+[章节篇部](?:\s|$|[：:、])"#
        func isHeading(_ line: String) -> Bool {
            guard line.count <= 72 else { return false }
            if line.hasPrefix("#") { return true }
            if line.contains("章") || line.contains("节") || line.contains("篇") || line.contains("部分") {
                return line.range(of: chapterPattern, options: .regularExpression) != nil
            }
            return line.range(of: #"^(\d+(\.\d+)*[\.\s、]|[一二三四五六七八九十]+[、\.])"#, options: .regularExpression) != nil
        }
        for item in chunks {
            let lines = item.text.components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            // 标题可能位于片段末尾或中间（长段落分块时会被切开），不能只看首行。
            let headings = lines.filter(isHeading)
            if headings.isEmpty {
                if let first = lines.first {
                    fallbackEntries.append("[片段 \(item.chunkNumber)] \(String(first.prefix(72)))")
                }
            } else {
                for heading in headings {
                    let normalized = heading.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
                    guard !normalized.isEmpty, seenHeadings.insert(normalized.lowercased()).inserted else { continue }
                    headingEntries.append("[片段 \(item.chunkNumber)] \(String(normalized.prefix(72)))")
                }
            }
            if headingEntries.count >= maxEntries { break }
        }
        // 文档内存在明确标题时，不再把无标题片段的正文首行混入大纲，避免模型把正文误当章节。
        let result = headingEntries.isEmpty ? fallbackEntries : headingEntries
        return Array(result.prefix(maxEntries))
    }

    /// 写入/更新文件索引条目（兼容单文本调用）。
    func saveFileFrame(path: String, fileName: String, modifiedAt: TimeInterval, text: String) throws {
        try saveFileChunks(path: path, fileName: fileName, modifiedAt: modifiedAt, chunks: [text])
    }

    /// 慢扫描期间可能收到实时修改或删除事件。在写事务内比对读取候选时的版本。
    struct FileIndexSnapshot {
        let modifiedAt: TimeInterval?

        func matches(_ db: Database, path: String) throws -> Bool {
            let current = try Double.fetchOne(db, sql: """
                SELECT MAX(capturedAt) FROM screen_memory_frames WHERE sourceType = 1 AND urlOrPath = ?
                """, arguments: [path])
            return current == modifiedAt
        }
    }

    /// 写入/更新文件分块索引条目（sourceType=1，无图片，ocrStatus 直接 1 免 OCR 队列）。
    @discardableResult
    func saveFileChunks(path: String, fileName: String, modifiedAt: TimeInterval, chunks: [String],
                        imageDigest: Data? = nil, snapshot: FileIndexSnapshot? = nil) throws -> Bool {
        let validChunks = chunks.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard !validChunks.isEmpty else { return false }
        let writer = try dbProvider()
        let saved = try writer.write { db -> Bool in
            if let snapshot, try !snapshot.matches(db, path: path) { return false }
            // frameId 在 FTS5 中未建立普通索引。一个文档的旧片段只扫描一次。
            let oldIDs = try String.fetchAll(db,
                sql: "SELECT id FROM screen_memory_frames WHERE sourceType = 1 AND urlOrPath = ?",
                arguments: [path])
            if !oldIDs.isEmpty {
                let placeholders = Array(repeating: "?", count: oldIDs.count).joined(separator: ",")
                for table in ["screen_memory_fts", "screen_memory_vectors", "memory_entities"] {
                    try db.execute(sql: "DELETE FROM \(table) WHERE frameId IN (\(placeholders))",
                                   arguments: StatementArguments(oldIDs))
                }
                try db.execute(sql: "DELETE FROM screen_memory_frames WHERE sourceType = 1 AND urlOrPath = ?",
                               arguments: [path])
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
                try Self.upsertFTSStatic(db, frame: frame, summary: nil, expandedTags: nil, replacing: false)
                if index == 0 {
                    if let imageDigest {
                        try db.execute(sql: "INSERT OR REPLACE INTO screen_memory_image_fingerprints(frameId, digest) VALUES (?, ?)",
                                       arguments: [id, imageDigest])
                    }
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
            return true
        }
        if saved { Self.notifyChange() }
        return saved
    }

    /// 只读路径索引。收满一批后先释放游标，再在同一事务中清理，不在遍历中修改表。
    private func pruneFileFrames(where shouldRemove: (String) -> Bool) throws -> Int {
        let writer = try dbProvider()
        let removed = try writer.write { db -> Int in
            let batchSize = 400
            func nextBatch(after lastPath: String?) throws -> [String] {
                let condition = lastPath == nil ? "IS NOT NULL" : "> ?"
                let paths = try String.fetchCursor(db, sql: """
                    SELECT DISTINCT urlOrPath FROM screen_memory_frames
                    WHERE sourceType = 1 AND urlOrPath \(condition) ORDER BY urlOrPath
                    """, arguments: StatementArguments(lastPath.map { [$0] } ?? []))
                var batch: [String] = []
                while batch.count < batchSize, let path = try paths.next() {
                    try Task.checkCancellation()
                    if shouldRemove(path) { batch.append(path) }
                }
                return batch
            }

            var lastPath: String?
            var count = 0
            while true {
                let batch = try nextBatch(after: lastPath)
                guard !batch.isEmpty else { break }
                count += try Self.deleteFileFrames(db, paths: batch)
                guard batch.count == batchSize else { break }
                lastPath = batch.last
            }
            try Task.checkCancellation()
            return count
        }
        if removed > 0 { Self.notifyChange() }
        return removed
    }

    /// 文件监听和范围清理共用同一写事务内的删除顺序。FTS5 的 frameId 未建索引，按路径批量删除。
    static func deleteFileFrames(_ db: Database, paths: [String]) throws -> Int {
        guard !paths.isEmpty else { return 0 }
        let placeholders = Array(repeating: "?", count: paths.count).joined(separator: ",")
        let filter = "sourceType = 1 AND urlOrPath IN (\(placeholders))"
        let arguments = StatementArguments(paths)
        guard try Int.fetchOne(db, sql: "SELECT 1 FROM screen_memory_frames WHERE \(filter) LIMIT 1",
                               arguments: arguments) != nil else { return 0 }
        for table in ["screen_memory_fts", "screen_memory_vectors", "memory_entities"] {
            try db.execute(sql: """
                DELETE FROM \(table) WHERE frameId IN (SELECT id FROM screen_memory_frames WHERE \(filter))
                """, arguments: arguments)
        }
        try db.execute(sql: "DELETE FROM screen_memory_frames WHERE \(filter)", arguments: arguments)
        return db.changesCount
    }

    @discardableResult
    func pruneFileIndex(validPaths: Set<String>, preservingPrefixes: Set<String> = []) throws -> Int {
        let prefixes = preservingPrefixes.map { $0.hasSuffix("/") ? $0 : ($0 + "/") }
        return try pruneFileFrames { path in
            !validPaths.contains(path) && !prefixes.contains { path.hasPrefix($0) || path + "/" == $0 }
        }
    }

    @discardableResult
    func pruneExcludedFileFrames(includeCodeFiles: Bool, documentExtensions: Set<String>) throws -> Int {
        var previous: ScreenMemoryFileIndexer.DirectoryRules?
        return try pruneFileFrames { path in
            let url = URL(fileURLWithPath: path, isDirectory: false)
            if !includeCodeFiles {
                let ext = url.pathExtension.lowercased()
                if !documentExtensions.contains(ext) && !ScreenMemoryImageIndex.extensions.contains(ext) { return true }
            }
            return ScreenMemoryFileIndexer.shouldExcludeFile(url: url, previous: &previous)
        }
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
            let rows = try Row.fetchCursor(
                db,
                sql: """
                    SELECT urlOrPath, COUNT(*) AS chunks, MAX(capturedAt) AS latestAt
                    FROM screen_memory_frames
                    WHERE sourceType = 1 AND urlOrPath IS NOT NULL
                    GROUP BY urlOrPath
                    """
            )
            var summary = ScreenMemoryFileIndexSummary()
            var extMap: [String: Int] = [:]
            var latest: TimeInterval? = nil
            while let row = try rows.next() {
                summary.totalFiles += 1
                let path: String = row["urlOrPath"] ?? ""
                let chunks: Int = row["chunks"] ?? 1
                let at: Double = row["latestAt"] ?? 0
                summary.totalChunks += chunks
                let ext = URL(fileURLWithPath: path, isDirectory: false).pathExtension.lowercased()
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

    /// 读取已在个人知识库中沉淀过的来源文件路径集合，避免反复提炼同一批文档。
    func distilledSourcePaths() throws -> Set<String> {
        let writer = try dbProvider()
        return try writer.read { db in
            let rows = try Row.fetchAll(
                db,
                sql: "SELECT sourceRefs FROM memory_facts WHERE status = 'active'"
            )
            var paths = Set<String>()
            let decoder = JSONDecoder()
            for row in rows {
                guard let json: String = row["sourceRefs"],
                      let data = json.data(using: .utf8),
                      let refs = try? decoder.decode([String].self, from: data) else {
                    continue
                }
                for ref in refs where ref.contains("/") {
                    paths.insert(URL(fileURLWithPath: ref).standardizedFileURL.path)
                }
            }
            return paths
        }
    }

    /// 读取近期修改过的个人文档首块（供空闲期提炼文档知识用；严格排除源码、日志、README/CHANGELOG 与高敏文件）。
    func recentFileFramesForDistillation(limit: Int = 12, excludingPaths: Set<String> = []) throws -> [ScreenMemoryFrameRecord] {
        let writer = try dbProvider()
        return try writer.read { db in
            let candidates = try ScreenMemoryFrameRecord
                .filter(Column("sourceType") == 1 && !Column("id").like("%#%"))
                .order(Column("capturedAt").desc)
                .fetchCursor(db)
            var filtered: [ScreenMemoryFrameRecord] = []
            while filtered.count < limit, let frame = try candidates.next() {
                guard let path = frame.urlOrPath, !ScreenMemoryFileIndexer.isRuntimeLog(path),
                      let text = frame.ocrText, text.count >= 20 else { continue }
                let standardizedPath = URL(fileURLWithPath: path).standardizedFileURL.path
                if excludingPaths.contains(standardizedPath) || excludingPaths.contains(path) {
                    continue
                }
                let url = URL(fileURLWithPath: standardizedPath)
                let ext = url.pathExtension.lowercased()
                guard ScreenMemoryFileIndexer.documentExtensions.contains(ext) else { continue }
                guard !ScreenMemoryFileIndexer.shouldExcludeFile(url: url) else { continue }
                let lowerName = url.lastPathComponent.lowercased()
                if lowerName == "readme.md" || lowerName == "changelog.md"
                    || lowerName.contains("password") || lowerName.contains("secret") || lowerName.contains("key") {
                    continue
                }
                filtered.append(frame)
            }
            return filtered
        }
    }
}
