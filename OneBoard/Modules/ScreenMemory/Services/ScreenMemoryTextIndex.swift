import Foundation
import NaturalLanguage

/// 屏幕记忆文本索引工具：中文 bigram 切分 + 口语词过滤 + 重叠度计算。
/// 检索召回与采集去重共用同一套规则，保证「写入时怎么切、查询时就怎么切」。
enum ScreenMemoryTextIndex {

    /// 口语/停用词：这些词不进检索索引，否则会掩盖真正的关键词。
    static let stopWords: Set<String> = [
        "的", "了", "在", "是", "我", "你", "他", "她", "它", "们",
        "帮", "帮我", "帮忙", "找", "找下", "找一下", "查", "查下", "查一下",
        "刚才", "刚刚", "之前", "以前", "这个", "那个", "一个", "一下",
        "和", "跟", "与", "对", "把", "被", "给", "谁", "什么", "哪",
        "说过", "说", "讲", "提到", "里面", "上面", "下面", "看", "看到",
        "please", "find", "show", "the", "a", "an", "of", "for", "me"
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
        return Array(Set(result))
    }

    /// FTS 查询表达式：每个 token 加引号做精确短语匹配，用 OR 连接。
    static func ftsExpression(for tokens: [String]) -> String? {
        guard !tokens.isEmpty else { return nil }
        return tokens
            .map { "\"" + $0.replacingOccurrences(of: "\"", with: "") + "\"" }
            .joined(separator: " OR ")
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

    /// 两段文本的 token Jaccard 重叠度，用于采集去重与 MMR 去重。
    static func overlap(_ lhs: String, _ rhs: String) -> Double {
        let a = Set(tokens(for: lhs))
        let b = Set(tokens(for: rhs))
        guard !a.isEmpty, !b.isEmpty else { return 0 }
        let intersection = a.intersection(b).count
        return Double(intersection) / Double(min(a.count, b.count))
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
}
