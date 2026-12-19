import Foundation
import NaturalLanguage

/// 屏幕记忆文本索引工具：中文 bigram 切分 + 口语词过滤 + 重叠度计算。
/// 检索召回与采集去重共用同一套规则，保证「写入时怎么切、查询时就怎么切」。
enum ScreenMemoryTextIndex {
    static func removingAnswerHeading(_ raw: String) -> String {
        raw.replacingOccurrences(
            of: #"^\s*(?:#{1,6}\s*)?(?:\*\*)?直接回答(?:\*\*)?[ \t]*[：:](?:\*\*)?\s*"#,
            with: "", options: .regularExpression)
    }


    /// 口语/停用词：这些词不进检索索引，否则会掩盖真正的关键词。
    static let stopWords: Set<String> = [
        "的", "了", "在", "是", "我", "你", "他", "她", "它", "们",
        "帮", "帮我", "帮忙", "找", "找下", "找一下", "查", "查下", "查一下",
        "刚才", "刚刚", "之前", "以前", "这个", "那个", "一个", "一下",
        "和", "跟", "与", "对", "把", "被", "给", "谁", "什么", "哪",
        "怎么", "怎样", "如何", "为什么", "为啥", "哪里", "哪儿", "哪个", "哪些",
        "多少", "干什么", "干嘛", "是不是", "能不能", "吗", "呢", "啊", "吧", "用", "么用",
        "那是", "那他", "那她", "那它", "然后", "就是", "已经", "或者", "因为", "所以",
        "说过", "说", "讲", "提到", "里面", "上面", "下面", "看", "看到",
        "please", "find", "show", "the", "a", "an", "of", "for", "me",
        "how", "what", "why", "where", "when", "who", "to", "use", "is", "are", "do", "does"
    ]

    /// 把任意文本切成检索 token：英文/数字按词保留，中文按相邻二字 bigram 切分。
    /// 例：「谁和我说siri很蠢」→ ["谁和", "和我", "我说", "siri", "很蠢"]
    static func tokens(for text: String, dropStopWords: Bool = true) -> [String] {
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.string = text
        tokenizer.setLanguage(.simplifiedChinese)

        // 先用 NLTokenizer 拿到词边界，英文/数字直接用原词；中文逐字合并成连续段后切 bigram。
        var rawTokens: [String] = []
        tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
            rawTokens.append(String(text[range]).lowercased())
            return true
        }

        var result: [String] = []
        var chineseRun = ""
        func flushRun() {
            guard !chineseRun.isEmpty else { return }
            let chars = Array(chineseRun)
            if chars.count == 1 {
                let single = chineseRun
                if !dropStopWords || !stopWords.contains(single) { result.append(single) }
            } else {
                for i in 0..<(chars.count - 1) {
                    let bigram = String(chars[i...i + 1])
                    if !dropStopWords || !stopWords.contains(bigram) { result.append(bigram) }
                }
            }
            chineseRun = ""
        }
        for token in rawTokens where !token.isEmpty {
            let isChinese = token.unicodeScalars.allSatisfy { $0.value > 0x2E80 }
            if isChinese {
                // 单字若本身是口语词（如「帮」「找」「我」）直接丢弃，不参与 bigram 拼接。
                if dropStopWords && stopWords.contains(token) {
                    flushRun()
                    continue
                }
                chineseRun += token
            } else {
                flushRun()
                if !dropStopWords || !stopWords.contains(token) { result.append(token) }
            }
        }
        flushRun()
        var seen = Set<String>()
        var ordered: [String] = []
        ordered.reserveCapacity(result.count)
        for token in result where seen.insert(token).inserted {
            ordered.append(token)
        }
        return ordered
    }

    /// FTS 查询表达式：每个 token 加引号做精确短语匹配，用 OR 连接。
    static func ftsExpression(for tokens: [String]) -> String? {
        guard !tokens.isEmpty else { return nil }
        return tokens
            .map { "\"" + $0.replacingOccurrences(of: "\"", with: "") + "\"" }
            .joined(separator: " OR ")
    }

    /// FTS 精确合取表达式：每个 token 加引号并用 AND 连接，用于无英文主体词时的多词聚焦召回。
    static func ftsAndExpression(for tokens: [String]) -> String? {
        guard !tokens.isEmpty else { return nil }
        return tokens
            .map { "\"" + $0.replacingOccurrences(of: "\"", with: "") + "\"" }
            .joined(separator: " AND ")
    }

    /// 查询词没有精确命中时，从候选帧词库里找近似词，让「搜 gem 命中 gemini、
    /// 打错 gemni 也能命中 gemini」成立。前缀扩展权重 0.55、单字容错 0.45，
    /// 都低于精确命中（0.8），保证直击优先。
    static func approximateMatches(
        for token: String,
        in dictionary: Set<String>,
        limit: Int = 4
    ) -> [(token: String, weight: Double)] {
        var result: [(token: String, weight: Double)] = []
        // 太短的词做近似匹配噪声太大：前缀至少 3 字符，容错至少 4 字符。
        let allowPrefix = token.count >= 3
        let allowTypo = token.count >= 4
        guard allowPrefix || allowTypo else { return [] }
        for candidate in dictionary where candidate != token {
            if allowPrefix, candidate.hasPrefix(token), candidate.count > token.count {
                result.append((candidate, 0.55))
                continue
            }
            if allowTypo,
               candidate.count >= 3,
               candidate.first == token.first,
               abs(candidate.count - token.count) <= 1,
               editDistance(candidate, token) <= 1 {
                result.append((candidate, 0.45))
            }
        }
        return Array(result.sorted { lhs, rhs in
            if lhs.weight != rhs.weight { return lhs.weight > rhs.weight }
            return lhs.token < rhs.token
        }.prefix(limit))
    }

    /// 两字符串的 Levenshtein 编辑距离（小词表规模下的朴素 DP）。
    static func editDistance(_ lhs: String, _ rhs: String) -> Int {
        let a = Array(lhs), b = Array(rhs)
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var previous = Array(0...b.count)
        for i in 1...a.count {
            var current = [i]
            for j in 1...b.count {
                let substitution = previous[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1)
                current.append(min(previous[j] + 1, current[j - 1] + 1, substitution))
            }
            previous = current
        }
        return previous[b.count]
    }

    /// 两段文本的 token Overlap 重叠度（用于采集去重与事实合并）。
    static func overlap(_ lhs: String, _ rhs: String) -> Double {
        overlap(Set(tokens(for: lhs)), Set(tokens(for: rhs)))
    }

    private static func overlap(_ a: Set<String>, _ b: Set<String>) -> Double {
        guard !a.isEmpty, !b.isEmpty else { return 0 }
        let (smaller, larger) = a.count <= b.count ? (a, b) : (b, a)
        let intersection = smaller.reduce(into: 0) { count, token in
            if larger.contains(token) { count += 1 }
        }
        return Double(intersection) / Double(min(a.count, b.count))
    }

    /// 当前帧只切一次词。逐个比较历史帧，命中后即停，不跨帧缓存识别内容。
    static func isRedundant(_ text: String, in recent: [String]) -> Bool {
        guard !recent.isEmpty else { return false }
        let current = Set(tokens(for: text))
        guard !current.isEmpty else { return false }
        return recent.contains { overlap(Set(tokens(for: $0)), current) > 0.8 }
    }

    /// 两集合的真 Jaccard 相似度（|A ∩ B| / |A ∪ B|），用于检索 MMR 去冗余，防止短文本吞噬长文档。
    static func jaccardSimilarity(_ lhs: Set<String>, _ rhs: Set<String>) -> Double {
        guard !lhs.isEmpty, !rhs.isEmpty else { return 0 }
        let intersection = lhs.intersection(rhs).count
        let union = lhs.count + rhs.count - intersection
        guard union > 0 else { return 0 }
        return Double(intersection) / Double(union)
    }

    /// 从 OCR 全文中找出最匹配查询词的那一句，作为「真正命中的文字」展示。
    static func matchedSnippet(in text: String?, matching queryTokens: [String]) -> String? {
        guard let text, !queryTokens.isEmpty else { return nil }
        let lines = text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        var best: (line: String, score: Int)?
        for line in lines {
            let lineTokens = Set(tokens(for: line, dropStopWords: false))
            let score = queryTokens.filter { lineTokens.contains($0) }.count
            if score > 0, best == nil || score > best!.score {
                best = (line, score)
            }
        }
        return best?.line
    }

    /// 围绕最佳命中行抽取局部上下文窗口，避免把分块开头无关代码/XML 喂给模型或兜底展示。
    static func matchedContextWindow(
        in text: String?,
        matching queryTokens: [String],
        contextLines: Int = 3,
        maxChars: Int = 650
    ) -> String? {
        guard let text else { return nil }
        let lines = text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { line in
                guard !line.isEmpty else { return false }
                // 跳过纯点线/分隔符行
                let stripped = line.trimmingCharacters(in: CharacterSet(charactersIn: ".…·-_=* "))
                return !stripped.isEmpty
            }
        guard !lines.isEmpty else { return nil }

        let normalizedTokens = Array(Set(queryTokens.map { $0.lowercased() }.filter { !$0.isEmpty }))
        var bestIdx: Int?
        var bestScore = 0.0
        if !normalizedTokens.isEmpty {
            for (idx, line) in lines.enumerated() {
                let lineTokens = Set(tokens(for: line, dropStopWords: false))
                let loweredLine = line.lowercased()
                var matchedCount = 0
                for tok in normalizedTokens {
                    if lineTokens.contains(tok) || (tok.count >= 3 && loweredLine.contains(tok)) {
                        matchedCount += 1
                    }
                }
                guard matchedCount > 0 else { continue }
                let coverage = Double(matchedCount) / Double(normalizedTokens.count)
                let score = coverage * 10.0 + Double(matchedCount)
                if score > bestScore {
                    bestScore = score
                    bestIdx = idx
                }
            }
        }

        let startIdx: Int
        let endIdx: Int
        if let bestIdx {
            startIdx = max(0, bestIdx - max(0, contextLines))
            endIdx = min(lines.count - 1, bestIdx + max(0, contextLines))
        } else {
            // 无词面命中时（如纯语义向量命中），优先跳过 import/纯注释/纯 XML 起始噪声行
            let firstMeaningful = lines.firstIndex(where: { line in
                !line.hasPrefix("import ") && !line.hasPrefix("//") && !line.hasPrefix("<")
            }) ?? 0
            startIdx = firstMeaningful
            endIdx = min(lines.count - 1, firstMeaningful + max(2, contextLines * 2))
        }

        let window = lines[startIdx...endIdx].joined(separator: "\n")
        if window.count <= maxChars { return window }
        guard maxChars > 0 else { return nil }
        guard let bestIdx else { return String(window.prefix(maxChars)) }
        // 命中前的长行和单行长段落都可能耗尽预算，围绕最佳行内最长命中词截取。
        let line = lines[bestIdx]
        let offset = normalizedTokens.sorted {
            $0.count == $1.count ? $0 < $1 : $0.count > $1.count
        }.lazy.compactMap { line.range(of: $0, options: .caseInsensitive)?.lowerBound }.first ?? line.startIndex
        let preceding = lines[startIdx..<bestIdx].reduce(0) { $0 + $1.count + 1 }
        let anchor = preceding + line.distance(from: line.startIndex, to: offset)
        let start = min(window.count - maxChars, max(0, anchor - maxChars / 3))
        return String(window.dropFirst(start).prefix(maxChars))
    }
}
