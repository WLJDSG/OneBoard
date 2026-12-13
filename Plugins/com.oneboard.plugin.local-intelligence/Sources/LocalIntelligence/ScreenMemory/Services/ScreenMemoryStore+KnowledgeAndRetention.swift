import GRDB
import CryptoKit
import Foundation

extension ScreenMemoryStore {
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
}
