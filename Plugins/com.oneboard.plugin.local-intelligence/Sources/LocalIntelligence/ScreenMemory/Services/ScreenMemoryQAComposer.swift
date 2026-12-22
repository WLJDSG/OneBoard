import Foundation

/// 单轮问答记录（支持多轮追问对话流展示）。
struct ScreenMemoryQATurn: Identifiable, Equatable, Sendable {
    let id: String
    let question: String
    let effectiveSearchQuery: String
    let answer: String
    let usedRelaxedSearch: Bool
    let matchedFactCount: Int
    let evidenceCount: Int
    let createdAt: Date

    init(
        id: String = UUID().uuidString,
        question: String,
        effectiveSearchQuery: String,
        answer: String,
        usedRelaxedSearch: Bool = false,
        matchedFactCount: Int = 0,
        evidenceCount: Int = 0,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.question = question
        self.effectiveSearchQuery = effectiveSearchQuery
        self.answer = answer
        self.usedRelaxedSearch = usedRelaxedSearch
        self.matchedFactCount = matchedFactCount
        self.evidenceCount = evidenceCount
        self.createdAt = createdAt
    }
}

/// 问答管线编排（纯函数层，可单测）：
/// 追问指代消解 → 证据按会话分组 + 注入 L3 长期个人知识 → 组装提示词 → 校验模型答案 → 确定性直答。
enum ScreenMemoryQAComposer {

    // MARK: - 追问指代消解（让第二轮检索不再掉链子）

    private static let coreferencePronouns = [
        "他", "她", "它", "他们", "她们", "那个", "那份", "那天", "那次", "那里",
        "这个", "这份", "这天", "这次", "这里", "里面", "其中", "刚才那个", "上面那个",
        "那", "然后", "为什么", "是不是", "继续", "详细", "展开",
    ]

    /// 当追问包含代词（如「他发了什么链接？」「那份方案预算多少？」）、过短，或不含英文主体词而上文包含英文主体词时，
    /// 按优先级保序提取上一轮问题/答案和已识别实体中的锚点，拼出可供 FTS/向量检索的完整查询词。
    static func rewriteFollowUpQuery(
        followUp: String,
        previousQuestion: String,
        previousAnswer: String,
        previousEntities: [ScreenMemoryEntity] = []
    ) -> String {
        let trimmed = followUp.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return trimmed }

        let currentSubjects = ScreenMemoryStore.extractSubjectTokens(from: trimmed)
        let prevQuestionSubjects = ScreenMemoryStore.extractSubjectTokens(from: previousQuestion)
        let needsContext = coreferencePronouns.contains(where: { trimmed.contains($0) })
            || trimmed.count <= 8
            || (currentSubjects.isEmpty && !prevQuestionSubjects.isEmpty)
        guard needsContext else { return trimmed }

        var anchors: [String] = []
        var seen = Set<String>()
        func addAnchor(_ raw: String) {
            let val = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard val.count >= 2, !seen.contains(val.lowercased()), !trimmed.localizedCaseInsensitiveContains(val) else { return }
            seen.insert(val.lowercased())
            anchors.append(val)
        }

        // 1. 优先保留上一轮问题里的英文/技术主体词（如 hashmap）
        for subj in prevQuestionSubjects {
            if anchors.count >= 3 { break }
            addAnchor(subj)
        }
        // 2. 已识别实体
        for entity in previousEntities.prefix(3) {
            if anchors.count >= 3 { break }
            addAnchor(entity.value)
        }
        // 3. 上一轮结论里的英文/技术主体词
        let prevConclusion = validateAnswer(previousAnswer).conclusion
        for subj in ScreenMemoryStore.extractSubjectTokens(from: prevConclusion) {
            if anchors.count >= 3 { break }
            addAnchor(subj)
        }
        // 4. 保序提取上一轮问题的核心词
        for token in ScreenMemoryTextIndex.tokens(for: previousQuestion) {
            if anchors.count >= 3 { break }
            addAnchor(token)
        }

        guard !anchors.isEmpty else { return trimmed }
        return anchors.prefix(3).joined(separator: " ") + " " + trimmed
    }

    /// 是否为「关于我」类归纳型问题（优先结合 L3 长期个人知识库回答）。
    static func isSelfProfileQuestion(_ question: String) -> Bool {
        let markers = ["关于我", "我平时", "我最近", "我常", "我喜欢", "我习惯", "我在做", "我的项目", "我的工作", "我是谁", "了解我", "记住我"]
        return markers.contains { question.contains($0) }
    }

    // MARK: - 证据分组（P0#2）

    /// 按会话分组的证据组：代表帧 + 会话摘要 + 组内帧数。
    struct EvidenceGroup {
        let representative: ScreenMemorySearchHit
        let sessionSummary: String?
        let frameCount: Int
    }

    /// 把检索命中按会话或规范化路径分组（保留首次出现顺序），每组保留得分最高的代表帧。
    /// 同一本地文件路径最多保留 3 个高分分块，兼顾多章节完整上下文与跨源去重。
    static func groupBySession(_ hits: [ScreenMemorySearchHit], maxGroups: Int = 8) -> [EvidenceGroup] {
        var order: [String] = []
        var groups: [String: (representative: ScreenMemorySearchHit, count: Int, summary: String?)] = [:]
        var fileChunkCounts: [String: Int] = [:]
        for hit in hits {
            let key: String
            if hit.frame.sourceType == 1,
               let rawPath = hit.frame.urlOrPath?.trimmingCharacters(in: .whitespacesAndNewlines),
               !rawPath.isEmpty {
                let normalized = (rawPath.hasPrefix("file://") ? (URL(string: rawPath)?.path ?? rawPath) : rawPath).lowercased()
                let seenChunks = fileChunkCounts[normalized, default: 0]
                if seenChunks >= 3 { continue }
                fileChunkCounts[normalized] = seenChunks + 1
                // 首个文件分块与同路径画面帧共享 f:<path> 键以保持跨源去重，其余分块保留独立上下文
                key = seenChunks == 0 ? "f:\(normalized)" : "chunk:\(hit.frame.id)"
            } else if let rawPath = hit.frame.urlOrPath?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !rawPath.isEmpty,
                      (rawPath.hasPrefix("/") || rawPath.hasPrefix("file://")) {
                let normalized = rawPath.hasPrefix("file://")
                    ? (URL(string: rawPath)?.path ?? rawPath)
                    : rawPath
                key = "f:\(normalized.lowercased())"
            } else if let sid = hit.frame.sessionId, !sid.isEmpty {
                key = "s:\(sid)"
            } else {
                key = "id:\(hit.frame.id)"
            }
            if var existing = groups[key] {
                existing.count += 1
                if hit.score > existing.representative.score { existing.representative = hit }
                groups[key] = existing
            } else {
                order.append(key)
                groups[key] = (hit, 1, hit.sessionSummary)
            }
        }
        return order.prefix(maxGroups).compactMap { key in
            guard let g = groups[key] else { return nil }
            return EvidenceGroup(representative: g.representative, sessionSummary: g.summary, frameCount: g.count)
        }
    }

    /// 拼问答上下文：前置注入 L3 长期个人知识库事实，再按检索真实相关性拼接命中核心窗口与相邻分块衔接。
    static func composeEvidenceContext(
        hits: [ScreenMemorySearchHit],
        entities: [ScreenMemoryEntity],
        facts: [ScreenMemoryFactRecord] = [],
        queryTerms: [String] = [],
        neighborContextByFrameID: [String: (prev: String?, next: String?)] = [:],
        summaryLimit: Int = 400,
        perFrameLimit: Int = 900,
        maxTotalChars: Int = 5400
    ) -> String {
        var sections: [String] = []
        var usedChars = 0

        if !facts.isEmpty {
            let factLines = facts.prefix(4).map { item -> String in
                let countNote = item.evidenceCount > 1 ? "（印证 \(item.evidenceCount) 次）" : ""
                return "- [\(item.categoryEnum.displayName)] \(item.subject)：\(item.fact)\(countNote)"
            }
            let factSection = "关于用户的长期个人知识库（已沉淀事实，回答「关于我/偏好/项目/关系」时优先参考）：\n" + factLines.joined(separator: "\n")
            sections.append(factSection)
            usedChars += factSection.count
        }

        // 保留检索真实相关性顺序，剔除「暂无直接命中」的低相关占位项
        let relevantHits = hits.filter { $0.matchReason != "暂无直接命中" }
        let orderedHits = relevantHits
        let groups = groupBySession(orderedHits, maxGroups: 8)
        for (idx, group) in groups.enumerated() {
            if usedChars >= maxTotalChars { break }
            let frame = group.representative.frame
            let time = Date(timeIntervalSince1970: frame.capturedAt).formatted(date: .abbreviated, time: .shortened)
            var lines: [String] = []
            if group.frameCount > 1 {
                lines.append("（同场景还有 \(group.frameCount - 1) 张相近画面）")
            }
            if let summary = group.sessionSummary, !summary.isEmpty {
                lines.append("会话摘要：\(String(summary.prefix(summaryLimit)))")
            }
            let body = frame.ocrText ?? frame.inputText ?? ""
            let baseLimit = (frame.sourceType == 1 && queryTerms.isEmpty) ? max(perFrameLimit, 1200) : perFrameLimit
            let effectiveLimit = min(baseLimit, max(260, maxTotalChars - usedChars))
            if !body.isEmpty {
                let window: String?
                if !queryTerms.isEmpty {
                    window = ScreenMemoryTextIndex.matchedContextWindow(
                        in: body,
                        matching: queryTerms,
                        contextLines: 4,
                        maxChars: effectiveLimit
                    )
                } else if let matched = group.representative.matchedSnippet, !matched.isEmpty,
                          let range = body.range(of: matched) {
                    let start = body.index(range.lowerBound, offsetBy: -120, limitedBy: body.startIndex) ?? body.startIndex
                    let end = body.index(start, offsetBy: effectiveLimit, limitedBy: body.endIndex) ?? body.endIndex
                    window = String(body[start..<end])
                } else {
                    window = String(body.prefix(effectiveLimit))
                }
                if let window, !window.isEmpty {
                    if let neighbor = neighborContextByFrameID[frame.id] {
                        let neighborBudget = max(0, min(320, (maxTotalChars - usedChars - window.count) / 2))
                        if neighborBudget >= 60 {
                            if let prev = neighbor.prev, !prev.isEmpty {
                                lines.append("[上文衔接] \(String(prev.suffix(neighborBudget)))")
                            }
                            lines.append(window)
                            if let next = neighbor.next, !next.isEmpty {
                                lines.append("[下文衔接] \(String(next.prefix(neighborBudget)))")
                            }
                        } else {
                            lines.append(window)
                        }
                    } else {
                        lines.append(window)
                    }
                }
            }
            if lines.count <= (group.frameCount > 1 ? 1 : 0) {
                lines.append(String(frame.windowTitle.prefix(effectiveLimit)))
            }
            let section = "[\(idx + 1)] \(time) \(frame.appName) - \(frame.windowTitle)\n" + lines.joined(separator: "\n")
            sections.append(section)
            usedChars += section.count
        }

        if !entities.isEmpty {
            let entityLine = entities
                .map { "\($0.type.displayName) \($0.value)" }
                .joined(separator: "；")
            sections.append("记忆中匹配到的实体：\(entityLine)（回答涉及这些对象时优先采用）")
        }
        return sections.joined(separator: "\n\n")
    }

    // MARK: - 提示词

    /// 供本地小模型使用的系统级约束：严格优先本机记录；若本机仅部分覆盖，先述本机内容再分段补充通用知识参考。
    static let qaSystemInstructions = """
    你是本机记忆与个人知识库问答助手。
    你必须优先且严格根据用户提供的「个人知识库」与「本机记录（文件/画面/剪贴板）」原文回答问题，禁止编造记录里没有的人名、文件、时间或事件。
    输出格式要求：
    1. 先用 1 句给出直接结论；若涉及原理、步骤或对比，用简洁 Markdown 要点（`- **重点**：说明`，术语/命令用反引号，最多 5 点，禁止重复列举）。
    2. 若本机记录只覆盖了部分信息（例如只记录了用法或零散片段，未直接解释原理），先如实归纳本机命中的内容并标注来源，再另起一段以「**通用知识参考（非本机记录）**」开头简明补充核心原理解释。
    3. 最后一行以「来源：」开头列出命中的时间、应用或文件名（若来自长期知识库可写「个人知识库」）。
    4. 若是纯个人隐私/事件查询（如「我昨天和谁聊过天」「刚才复制了什么」）且所有记录都完全无关：只输出一行「未在记忆中找到」。
    5. 若记录下方附带「文档完整大纲」，回答章节数量或全文结构时必须严格按大纲完整列出，禁止仅凭截断片段推断章节总数。
    """

    /// 问答提示词。支持多轮追问历史（保留最近 3 轮）以及长期个人知识库回答。
    static func qaPrompt(
        question: String,
        context: String,
        followUp: (question: String, answer: String)? = nil,
        historyTurns: [ScreenMemoryQATurn] = []
    ) -> String {
        var rules = """
        基于以下本机历史记忆（长期个人知识库、屏幕画面、电脑文件与剪贴板），回答用户问题。
        开头写一句结论，省略回答标题；若需要展开步骤或原理，使用简洁 Markdown 要点（`- **重点**：说明`，最多 5 点）；最后一行以"来源："开头列出时间、应用或文件名。
        硬性规则：
        1. 第一句给出结论，省略回答标题，不许只写来源或只写文件名；
        2. 所有人名、应用名、文件名、时间必须取自下方记录原文；记录里没有的禁止编造；
        3. 若本机记录只提到相关用法或片段而未完整解释所问原理，先说明本机记录里有什么，再另起一段写「**通用知识参考（非本机记录）**」补充准确解释；
        4. 不要多余套话、不要复述问题、同类功能合并概括、最多列 5 项；
        5. 若是纯个人记录/事件查询且下方记录完全无关，只输出一行「未在记忆中找到」。
        """
        if !historyTurns.isEmpty {
            let recent = historyTurns.suffix(3).map { turn in
                "问：\(turn.question)\n答：\(validateAnswer(turn.answer).conclusion)"
            }.joined(separator: "\n")
            rules += "\n这是多轮对话中的追问，请结合以下前序问答已确认的信息继续回答本轮问题：\n\(recent)"
        } else if let followUp {
            rules += "\n这是基于上一轮问答的追问：结合上一轮的问题与答案回答本轮问题；上一轮答案里已确认的信息可以沿用。\n上一轮问题：\(followUp.question)\n上一轮答案：\(followUp.answer)"
        }
        return """
        \(rules)
        问题：\(question)
        记录：
        \(context)
        """
    }

    // MARK: - 答案校验

    struct AnswerValidation: Equatable {
        var conclusion: String
        var sources: [String]
        var notFound: Bool
        var onlySources: Bool
        var templateLeak: Bool
    }

    static func looksLikeTemplateLeak(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }
        let markers = ["示例：", "示例:", "〈", "《占位", "不要输出", "小节名", "硬性规则", "不要复述问题"]
        return markers.contains { trimmed.contains($0) }
    }

    /// 检测模型是否偷懒只输出了命中的文件名或窗口标题（例如只答「如何安装和使用 wine.txt」）。
    static func looksLikeBareTitleOnly(_ text: String, hits: [ScreenMemorySearchHit]) -> Bool {
        let conclusion = validateAnswer(text).conclusion
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "。.,!！?？:：\"'“”‘’《》【】[]()（） "))
        guard !conclusion.isEmpty, conclusion.count <= 80 else { return false }
        let normalizedConclusion = conclusion.replacingOccurrences(of: " ", with: "").lowercased()
        guard !normalizedConclusion.isEmpty else { return false }

        for hit in hits.prefix(6) {
            var candidates: [String] = []
            let title = hit.frame.windowTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            if !title.isEmpty {
                candidates.append(title)
                if let range = title.range(of: "（片段") ?? title.range(of: "(片段") {
                    candidates.append(String(title[..<range.lowerBound]))
                }
            }
            if let path = hit.frame.urlOrPath, !path.isEmpty {
                let last = URL(fileURLWithPath: path).lastPathComponent
                candidates.append(last)
                let stem = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
                candidates.append(stem)
            }
            for rawCandidate in candidates {
                let norm = rawCandidate
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .replacingOccurrences(of: " ", with: "")
                    .lowercased()
                guard norm.count >= 2 else { continue }
                if normalizedConclusion == norm || normalizedConclusion == "文件-\(norm)" || normalizedConclusion == "文件\(norm)" {
                    return true
                }
            }
        }
        return false
    }

    /// 检测小模型解码退化导致的复读循环（如「切换深色、文件索引、切换深色、文件索引…」）。
    static func looksLikeRepetitionLoop(_ text: String) -> Bool {
        let conclusion = validateAnswer(text).conclusion
        let trimmed = conclusion.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 16 else { return false }

        // 1. 顿号/逗号/分号枚举项重复检测：任意词项出现 >= 3 次即视为复读循环。
        let segments = trimmed
            .split(whereSeparator: { "、，,;；".contains($0) })
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.count >= 2 }
        if segments.count >= 6 {
            var counts: [String: Int] = [:]
            for seg in segments {
                let key = seg.lowercased()
                let next = (counts[key] ?? 0) + 1
                if next >= 3 { return true }
                counts[key] = next
            }
        }

        // 2. 连续子串复读检测：任意长度 4...32 的片段连续重复 >= 3 次。
        let chars = Array(trimmed)
        if chars.count >= 12 {
            let maxLen = min(32, chars.count / 3)
            if maxLen >= 4 {
                for len in 4...maxLen {
                    var i = 0
                    while i + len * 3 <= chars.count {
                        let a = chars[i..<(i + len)]
                        let b = chars[(i + len)..<(i + len * 2)]
                        if a == b {
                            let c = chars[(i + len * 2)..<(i + len * 3)]
                            if a == c { return true }
                        }
                        i += 1
                    }
                }
            }
        }
        return false
    }

    /// 清理小模型复读退化输出：对枚举项去重保序，并截去末尾悬挂分隔符。
    static func sanitizeRepetitiveAnswer(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return trimmed }

        let head: String
        let tailSource: String?
        if let range = trimmed.range(of: "来源：") {
            head = String(trimmed[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            tailSource = String(trimmed[range.lowerBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            head = trimmed
            tailSource = nil
        }

        var cleanedHead = head
        if looksLikeRepetitionLoop(head) {
            let rawParts = head.split(separator: "、", omittingEmptySubsequences: false).map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            if rawParts.count >= 4 {
                var seen = Set<String>()
                var unique: [String] = []
                for part in rawParts where !part.isEmpty {
                    let key = part.lowercased()
                    if seen.insert(key).inserted {
                        unique.append(part)
                    }
                }
                cleanedHead = unique.joined(separator: "、")
            } else {
                cleanedHead = collapseConsecutiveRepeats(head)
            }
            cleanedHead = cleanedHead.trimmingCharacters(in: CharacterSet(charactersIn: "、，,;； "))
            if !cleanedHead.isEmpty, !"。！？.!?".contains(cleanedHead.last!) {
                cleanedHead += "。"
            }
        }

        if let tailSource, !tailSource.isEmpty {
            return cleanedHead.isEmpty ? tailSource : "\(cleanedHead)\n\(tailSource)"
        }
        return cleanedHead
    }

    private static func collapseConsecutiveRepeats(_ text: String) -> String {
        var chars = Array(text)
        var changed = true
        var passes = 0
        while changed && passes < 4 {
            changed = false
            passes += 1
            let maxLen = min(32, chars.count / 2)
            guard maxLen >= 4 else { break }
            outer: for len in (4...maxLen).reversed() {
                var i = 0
                while i + len * 2 <= chars.count {
                    if chars[i..<(i + len)] == chars[(i + len)..<(i + len * 2)] {
                        var end = i + len * 2
                        while end + len <= chars.count && chars[i..<(i + len)] == chars[end..<(end + len)] {
                            end += len
                        }
                        chars.removeSubrange((i + len)..<end)
                        changed = true
                        break outer
                    }
                    i += 1
                }
            }
        }
        return String(chars)
    }

    static func validateAnswer(_ raw: String) -> AnswerValidation {
        let lines = raw.components(separatedBy: .newlines)
        var conclusionLines: [String] = []
        var sources: [String] = []
        var seenSources = Set<String>()

        func appendSources(from text: String) {
            let items = text
                .split(whereSeparator: { "，,、;；".contains($0) })
                .map {
                    $0.trimmingCharacters(in: .whitespacesAndNewlines)
                        .trimmingCharacters(in: CharacterSet(charactersIn: "*"))
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                }
                .filter { !$0.isEmpty }
            for item in items where seenSources.insert(item).inserted {
                sources.append(item)
            }
        }

        for line in lines {
            let trimmedLine = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmedLine.hasPrefix("来源：") || trimmedLine.hasPrefix("来源:") {
                let prefixLen = trimmedLine.hasPrefix("来源：") ? 3 : 3
                let rest = String(trimmedLine.dropFirst(prefixLen))
                appendSources(from: rest)
            } else if let range = line.range(of: "来源：") ?? line.range(of: "来源:") {
                let headPart = String(line[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !headPart.isEmpty {
                    conclusionLines.append(headPart)
                }
                let rest = String(line[range.upperBound...])
                appendSources(from: rest)
            } else {
                conclusionLines.append(line)
            }
        }

        let conclusion = conclusionLines
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let hasGeneralFallbackSection = raw.contains("通用知识参考") || raw.contains("结合前文补充")
        let hasNotFoundMarker = raw.contains("未在屏幕历史中找到") || raw.contains("未在记忆中找到")
        let notFound = hasNotFoundMarker && !hasGeneralFallbackSection && conclusion.count < 48
        return AnswerValidation(
            conclusion: conclusion,
            sources: sources,
            notFound: notFound,
            onlySources: conclusion.isEmpty && !sources.isEmpty,
            templateLeak: looksLikeTemplateLeak(raw)
        )
    }

    static func finalizeAnswer(_ raw: String) -> String? {
        let body = ScreenMemoryTextIndex.removingAnswerHeading(raw)
        var answer = sanitizeRepetitiveAnswer(body)
        guard !answer.isEmpty else { return nil }
        let validation = validateAnswer(answer)
        if validation.onlySources {
            answer = "记忆里找到了相关记录，但没能提炼出结论：\n" + answer
        }
        return answer
    }

    // MARK: - 确定性直答（零模型，稳准快）

    static func isDirectEntityQuestion(_ question: String, entities: [ScreenMemoryEntity]) -> Bool {
        guard question.contains("谁") else { return false }
        return entities.contains { $0.type == .person }
    }

    static func isDirectClipboardQuestion(_ question: String) -> Bool {
        let markers = ["复制了什么", "刚复制", "剪贴板", "拷贝了什么"]
        return markers.contains { question.contains($0) }
    }

    static func directEntityAnswer(
        question: String,
        entities: [ScreenMemoryEntity],
        hits: [ScreenMemorySearchHit]
    ) -> String? {
        let persons = entities.filter { $0.type == .person }.prefix(3)
        guard question.contains("谁"), !persons.isEmpty else { return nil }

        var segments: [String] = []
        var sources: [String] = []
        for person in persons {
            let matched = hits.first { $0.frame.windowTitle.localizedCaseInsensitiveContains(person.value) }
            guard let hit = matched ?? hits.first else { return nil }
            let time = Date(timeIntervalSince1970: hit.frame.capturedAt).formatted(date: .abbreviated, time: .shortened)
            let app = hit.frame.appName
            segments.append("你在\(app)里和\(person.value)聊过天（\(time)）")
            sources.append("\(time) \(app)（\(person.value)）")
        }
        return segments.joined(separator: "；") + "。\n来源：" + sources.joined(separator: "；")
    }

    /// 问「刚才复制了什么」时，直接用最新剪贴板记忆拼确定性结论。
    static func directClipboardAnswer(question: String, hits: [ScreenMemorySearchHit]) -> String? {
        guard isDirectClipboardQuestion(question) else { return nil }
        let clips = hits.filter { $0.frame.sourceType == 2 }.prefix(3)
        guard !clips.isEmpty else { return nil }
        var segments: [String] = []
        var sources: [String] = []
        for hit in clips {
            let time = Date(timeIntervalSince1970: hit.frame.capturedAt).formatted(date: .abbreviated, time: .shortened)
            let snippet = String((hit.frame.ocrText ?? hit.frame.windowTitle).replacingOccurrences(of: "\n", with: " ").prefix(48))
            segments.append("「\(snippet)」")
            sources.append("\(time) 剪贴板")
        }
        return "你最近复制过：" + segments.joined(separator: "；") + "。\n来源：" + sources.joined(separator: "；")
    }

    /// 模型不可用时，对「关于我」类问题的长期知识库兜底直答。
    static func directKnowledgeFallbackAnswer(question: String, facts: [ScreenMemoryFactRecord]) -> String? {
        guard isSelfProfileQuestion(question), !facts.isEmpty else { return nil }
        let lines = facts.prefix(4).map { "\($0.subject)：\($0.fact)" }
        return "根据我记住的关于你的信息：" + lines.joined(separator: "；") + "。\n来源：个人知识库（\(facts.count) 条）"
    }

    /// 本地模型未就绪或生成为空时，基于已命中的知识库与记忆记录拼出确定性证据摘要，避免「问一句」无响应。
    static func deterministicEvidenceFallbackAnswer(
        question: String,
        hits: [ScreenMemorySearchHit],
        facts: [ScreenMemoryFactRecord],
        unavailableReason: String?,
        queryTerms: [String] = []
    ) -> String {
        var parts: [String] = []
        if !facts.isEmpty {
            let factLines = facts.prefix(3).map { "\($0.subject)：\($0.fact)" }
            parts.append("知识库相关记录：" + factLines.joined(separator: "；"))
        }

        let effectiveTerms = queryTerms.isEmpty ? ScreenMemoryTextIndex.tokens(for: question) : queryTerms
        let filteredHits = hits.filter { hit in
            guard hit.matchReason != "暂无直接命中" else { return false }
            if hit.frame.sourceType == 0,
               let text = hit.frame.ocrText,
               text.contains("回想窗口") {
                return false
            }
            return true
        }
        let hasFileHits = filteredHits.contains { $0.frame.sourceType == 1 }
        let displayHits = (hasFileHits ? filteredHits.filter { $0.frame.sourceType != 0 } : filteredHits)
            .sorted { lhs, rhs in
                let lt = lhs.frame.sourceType == 1 ? 2 : (lhs.frame.sourceType == 2 ? 1 : 0)
                let rt = rhs.frame.sourceType == 1 ? 2 : (rhs.frame.sourceType == 2 ? 1 : 0)
                if lt != rt { return lt > rt }
                return lhs.score > rhs.score
            }

        var sources: [String] = []
        var hitLines: [String] = []
        for hit in displayHits.prefix(3) {
            let time = Date(timeIntervalSince1970: hit.frame.capturedAt).formatted(date: .abbreviated, time: .shortened)
            let label: String
            switch hit.frame.sourceType {
            case 1:
                let name = hit.frame.urlOrPath.map { URL(fileURLWithPath: $0).lastPathComponent } ?? hit.frame.windowTitle
                label = "文件《\(name)》"
            case 2:
                label = "剪贴板"
            default:
                label = hit.frame.appName
            }
            var rawBody = hit.frame.ocrText ?? hit.frame.inputText ?? ""
            if hit.frame.sourceType == 1, hit.frame.id.contains("#"), let nl = rawBody.firstIndex(of: "\n") {
                let after = String(rawBody[rawBody.index(after: nl)...]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !after.isEmpty { rawBody = after }
            }
            let rawSnippet: String
            if let matched = hit.matchedSnippet?.trimmingCharacters(in: .whitespacesAndNewlines), !matched.isEmpty {
                rawSnippet = matched
            } else if let window = ScreenMemoryTextIndex.matchedContextWindow(
                in: rawBody,
                matching: effectiveTerms,
                contextLines: 2,
                maxChars: 240
            ), !window.isEmpty {
                rawSnippet = window
            } else {
                rawSnippet = rawBody.components(separatedBy: .newlines).first(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
                    ?? hit.frame.windowTitle
            }
            let maxLen = hit.frame.sourceType == 1 ? 240 : 120
            let normalized = rawSnippet
                .components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .prefix(3)
                .joined(separator: " ")
            let snippet = String(normalized.prefix(maxLen))
            if !snippet.isEmpty {
                hitLines.append("- **\(label)**：\(snippet)")
            }
            sources.append("\(time) \(label)")
        }
        if !hitLines.isEmpty {
            parts.append("最相关记忆：\n" + hitLines.joined(separator: "\n"))
        }

        if parts.isEmpty {
            let reasonNote = unavailableReason.map { "（\($0)）" } ?? ""
            return "未在当前记忆或知识库中找到与「\(question)」直接相关的记录\(reasonNote)。"
        }

        let note = unavailableReason ?? "本地模型未就绪，已直接为你整理命中的本机记录"
        let sourceLine = sources.isEmpty ? "个人知识库（\(facts.count) 条）" : sources.joined(separator: "；")
        return "（\(note)）\n" + parts.joined(separator: "\n") + "\n来源：" + sourceLine
    }
}
