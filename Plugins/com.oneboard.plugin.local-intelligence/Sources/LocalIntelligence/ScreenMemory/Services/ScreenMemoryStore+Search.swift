import GRDB
import CryptoKit
import Foundation

extension ScreenMemoryStore {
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
    nonisolated static func notifyChange() {
        NotificationCenter.default.post(name: .screenMemoryStoreDidChange, object: nil)
    }

    /// 回写 Vision OCR 文本与轻量向量，并更新 FTS5 索引。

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
        try Task.checkCancellation()
        // 旧请求在插件停用后才进入数据库时仍需收窄检索范围。空集合不能落入全库查询。
        let enabledSources: Set<Int> = (IntelligenceServices.knowledge ? Set([1]) : [])
            .union(IntelligenceServices.memory ? [0, 2] : [])
        let allowed = sourceTypes.map { $0.intersection(enabledSources) } ?? enabledSources
        guard !allowed.isEmpty else { return [] }
        let sourceTypes: Set<Int>? = allowed.count == 3 ? nil : allowed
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
            // 先限定来源，再取 Top-K，避免屏幕记录挤掉历史文档。来源仅来自整数枚举。
            let sourceClause: String
            if let sourceTypes, !sourceTypes.isEmpty {
                let ids = sourceTypes.sorted().map(String.init).joined(separator: ",")
                sourceClause = " AND frameId IN (SELECT id FROM screen_memory_frames WHERE sourceType IN (\(ids)))"
            } else {
                sourceClause = ""
            }
            var ftsRank: [String: Int] = [:]
            var inputHitFrames: Set<String> = []
            // 1. 精准 AND 合取召回：只要核心词 >= 2（含中英混排，如 ["hashmap", "原理"]），始终优先执行。
            if queryTokens.count >= 2 {
                let focused = Array(parsed.keywords.filter { $0.count >= 2 }.prefix(3))
                if focused.count >= 2, let andExpr = ScreenMemoryTextIndex.ftsAndExpression(for: focused) {
                    let andRows = try Row.fetchAll(
                        db,
                        sql: "SELECT frameId FROM screen_memory_fts WHERE screen_memory_fts MATCH ?\(sourceClause) ORDER BY rank LIMIT 80",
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
                    sql: "SELECT frameId FROM screen_memory_fts WHERE screen_memory_fts MATCH ?\(sourceClause) ORDER BY rank LIMIT 100",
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
                    sql: "SELECT frameId FROM screen_memory_fts WHERE screen_memory_fts MATCH ?\(sourceClause) ORDER BY rank LIMIT 160",
                    arguments: [ftsExpr]
                )
                for (idx, row) in rows.enumerated() {
                    if let fid: String = row["frameId"], ftsRank[fid] == nil {
                        ftsRank[fid] = baseRank + idx + 1
                    }
                }
                // “全部”也给文档保留独立候选，避免大量相似截图占满全局排名。
                if sourceTypes == nil, let documentExpr = ScreenMemoryTextIndex.ftsExpression(for: Array(queryTokens)) {
                    let documentIDs = try String.fetchAll(db, sql: """
                        SELECT frameId FROM screen_memory_fts
                        WHERE screen_memory_fts MATCH ?
                        AND frameId IN (SELECT id FROM screen_memory_frames WHERE sourceType = 1)
                        ORDER BY rank LIMIT 40
                        """, arguments: [documentExpr])
                    let offset = ftsRank.count
                    for (index, id) in documentIDs.enumerated() where ftsRank[id] == nil {
                        ftsRank[id] = offset + index + 1
                    }
                }
                // 用户亲手输入的文字单独召回（权重更高）。
                let inputRows = try Row.fetchAll(
                    db,
                    sql: "SELECT frameId FROM screen_memory_fts WHERE inputText MATCH ?\(sourceClause) ORDER BY rank LIMIT 80",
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

            try Task.checkCancellation()
            var candidates = try applyFilters(ScreenMemoryFrameRecord.order(Column("capturedAt").desc)).limit(300).fetchAll(db)
            // Tier 1 全库 Top-K 语义向量召回：突破「仅最新 300 帧」限制，让历史文档也能凭语义命中。
            let semanticThreshold = relaxedThresholds ? 0.30 : 0.42
            var frameModelSims: [String: Float] = [:]
            var semanticTopIDs: Set<String> = []
            var semanticVectorRank: [String: Int] = [:]
            if let qv = queryModelVector, qv.count == ScreenMemorySemanticEmbedder.embeddingDim {
                var topMatches: [(id: String, sim: Float)] = []
                let rows = try Row.fetchCursor(
                    db,
                    sql: "SELECT frameId, vector FROM screen_memory_vectors WHERE modelTag = ?\(sourceClause)",
                    arguments: [ScreenMemorySemanticEmbedder.modelTag]
                )
                while let row = try rows.next() {
                    guard let fid: String = row["frameId"],
                          let blob: Data = row["vector"],
                          let vec = ScreenMemoryVectorCodec.decode(blob) else { continue }
                    let sim = ScreenMemoryVectorCodec.cosine(qv, vec)
                    frameModelSims[fid] = sim
                    if sim >= Float(semanticThreshold) {
                        topMatches.append((fid, sim))
                    }
                }
                topMatches.sort { $0.sim > $1.sim }
                for (idx, item) in topMatches.prefix(60).enumerated() {
                    semanticVectorRank[item.id] = idx + 1
                }
                semanticTopIDs = Set(topMatches.prefix(40).map(\.id))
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

            candidates.removeAll { $0.sourceType == 1 && ScreenMemoryFileIndexer.isRuntimeLog($0.urlOrPath ?? "") }
            // 在三个检索分支共用的候选集里过滤问句，避免语义降级或最近记录把它重新带回。
            if !allTerms.isEmpty, !isDirectClipboardQuery {
                candidates.removeAll {
                    Self.isQueryEchoClipboard(frame: $0, rawQuery: parsed.rawQuery, queryTokens: queryTokens)
                }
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
                try Task.checkCancellation()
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
                    try Task.checkCancellation()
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
                try Task.checkCancellation()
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
                // 标准 RRF 融合（k=60）+ Top-Rank Bonus（借鉴 tobi/qmd：#1 +0.05, #2-3 +0.02），平衡 FTS5 与语义向量召回
                var rrfScore = 0.0
                if let r = ftsHit {
                    rrfScore += 1.0 / Double(60 + r)
                    if r == 1 { rrfScore += 0.05 } else if r <= 3 { rrfScore += 0.02 }
                    if reason == "时间轴" { reason = "文字命中" }
                }
                if let vr = semanticVectorRank[frame.id] {
                    rrfScore += 1.0 / Double(60 + vr)
                    if vr == 1 { rrfScore += 0.05 } else if vr <= 3 { rrfScore += 0.02 }
                    if reason == "时间轴" { reason = "语义命中" }
                }
                if rrfScore > 0 {
                    score += rrfScore * 90.0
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
                    try Task.checkCancellation()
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

            // MMR 去冗余：同文件最多保留 3 个高分分块（避免长文档只剩 1 块断章取义），同屏幕会话与高度重叠文本分别折叠。
            var result: [ScreenMemorySearchHit] = []
            var keptTokens: [Set<String>] = []
            var keptFileFirstIdx: [String: Int] = [:]
            var keptFileChunkCount: [String: Int] = [:]
            let maxChunksPerFileInResult = 3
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
                   let existingIdx = keptFileFirstIdx[path],
                   keptFileChunkCount[path, default: 0] >= maxChunksPerFileInResult {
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
                    if keptFileFirstIdx[path] == nil {
                        keptFileFirstIdx[path] = newIndex
                    }
                    keptFileChunkCount[path, default: 0] += 1
                }
                if result.count >= limit { break }
            }
            return result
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

}
