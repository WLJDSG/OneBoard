import Foundation

/// 本地检索精排器（借鉴 tobi/qmd 的 RRF + Position-Aware Blending + 本地 LLM/Reranker 精排策略）：
/// - 对粗排 Top-K 候选做轻量相关性重排，并按原始 RRF 排名动态混合分数，防止精排破坏精确关键词直击；
/// - 模型未就绪或超时时静默回退原始 RRF 排序，零阻塞。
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

    /// 对粗排候选执行本地精排，返回按融合相关性降序排列的候选列表。
    func rerank(
        query: String,
        candidates: [ScreenMemorySearchHit],
        maxCandidatesToScore: Int = 12
    ) async -> [ScreenMemorySearchHit] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, candidates.count >= 2 else { return candidates }

        let validCandidates = candidates.filter { $0.matchReason != "暂无直接命中" }
        guard validCandidates.count >= 2 else { return candidates }

        let head = Array(validCandidates.prefix(maxCandidatesToScore))
        let tail = Array(candidates.dropFirst(head.count))

        // 构建极简批量打分提示词（单次推理给 Top-N 候选用 0~10 打分，延迟可控且适配 1.5B~7B 本地模型）。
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

        guard let rawScores = try? await IntelligenceBackendRouter.shared.complete(
            prompt: prompt,
            systemInstructions: "只输出合法 JSON 数字评分对象，不要任何多余文字。"
        ),
              let parsedScores = Self.parseRerankScores(rawScores, count: head.count),
              !parsedScores.isEmpty else {
            return candidates
        }

        let maxRetScore = max(head.map(\.score).max() ?? 1.0, 0.001)
        let minRetScore = head.map(\.score).min() ?? 0.0
        let retSpan = max(maxRetScore - minRetScore, 0.001)

        var rescored: [(hit: ScreenMemorySearchHit, blended: Double)] = []
        for (idx, hit) in head.enumerated() {
            let rank = idx + 1
            let normRet = (hit.score - minRetScore) / retSpan
            let rawRerank = parsedScores[rank] ?? 5.0
            let normRerank = max(0.0, min(1.0, rawRerank / 10.0))
            let blended = Self.blendScore(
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
        return rescored.map(\.hit) + tail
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
