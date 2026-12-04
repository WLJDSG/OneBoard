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
    ]

    /// 当追问包含代词（如「他发了什么链接？」「那份方案预算多少？」）或过短时，
    /// 结合上一轮问题/答案和已识别实体，拼出可供 FTS/向量检索的完整查询词。
    static func rewriteFollowUpQuery(
        followUp: String,
        previousQuestion: String,
        previousAnswer: String,
        previousEntities: [ScreenMemoryEntity] = []
    ) -> String {
        let trimmed = followUp.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return trimmed }

        let needsContext = coreferencePronouns.contains(where: { trimmed.contains($0) }) || trimmed.count <= 8
        guard needsContext else { return trimmed }

        var anchors: [String] = []
        var seen = Set<String>()
        func addAnchor(_ raw: String) {
            let val = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard val.count >= 2, !seen.contains(val.lowercased()), !trimmed.localizedCaseInsensitiveContains(val) else { return }
            seen.insert(val.lowercased())
            anchors.append(val)
        }

        for entity in previousEntities.prefix(3) {
            addAnchor(entity.value)
        }
        // 从上一轮结论（剥离「来源：」行）与上一轮问题中提取核心词。
        let prevConclusion = validateAnswer(previousAnswer).conclusion
        for token in ScreenMemoryTextIndex.tokens(for: previousQuestion + " " + prevConclusion) {
            if anchors.count >= 4 { break }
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
    /// 同一本地文件路径同时出现在「画面预览」与「文件索引」时按路径跨源合并，避免重复占掉证据位。
    static func groupBySession(_ hits: [ScreenMemorySearchHit], maxGroups: Int = 6) -> [EvidenceGroup] {
        var order: [String] = []
        var groups: [String: (representative: ScreenMemorySearchHit, count: Int, summary: String?)] = [:]
        for hit in hits {
            let key: String
            if let rawPath = hit.frame.urlOrPath?.trimmingCharacters(in: .whitespacesAndNewlines),
               !rawPath.isEmpty,
               (hit.frame.sourceType == 1 || rawPath.hasPrefix("/") || rawPath.hasPrefix("file://")) {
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

    /// 拼问答上下文：前置注入 L3 长期个人知识库事实，再附会话分组证据与实体行。
    static func composeEvidenceContext(
        hits: [ScreenMemorySearchHit],
        entities: [ScreenMemoryEntity],
        facts: [ScreenMemoryFactRecord] = [],
        summaryLimit: Int = 500,
        perFrameLimit: Int = 600
    ) -> String {
        var sections: [String] = []

        if !facts.isEmpty {
            let factLines = facts.prefix(6).map { item -> String in
                let countNote = item.evidenceCount > 1 ? "（印证 \(item.evidenceCount) 次）" : ""
                return "- [\(item.categoryEnum.displayName)] \(item.subject)：\(item.fact)\(countNote)"
            }
            sections.append("关于用户的长期个人知识库（已沉淀事实，回答「关于我/偏好/项目/关系」时优先参考）：\n" + factLines.joined(separator: "\n"))
        }

        let groups = groupBySession(hits, maxGroups: 6)
        for (idx, group) in groups.enumerated() {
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
            if !body.isEmpty {
                lines.append(String(body.prefix(perFrameLimit)))
            }
            if lines.count <= (group.frameCount > 1 ? 1 : 0) {
                lines.append(String(frame.windowTitle.prefix(perFrameLimit)))
            }
            sections.append("[\(idx + 1)] \(time) \(frame.appName) - \(frame.windowTitle)\n" + lines.joined(separator: "\n"))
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

    /// 问答提示词。支持多轮追问历史（保留最近 3 轮）以及长期个人知识库回答。
    static func qaPrompt(
        question: String,
        context: String,
        followUp: (question: String, answer: String)? = nil,
        historyTurns: [ScreenMemoryQATurn] = []
    ) -> String {
        var rules = """
        基于以下本机历史记忆（长期个人知识库、屏幕画面、电脑文件与剪贴板），回答用户问题。
        输出必须严格为两行：第一行用一句完整的话直接回答问题，第二行以"来源："开头列出时间、应用或文件名（若来自长期知识库可写"个人知识库"）。
        硬性规则：
        1. 第一行必须直接回答问题，不许只写来源；
        2. 所有人名、应用名、文件名、时间必须取自下方记录原文；记录里没有的禁止编造；
        3. 不要标题、不要复述问题、不要出现"示例""记录""问题"这些字眼或任何说明性文字；
        4. 若需要列举多项，同类功能合并概括、最多列 6 项，禁止重复列举或逐字照抄界面按钮；
        5. 记忆里没有答案就只输出一行：未在记忆中找到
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
        let markers = ["示例", "〈", "《占位", "不要输出", "小节名", "禁止", "硬性规则"]
        return markers.contains { trimmed.contains($0) }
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
        let notFound = raw.contains("未在屏幕历史中找到") || raw.contains("未在记忆中找到")
        var conclusion = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        var sources: [String] = []
        if let range = raw.range(of: "来源：") {
            let head = String(raw[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            let rest = String(raw[range.upperBound...])
            sources = rest
                .split(whereSeparator: { "，,、;；".contains($0) })
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            conclusion = head.isEmpty ? "" : head
        }
        return AnswerValidation(
            conclusion: conclusion,
            sources: sources,
            notFound: notFound,
            onlySources: conclusion.isEmpty && !sources.isEmpty,
            templateLeak: looksLikeTemplateLeak(raw)
        )
    }

    static func finalizeAnswer(_ raw: String) -> String? {
        var answer = sanitizeRepetitiveAnswer(raw)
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
}
