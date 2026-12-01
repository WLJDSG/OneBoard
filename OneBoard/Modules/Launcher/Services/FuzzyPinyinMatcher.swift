import Foundation

/// 预计算的中文/全拼/拼音首字母/英文词首索引条目。
struct SearchIndexEntry: Equatable, Sendable {
    let original: String
    let lower: String
    let pinyinFull: String
    let pinyinTokens: [String]
    let pinyinInitials: String
    let wordInitials: String

    init(text: String) {
        self.original = text
        self.lower = text.lowercased()

        let camelSpaced = text.replacingOccurrences(
            of: "([a-z0-9])([A-Z])",
            with: "$1 $2",
            options: .regularExpression
        )
        let mutable = NSMutableString(string: camelSpaced) as CFMutableString
        CFStringTransform(mutable, nil, kCFStringTransformToLatin, false)
        CFStringTransform(mutable, nil, kCFStringTransformStripDiacritics, false)
        let latin = (mutable as String).lowercased()

        let tokens = latin
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
        self.pinyinTokens = tokens
        self.pinyinFull = tokens.joined()
        self.pinyinInitials = tokens.compactMap { $0.first.map(String.init) }.joined()

        let rawWords = camelSpaced
            .lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
        self.wordInitials = rawWords.compactMap { $0.first.map(String.init) }.joined()
    }
}

/// 纯函数拼音/英文模糊匹配与 Frecency 打分器。
enum FuzzyPinyinMatcher {
    static func matchScore(query rawQuery: String, against entries: [SearchIndexEntry]) -> Double {
        let trimmed = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return 0 }
        let normalized = trimmed
            .lowercased()
            .components(separatedBy: .whitespacesAndNewlines)
            .joined()
        guard !normalized.isEmpty else { return 0 }

        var best = 0.0
        for entry in entries {
            best = max(best, score(normalizedQuery: normalized, rawLowerQuery: trimmed.lowercased(), entry: entry))
        }
        return best
    }

    static func combinedScore(
        matchScore: Double,
        useCount: Int,
        lastUsedAt: Date?,
        now: Date = Date()
    ) -> Double {
        guard matchScore > 0 else { return 0 }
        return matchScore + frecencyBonus(useCount: useCount, lastUsedAt: lastUsedAt, now: now)
    }

    static func frecencyBonus(useCount: Int, lastUsedAt: Date?, now: Date = Date()) -> Double {
        guard useCount > 0 else { return 0 }
        let frequency = log2(Double(useCount) + 1.0) * 6.0
        let recencyMultiplier: Double
        if let lastUsedAt {
            let hours = max(0, now.timeIntervalSince(lastUsedAt) / 3600.0)
            if hours < 1 { recencyMultiplier = 1.5 }
            else if hours < 24 { recencyMultiplier = 1.25 }
            else if hours < 24 * 7 { recencyMultiplier = 1.0 }
            else { recencyMultiplier = 0.7 }
        } else {
            recencyMultiplier = 0.7
        }
        return min(30.0, frequency * recencyMultiplier)
    }

    private static func score(normalizedQuery: String, rawLowerQuery: String, entry: SearchIndexEntry) -> Double {
        let compactOriginal = entry.lower.components(separatedBy: .whitespacesAndNewlines).joined()

        if entry.lower == rawLowerQuery || compactOriginal == normalizedQuery {
            return 120
        }
        if entry.lower.hasPrefix(rawLowerQuery) || compactOriginal.hasPrefix(normalizedQuery) {
            return 108
        }
        if !entry.pinyinFull.isEmpty && entry.pinyinFull == normalizedQuery {
            return 104
        }
        if !entry.pinyinInitials.isEmpty && entry.pinyinInitials == normalizedQuery {
            return 100
        }
        if !entry.pinyinInitials.isEmpty && entry.pinyinInitials.hasPrefix(normalizedQuery) {
            return 94
        }
        if !entry.wordInitials.isEmpty && entry.wordInitials.hasPrefix(normalizedQuery) {
            return 92
        }
        if !entry.pinyinFull.isEmpty && entry.pinyinFull.hasPrefix(normalizedQuery) {
            return 90
        }
        if entry.lower.contains(rawLowerQuery) || compactOriginal.contains(normalizedQuery) {
            return 84
        }
        if !entry.pinyinFull.isEmpty && entry.pinyinFull.contains(normalizedQuery) {
            return 78
        }
        if !entry.pinyinInitials.isEmpty && entry.pinyinInitials.contains(normalizedQuery) {
            return 75
        }
        if matchesSyllablePrefixes(query: normalizedQuery, tokens: entry.pinyinTokens) {
            return 72
        }
        if isSubsequence(normalizedQuery, in: compactOriginal) {
            return 60
        }
        if !entry.pinyinFull.isEmpty && isSubsequence(normalizedQuery, in: entry.pinyinFull) {
            return 52
        }
        return 0
    }

    /// 跨音节前缀匹配：例如 `wex` 命中 `["wei", "xin"]` (`we` + `x`)。
    private static func matchesSyllablePrefixes(query: String, tokens: [String]) -> Bool {
        guard !query.isEmpty, !tokens.isEmpty else { return false }
        let qChars = Array(query)
        let tChars = tokens.map { Array($0) }

        func dfs(qIndex: Int, tIndex: Int) -> Bool {
            if qIndex == qChars.count { return true }
            if tIndex >= tChars.count { return false }

            // 选项 1：跳过当前音节
            if dfs(qIndex: qIndex, tIndex: tIndex + 1) { return true }

            // 选项 2：在当前音节匹配 1...k 个前缀字符
            let token = tChars[tIndex]
            var matched = 0
            while qIndex + matched < qChars.count,
                  matched < token.count,
                  qChars[qIndex + matched] == token[matched] {
                matched += 1
                if dfs(qIndex: qIndex + matched, tIndex: tIndex + 1) {
                    return true
                }
            }
            return false
        }

        return dfs(qIndex: 0, tIndex: 0)
    }

    private static func isSubsequence(_ needle: String, in haystack: String) -> Bool {
        guard needle.count >= 2 else { return false }
        var nIdx = needle.startIndex
        for ch in haystack {
            if ch == needle[nIdx] {
                nIdx = needle.index(after: nIdx)
                if nIdx == needle.endIndex { return true }
            }
        }
        return false
    }
}
