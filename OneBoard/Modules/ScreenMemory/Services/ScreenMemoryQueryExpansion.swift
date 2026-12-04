import Foundation

/// 屏幕记忆离线联想词表：查询 token 命中 key 时补充强相关检索词
/// （同义、书面语、相关品牌与产品、相关界面文字），
/// 让「搜 ai 能带出 gemini/chatgpt」这类语义关联在不依赖本地模型时也即时生效。
/// AI 查询改写的结果会在此基础上继续叠加，两者互为兜底。
enum ScreenMemoryQueryExpansion {

    private static let associations: [String: [String]] = [
        "ai": ["人工智能", "大模型", "llm", "gemini", "chatgpt", "gpt", "claude", "deepseek", "openai", "copilot"],
        "人工智能": ["ai", "大模型", "llm", "gemini", "chatgpt", "claude", "deepseek"],
        "大模型": ["ai", "人工智能", "llm", "gemini", "chatgpt", "deepseek"],
        "llm": ["ai", "大模型", "人工智能"],
        "aigc": ["ai", "大模型"],
        "模型": ["ai", "大模型"],
        "机器学习": ["ai", "模型"],
        "深度学习": ["ai", "神经网络"],
        "openai": ["chatgpt", "gpt", "ai"],
        "chatgpt": ["openai", "gpt", "ai"],
        "gpt": ["chatgpt", "openai", "ai"],
        "gemini": ["google", "deepmind", "ai"],
        "claude": ["anthropic", "ai"],
        "deepseek": ["ai", "大模型"],
        "copilot": ["ai", "github"],
        "siri": ["apple", "ai"],
        "ollama": ["ai", "大模型", "llm"],
        "cursor": ["ai", "编辑器"],
    ]

    /// 返回与查询 token 匹配的联想词集合（不含原词）。
    static func associatedTerms(for tokens: [String]) -> Set<String> {
        var result: Set<String> = []
        for token in tokens {
            if let terms = associations[token.lowercased()] {
                result.formUnion(terms)
            }
        }
        return result
    }

    /// 清洗 AI 输出的联想词：按逗号/顿号/换行拆分，剥掉 "1. " 序号与项目符号前缀、引号，
    /// 去重并剔除与原查询相同的项。词表词优先，AI 词只做补充，最多保留 `limit` 个。
    static func sanitized(_ raw: String, originalQuery: String, limit: Int = 6) -> [String] {
        let loweredQuery = originalQuery.lowercased()
        var seen = Set<String>()
        var result: [String] = []
        for piece in raw.components(separatedBy: CharacterSet(charactersIn: ",，、·;；\n")) {
            var term = piece.trimmingCharacters(in: .whitespacesAndNewlines)
            // 剥掉 "1. " "2、" "·" 等序号/项目符号前缀。
            while let first = term.first,
                  first.isNumber || first == "." || first == "、" || first == "·" || first == "-" || first == "•" || first == " " {
                term.removeFirst()
            }
            term = term.trimmingCharacters(in: CharacterSet(charactersIn: " .。、·-•\"“”'"))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !term.isEmpty, term.count <= 20 else { continue }
            guard term.lowercased() != loweredQuery else { continue }
            guard seen.insert(term.lowercased()).inserted else { continue }
            result.append(term)
        }
        return Array(result.prefix(limit))
    }
}
