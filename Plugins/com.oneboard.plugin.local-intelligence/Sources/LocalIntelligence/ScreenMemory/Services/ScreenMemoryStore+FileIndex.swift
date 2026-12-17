import GRDB
import CryptoKit
import Foundation

extension ScreenMemoryStore {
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
                .limit(max(limit * 12, 120))
                .fetchAll(db)
            var filtered: [ScreenMemoryFrameRecord] = []
            for frame in candidates {
                guard let path = frame.urlOrPath else { continue }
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
                if filtered.count >= limit { break }
            }
            return filtered
        }
    }
}
