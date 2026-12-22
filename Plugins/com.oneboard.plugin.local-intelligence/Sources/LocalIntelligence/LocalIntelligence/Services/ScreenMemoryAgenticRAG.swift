import Foundation

/// 轻量级 Agentic RAG 编排器：
/// 在首轮混合检索 + 精排之后，允许模型在「证据不足或长文档被截断」时自主调用本地工具补充信息，
/// 最多执行 2 轮工具调用，兼顾回答深度与本地推理延迟。
enum ScreenMemoryAgenticRAG {
    struct AgentResult: Sendable {
        let answer: String
        let toolCallsExecuted: Int
        let refreshedHits: [ScreenMemorySearchHit]
    }

    struct ToolCall: Equatable, Sendable {
        let tool: String
        let query: String?
        let source: String?
        let path: String?
        let startChunk: Int?
        let endChunk: Int?
    }

    static let agentSystemInstructions = """
    你是本机知识库智能问答助手，支持按需调用本地检索工具深入阅读文档。
    你必须优先且严格根据提供的「个人知识库」「本机记录」以及工具返回的内容作答，禁止编造不存在的人名、文件、时间或事实。

    可用工具（仅在当前证据明显不足、搜偏，或关键文档被截断需要看完整章节时才调用；若当前证据已足够直接回答，请直接给出最终答案，不要调用工具）：
    1. 换词重搜知识库：{"tool":"search_kb","args":{"query":"更精准的关键词","source":"all|files|screen"}}
    2. 查看文档目录大纲：{"tool":"get_doc_outline","args":{"path":"完整文件路径"}}
    3. 精读文档连续章节：{"tool":"read_doc_section","args":{"path":"完整文件路径","startChunk":1,"endChunk":3}}

    输出规则：
    - 若记录下方附带「文档完整大纲」，回答章节/全文结构时必须严格按大纲列出全部章节，禁止只凭截断片段推断章节总数。
    - 若需要调用工具，只输出一行合法 JSON（不要输出其他解释文字）。
    - 若直接作答：先用 1 句给出直接结论；涉及步骤/原理用简洁 Markdown 要点（`- **重点**：说明`，最多 5 点）；最后一行以「来源：」开头列出命中的时间、应用或文件名。
    - 若本机记录仅部分覆盖，先归纳本机命中内容，再另起一段以「**通用知识参考（非本机记录）**」开头简明补充。
    - 若是纯个人隐私/事件查询且完全无关：只输出一行「未在记忆中找到」。
    """

    /// 执行有界 Agentic RAG 循环（最多 `maxToolRounds` 轮工具调用 + 1 轮最终作答）。
    static func run(
        question: String,
        initialHits: [ScreenMemorySearchHit],
        entities: [ScreenMemoryEntity],
        facts: [ScreenMemoryFactRecord],
        queryTerms: [String],
        historyTurns: [ScreenMemoryQATurn],
        sourceTypes: Set<Int>?,
        maxToolRounds: Int = 2
    ) async throws -> AgentResult {
        var allHits = initialHits
        let neighborContext = await Task.detached(priority: .userInitiated) {
            (try? ScreenMemoryStore.shared.fetchNeighborContext(for: allHits)) ?? [:]
        }.value
        var context = ScreenMemoryQAComposer.composeEvidenceContext(
            hits: allHits,
            entities: entities,
            facts: facts,
            queryTerms: queryTerms,
            neighborContextByFrameID: neighborContext
        )

        // 把命中的高相关文档路径清单附给模型，方便模型直接调用 get_doc_outline / read_doc_section。
        let docCatalog = buildIndexedDocumentCatalog(from: allHits)
        if !docCatalog.isEmpty {
            context += "\n\n可精读的命中文档路径（如需查看完整章节可调用 get_doc_outline 或 read_doc_section）：\n" + docCatalog
        }
        // 长文档仅保留少量片段时会丢失章节结构：自动附加命中文档的完整大纲，
        // 让本地小模型即使不发起工具调用也能准确回答全文/章节类问题。
        let documentOutlines = await buildDocumentOutlines(from: allHits)
        if !documentOutlines.isEmpty {
            context += "\n\n命中文档完整大纲（回答章节数量或全文结构时必须以此为准）：\n" + documentOutlines
        }

        var workingPrompt = ScreenMemoryQAComposer.qaPrompt(
            question: question,
            context: context,
            historyTurns: historyTurns
        )

        var toolCallsExecuted = 0
        var lastRawAnswer = ""

        for round in 0...maxToolRounds {
            let isFinalRound = (round == maxToolRounds)
            let sysPrompt = isFinalRound
                ? ScreenMemoryQAComposer.qaSystemInstructions
                : agentSystemInstructions
            let promptForRound = isFinalRound
                ? workingPrompt + "\n\n工具调用轮次已达上限，请立即基于以上所有已获取的记录与工具结果直接给出最终回答，不要再输出工具调用 JSON。"
                : workingPrompt

            let response = try await IntelligenceBackendRouter.shared.complete(
                prompt: promptForRound,
                systemInstructions: sysPrompt
            )
            lastRawAnswer = response

            guard !isFinalRound, let call = parseToolCall(from: response) else {
                return AgentResult(
                    answer: response,
                    toolCallsExecuted: toolCallsExecuted,
                    refreshedHits: allHits
                )
            }

            toolCallsExecuted += 1
            let observation = await executeTool(call, defaultSourceTypes: sourceTypes, allHits: &allHits)
            AppLogger.shared.info("[AgenticRAG] round=\(round + 1) tool=\(call.tool) obsLen=\(observation.count)")
            workingPrompt += "\n\n[工具调用 \(toolCallsExecuted): \(call.tool)]\n[工具返回结果]\n\(observation)\n\n请基于以上新增信息继续回答用户问题「\(question)」（如已足够请直接输出最终答案）："
        }

        return AgentResult(
            answer: lastRawAnswer,
            toolCallsExecuted: toolCallsExecuted,
            refreshedHits: allHits
        )
    }

    // MARK: - 工具解析与执行

    static func parseToolCall(from raw: String) -> ToolCall? {
        let cleaned = raw
            .replacingOccurrences(of: "```json", with: "")
            .replacingOccurrences(of: "```", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleaned.contains("\"tool\""),
              let start = cleaned.firstIndex(of: "{"),
              let end = cleaned.lastIndex(of: "}"),
              start <= end else {
            return nil
        }
        let slice = String(cleaned[start...end])
        guard let data = slice.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tool = (obj["tool"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              ["search_kb", "get_doc_outline", "read_doc_section"].contains(tool) else {
            return nil
        }
        let args = (obj["args"] as? [String: Any]) ?? obj
        let query = (args["query"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let source = (args["source"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let path = (args["path"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let startChunk = (args["startChunk"] as? Int) ?? (args["start_chunk"] as? Int)
        let endChunk = (args["endChunk"] as? Int) ?? (args["end_chunk"] as? Int)
        return ToolCall(
            tool: tool,
            query: query,
            source: source,
            path: path,
            startChunk: startChunk,
            endChunk: endChunk
        )
    }

    private static func executeTool(
        _ call: ToolCall,
        defaultSourceTypes: Set<Int>?,
        allHits: inout [ScreenMemorySearchHit]
    ) async -> String {
        switch call.tool {
        case "search_kb":
            guard let q = call.query, !q.isEmpty else { return "缺少检索关键词 query。" }
            let resolvedSourceTypes: Set<Int>?
            switch call.source?.lowercased() {
            case "files": resolvedSourceTypes = [1]
            case "screen": resolvedSourceTypes = [0, 2]
            default: resolvedSourceTypes = defaultSourceTypes
            }
            let scope: Set<Int>?
            if let allowed = defaultSourceTypes, let requested = resolvedSourceTypes {
                scope = allowed.intersection(requested)
                guard scope?.isEmpty == false else { return "当前来源没有匹配记录。" }
            } else {
                scope = resolvedSourceTypes
            }
            let newHits = (try? await ScreenMemoryStore.shared.searchAsync(
                query: q,
                limit: 10,
                sourceTypes: scope
            )) ?? []
            let valid = newHits.filter { $0.matchReason != "暂无直接命中" }
            if valid.isEmpty {
                return "使用关键词「\(q)」未检索到新的直接命中记录。"
            }
            let existingIDs = Set(allHits.map(\.frame.id))
            for hit in valid where !existingIDs.contains(hit.frame.id) {
                allHits.append(hit)
            }
            let lines = valid.prefix(5).enumerated().map { idx, hit in
                let pathNote = hit.frame.urlOrPath.map { " (\($0))" } ?? ""
                let body = String((hit.matchedSnippet ?? hit.frame.ocrText ?? "").prefix(320))
                    .replacingOccurrences(of: "\n", with: " ")
                return "[\(idx + 1)] \(hit.frame.windowTitle)\(pathNote)：\(body)"
            }
            return lines.joined(separator: "\n")

        case "get_doc_outline":
            guard let rawPath = call.path, !rawPath.isEmpty else { return "缺少文件路径 path。" }
            let resolvedPath = resolvePathFromHits(rawPath, hits: allHits)
            let outline = await Task.detached(priority: .userInitiated) {
                (try? ScreenMemoryStore.shared.extractDocumentOutline(path: resolvedPath, maxEntries: 24)) ?? []
            }.value
            if outline.isEmpty {
                return "未找到该文档的目录索引（\(resolvedPath)）。"
            }
            return "文档《\(URL(fileURLWithPath: resolvedPath).lastPathComponent)》目录：\n" + outline.joined(separator: "\n")

        case "read_doc_section":
            guard let rawPath = call.path, !rawPath.isEmpty else { return "缺少文件路径 path。" }
            let resolvedPath = resolvePathFromHits(rawPath, hits: allHits)
            let start = max(1, call.startChunk ?? 1)
            let end = max(start, min(start + 3, call.endChunk ?? (start + 2)))
            let chunks = await Task.detached(priority: .userInitiated) {
                (try? ScreenMemoryStore.shared.fetchFileChunks(path: resolvedPath, range: start...end)) ?? []
            }.value
            if chunks.isEmpty {
                return "未读取到 \(resolvedPath) 的片段 \(start)...\(end)。"
            }
            let combined = chunks.map { "[片段 \($0.chunkNumber)]\n\($0.text)" }.joined(separator: "\n\n")
            return String(combined.prefix(3200))

        default:
            return "不支持的工具：\(call.tool)"
        }
    }

    private static func buildDocumentOutlines(from hits: [ScreenMemorySearchHit]) async -> String {
        var seen = Set<String>()
        var targets: [(path: String, name: String)] = []
        for hit in hits where hit.frame.sourceType == 1 {
            guard let path = hit.frame.urlOrPath, !path.isEmpty,
                  seen.insert(path).inserted else { continue }
            let name = URL(fileURLWithPath: path).lastPathComponent
            targets.append((path: path, name: name))
            if targets.count >= 2 { break }
        }
        guard !targets.isEmpty else { return "" }
        var sections: [String] = []
        for target in targets {
            let entries = await Task.detached(priority: .userInitiated) {
                (try? ScreenMemoryStore.shared.extractDocumentOutline(path: target.path, maxEntries: 16)) ?? []
            }.value
            // 只有多片段长文档才附加大纲，单片段文档无需重复占用上下文。
            guard entries.count > 1 else { continue }
            sections.append("《\(target.name)》\n" + entries.joined(separator: "\n"))
        }
        return sections.joined(separator: "\n\n")
    }

    private static func buildIndexedDocumentCatalog(from hits: [ScreenMemorySearchHit]) -> String {
        var seen = Set<String>()
        var lines: [String] = []
        for hit in hits where hit.frame.sourceType == 1 {
            guard let path = hit.frame.urlOrPath, !path.isEmpty, seen.insert(path).inserted else { continue }
            let chunkNum = ScreenMemoryStore.chunkIndex(fromFrameID: hit.frame.id) + 1
            lines.append("- \(URL(fileURLWithPath: path).lastPathComponent) | 当前命中片段: \(chunkNum) | path: \(path)")
            if lines.count >= 5 { break }
        }
        return lines.joined(separator: "\n")
    }

    /// 容错解析模型传入的路径：支持完整路径或仅传文件名时反查命中列表。
    private static func resolvePathFromHits(_ rawPath: String, hits: [ScreenMemorySearchHit]) -> String {
        if rawPath.hasPrefix("/") { return rawPath }
        let lower = rawPath.lowercased()
        if let matched = hits.first(where: {
            $0.frame.sourceType == 1 && (($0.frame.urlOrPath ?? "").lowercased().hasSuffix(lower)
                || $0.frame.windowTitle.lowercased().contains(lower))
        }), let exact = matched.frame.urlOrPath {
            return exact
        }
        return rawPath
    }
}
