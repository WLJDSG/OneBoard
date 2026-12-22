import Foundation

/// 本地检索精排器（三层架构）：
/// 1. 优先使用专用 MLX Cross-Encoder（`bge-reranker-base`）直接计算相关性得分（精度高、延迟低）；
/// 2. 未安装或不可用时回退本地 LLM JSON 批量打分；
/// 3. 精排后按 Position-Aware Blending（借鉴 tobi/qmd）融合粗排 RRF 与精排分，
///    再执行 MMR（最大边际相关性）去冗余，避免连续重复屏幕帧或高度重叠分块占满上下文。
actor ScreenMemoryReranker {
    static let shared = ScreenMemoryReranker()

    private init() {}

    /// Position-Aware Blending 权重（借鉴 tobi/qmd）：
    /// - RRF rank 1..3：75% 粗排 + 25% 精排（保护精确命中）
    /// - RRF rank 4..10：60% 粗排 + 40% 精排
    /// - RRF rank 11+：40% 粗排 + 60% 精排（让深层语义匹配浮到前排）
    nonisolated static func blendScore(
        rrfRank: Int,
        normalizedRetrievalScore: Double,
        normalizedRerankScore: Double
    ) -> Double {
        let retrievalWeight: Double
        let rerankWeight: Double
        switch rrfRank {
        case 1...3:
            retrievalWeight = 0.75
            rerankWeight = 0.25
        case 4...10:
            retrievalWeight = 0.60
            rerankWeight = 0.40
        default:
            retrievalWeight = 0.40
            rerankWeight = 0.60
        }
        return retrievalWeight * normalizedRetrievalScore + rerankWeight * normalizedRerankScore
    }

    /// 对粗排候选执行本地精排 + MMR 去冗余，返回按融合相关性与多样性排列的候选列表。
    func rerank(
        query: String,
        candidates: [ScreenMemorySearchHit],
        maxCandidatesToScore: Int = 12
    ) async -> [ScreenMemorySearchHit] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, candidates.count >= 2 else { return candidates }

        let validCandidates = candidates.filter { $0.matchReason != "暂无直接命中" }
        guard validCandidates.count >= 2 else { return candidates }

        let crossEncoderAvailable = ScreenMemoryCrossEncoderReranker.shared.isAvailable
        let headCount = crossEncoderAvailable ? min(validCandidates.count, max(maxCandidatesToScore, 16)) : min(validCandidates.count, maxCandidatesToScore)
        let head = Array(validCandidates.prefix(headCount))
        let tail = Array(candidates.dropFirst(head.count))

        var rerankedHead = head
        var didRerank = false

        // Tier 1：专用 MLX Cross-Encoder 精排
        if crossEncoderAvailable {
            let docTexts = head.map { hit -> String in
                let snippet = (hit.matchedSnippet ?? hit.frame.ocrText ?? hit.sessionSummary ?? hit.frame.windowTitle)
                    .replacingOccurrences(of: "\n", with: " ")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                return "\(hit.frame.windowTitle)\n\(String(snippet.prefix(480)))"
            }
            if let scores = await ScreenMemoryCrossEncoderReranker.shared.score(query: trimmed, documents: docTexts),
               scores.count == head.count {
                let scoreMap = Dictionary(uniqueKeysWithValues: scores.enumerated().map { ($0.offset + 1, $0.element) })
                rerankedHead = Self.applyBlendedScores(head: head, normalizedRerankScores: scoreMap)
                didRerank = true
            }
        }

        // Tier 2：回退本地 LLM Prompt 打分
        if !didRerank {
            var itemsText: [String] = []
            for (idx, hit) in head.enumerated() {
                let sourceLabel: String
                switch hit.frame.sourceType {
                case 1: sourceLabel = "文档"
                case 2: sourceLabel = "剪贴板"
                default: sourceLabel = hit.frame.appName
                }
                let snippet = (hit.matchedSnippet ?? hit.frame.ocrText ?? hit.sessionSummary ?? hit.frame.windowTitle)
                    .replacingOccurrences(of: "\n", with: " ")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                itemsText.append("[\(idx + 1)] (\(sourceLabel)) \(hit.frame.windowTitle): \(String(snippet.prefix(160)))")
            }

            let prompt = """
            你是检索相关性精排器。根据用户问题，对下方每条候选记录的相关性打分（0=无关，10=直接回答问题）。
            严格只输出一行 JSON 对象，键为序号字符串，值为 0 到 10 的数字，禁止输出任何解释。
            示例：{"1":9,"2":3,"3":7}
            问题：\(trimmed)
            候选：
            \(itemsText.joined(separator: "\n"))
            """

            if let rawScores = try? await IntelligenceBackendRouter.shared.complete(
                prompt: prompt,
                systemInstructions: "只输出合法 JSON 数字评分对象，不要任何多余文字。"
            ),
               let parsedScores = Self.parseRerankScores(rawScores, count: head.count),
               !parsedScores.isEmpty {
                let normalizedMap = parsedScores.mapValues { max(0.0, min(1.0, $0 / 10.0)) }
                rerankedHead = Self.applyBlendedScores(head: head, normalizedRerankScores: normalizedMap)
            }
        }

        // Tier 3：MMR 最大边际相关性去冗余（兼顾相关性与信息多样性）
        let diversified = Self.applyMMR(
            candidates: rerankedHead,
            lambda: 0.72,
            maxDiversified: min(12, rerankedHead.count)
        )
        return diversified + tail
    }

    private nonisolated static func applyBlendedScores(
        head: [ScreenMemorySearchHit],
        normalizedRerankScores: [Int: Double]
    ) -> [ScreenMemorySearchHit] {
        let maxRetScore = max(head.map(\.score).max() ?? 1.0, 0.001)
        let minRetScore = head.map(\.score).min() ?? 0.0
        let retSpan = max(maxRetScore - minRetScore, 0.001)

        var rescored: [(hit: ScreenMemorySearchHit, blended: Double)] = []
        rescored.reserveCapacity(head.count)
        for (idx, hit) in head.enumerated() {
            let rank = idx + 1
            let normRet = (hit.score - minRetScore) / retSpan
            let normRerank = normalizedRerankScores[rank] ?? 0.5
            let blended = blendScore(
                rrfRank: rank,
                normalizedRetrievalScore: normRet,
                normalizedRerankScore: normRerank
            )
            // 映射回与原有 score 量级兼容的区间（保留原有最高分标尺，方便下游阈值判定）。
            let finalScore = minRetScore + blended * retSpan * 1.15 + (normRerank >= 0.8 ? 1.0 : 0.0)
            let updatedHit = ScreenMemorySearchHit(
                frame: hit.frame,
                sessionSummary: hit.sessionSummary,
                expandedTags: hit.expandedTags,
                score: finalScore,
                matchReason: hit.matchReason,
                matchedSnippet: hit.matchedSnippet,
                matchSource: hit.matchSource,
                groupedCount: hit.groupedCount
            )
            rescored.append((updatedHit, finalScore))
        }
        rescored.sort { $0.blended > $1.blended }
        return rescored.map(\.hit)
    }

    /// MMR（Maximal Marginal Relevance）去冗余重排：
    /// 第 1 条固定保留相关性最高者，后续每轮最大化 `lambda * rel(d) - (1 - lambda) * max_s sim(d, s)`。
    nonisolated static func applyMMR(
        candidates: [ScreenMemorySearchHit],
        lambda: Double = 0.72,
        maxDiversified: Int = 12
    ) -> [ScreenMemorySearchHit] {
        guard candidates.count >= 2 else { return candidates }
        let limit = max(1, min(maxDiversified, candidates.count))

        let scores = candidates.map(\.score)
        let maxScore = scores.max() ?? 1.0
        let minScore = scores.min() ?? 0.0
        let span = max(maxScore - minScore, 0.001)
        let normRelevance = scores.map { (maxScore == minScore) ? 1.0 : ($0 - minScore) / span }

        let tokenSets: [Set<String>] = candidates.map { hit in
            let text = hit.matchedSnippet ?? hit.frame.ocrText ?? hit.frame.windowTitle
            return Set(ScreenMemoryTextIndex.tokens(for: String(text.prefix(400))))
        }

        var selectedIndices: [Int] = []
        selectedIndices.reserveCapacity(limit)
        var remaining = Array(candidates.indices)

        // 首条固定选归一化相关性最高者。
        if let bestPos = remaining.indices.max(by: { normRelevance[remaining[$0]] < normRelevance[remaining[$1]] }) {
            selectedIndices.append(remaining.remove(at: bestPos))
        }

        while selectedIndices.count < limit && !remaining.isEmpty {
            var bestPos = 0
            var bestMMR = -Double.infinity
            for (pos, idx) in remaining.enumerated() {
                var maxSim = 0.0
                for selIdx in selectedIndices {
                    let sim = candidateSimilarity(
                        a: candidates[idx],
                        tokensA: tokenSets[idx],
                        b: candidates[selIdx],
                        tokensB: tokenSets[selIdx]
                    )
                    if sim > maxSim { maxSim = sim }
                }
                let mmr = lambda * normRelevance[idx] - (1.0 - lambda) * maxSim
                if mmr > bestMMR {
                    bestMMR = mmr
                    bestPos = pos
                }
            }
            selectedIndices.append(remaining.remove(at: bestPos))
        }

        return selectedIndices.map { candidates[$0] } + remaining.map { candidates[$0] }
    }

    private nonisolated static func candidateSimilarity(
        a: ScreenMemorySearchHit,
        tokensA: Set<String>,
        b: ScreenMemorySearchHit,
        tokensB: Set<String>
    ) -> Double {
        var sim = ScreenMemoryTextIndex.jaccardSimilarity(tokensA, tokensB)
        // 同一屏幕会话内的连续画面帧高度冗余，提高相似度惩罚让不同场景优先进入上下文。
        if a.frame.sourceType == 0 && b.frame.sourceType == 0,
           let sa = a.frame.sessionId, !sa.isEmpty, sa == b.frame.sessionId {
            sim = max(sim, 0.45)
        }
        // 同一文档的相邻分块如果词面高度重合，适当加罚避免重叠片段挤占 Top-K。
        if a.frame.sourceType == 1 && b.frame.sourceType == 1,
           let pa = a.frame.urlOrPath, !pa.isEmpty, pa == b.frame.urlOrPath {
            let chunkA = ScreenMemoryStore.chunkIndex(fromFrameID: a.frame.id)
            let chunkB = ScreenMemoryStore.chunkIndex(fromFrameID: b.frame.id)
            if abs(chunkA - chunkB) <= 1 && sim >= 0.35 {
                sim = min(1.0, sim + 0.15)
            }
        }
        return sim
    }

    nonisolated static func parseRerankScores(_ raw: String, count: Int) -> [Int: Double]? {
        let cleaned = raw
            .replacingOccurrences(of: "```json", with: "")
            .replacingOccurrences(of: "```", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let start = cleaned.firstIndex(of: "{"),
              let end = cleaned.lastIndex(of: "}"),
              start <= end else {
            return nil
        }
        let slice = String(cleaned[start...end])
        guard let data = slice.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        var scores: [Int: Double] = [:]
        for (key, value) in obj {
            let cleanKey = key.trimmingCharacters(in: CharacterSet(charactersIn: "[]# "))
            guard let idx = Int(cleanKey), idx >= 1, idx <= count else { continue }
            if let num = value as? Double {
                scores[idx] = num
            } else if let num = value as? Int {
                scores[idx] = Double(num)
            } else if let str = value as? String, let num = Double(str) {
                scores[idx] = num
            }
        }
        return scores.isEmpty ? nil : scores
    }
}
