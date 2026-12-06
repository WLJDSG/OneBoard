import AppKit
import CoreGraphics
import Foundation
import GRDB
import NaturalLanguage

/// 屏幕时光机单帧记录（对应数据库表 `screen_memory_frames`）。
struct ScreenMemoryFrameRecord: Codable, FetchableRecord, PersistableRecord, Identifiable, Sendable {
    static let databaseTableName = "screen_memory_frames"

    let id: String
    let capturedAt: TimeInterval
    var sessionId: String?
    let appBundleID: String
    let appName: String
    let windowTitle: String
    let urlOrPath: String?
    let imageRelPath: String
    let dominantColors: String
    var ocrText: String?
    /// 0=待处理 1=完成 2=失败或空 3=识别积压跳过（图片已保留，可稍后重跑）
    var ocrStatus: Int
    var embedding: Data?
    var isEncrypted: Int
    /// 用户在当前画面亲手输入并发送的文字（AX 焦点输入框读取，落盘前过脱敏），检索权重高于 OCR。
    var inputText: String?
    /// 采集意图：0=普通关键帧 1=输入触发 2=慢滑长图 3=快滑低清帧 4=急停补拍 5=视频场景切换
    var captureIntent: Int
    /// 来源显示器 ID（CGDirectDisplayID，多显示器采集用；主屏历史数据默认 0）。
    var displayID: Int = 0
    /// 记忆来源：0=画面采集 1=文件索引 2=剪贴板。文件/剪贴板条目没有图片（imageRelPath 为空）、不进会话聚合。
    var sourceType: Int = 0
}

/// 屏幕时光机聚合记忆片段（对应数据库表 `screen_memory_sessions`）。
struct ScreenMemorySessionRecord: Codable, FetchableRecord, PersistableRecord, Identifiable, Sendable {
    static let databaseTableName = "screen_memory_sessions"

    let id: String
    let startedAt: TimeInterval
    var endedAt: TimeInterval
    let appBundleID: String
    let appName: String
    let windowTitle: String
    var summary: String?
    var entities: String?
    var expandedTags: String?
    /// 0 = 待分析, 1 = 已完成, 2 = 跳过/失败
    var analysisStatus: Int
    var analyzedBy: String?
}

struct ScreenMemorySearchHit: Identifiable, Sendable {
    var id: String { frame.id }
    let frame: ScreenMemoryFrameRecord
    let sessionSummary: String?
    let expandedTags: String?
    let score: Double
    let matchReason: String
    /// 真正命中查询的那句 OCR / 输入文字，替代只显示窗口标题。
    let matchedSnippet: String?
    /// 命中来源：用户输入 / 画面识别 / 时间轴
    let matchSource: String?
    /// 同一场景被折叠的相似帧数量。
    let groupedCount: Int
}

/// 长期个人知识库分类（对应数据库表 `memory_facts`）。
enum ScreenMemoryFactCategory: String, CaseIterable, Codable, Identifiable, Sendable {
    case project = "project"
    case person = "person"
    case preference = "preference"
    case skillTool = "skill_tool"
    case docKnowledge = "doc_knowledge"
    case decision = "decision"
    case learningNote = "learning_note"
    case scheduleTodo = "schedule_todo"
    case lifeFinance = "life_finance"
    case accountEnv = "account_env"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .project: return "项目与工作"
        case .person: return "人际关系"
        case .preference: return "偏好与习惯"
        case .skillTool: return "工具与技术"
        case .docKnowledge: return "文档知识"
        case .decision: return "重要结论"
        case .learningNote: return "学习笔记"
        case .scheduleTodo: return "日程与待办"
        case .lifeFinance: return "生活与消费"
        case .accountEnv: return "环境与配置"
        }
    }

    var symbolName: String {
        switch self {
        case .project: return "folder.badge.gearshape"
        case .person: return "person.2"
        case .preference: return "slider.horizontal.3"
        case .skillTool: return "wrench.and.screwdriver"
        case .docKnowledge: return "doc.text.magnifyingglass"
        case .decision: return "checkmark.seal"
        case .learningNote: return "book.closed"
        case .scheduleTodo: return "calendar.badge.clock"
        case .lifeFinance: return "cart"
        case .accountEnv: return "gearshape.2"
        }
    }
}

/// 长期个人事实记忆（L3 知识库，对应数据库表 `memory_facts`）。
struct ScreenMemoryFactRecord: Codable, FetchableRecord, PersistableRecord, Identifiable, Equatable, Sendable {
    static let databaseTableName = "memory_facts"

    let id: String
    var category: String
    var subject: String
    var fact: String
    var confidence: Double
    var evidenceCount: Int
    /// 来源类型：session / file / manual
    var sourceType: String
    /// JSON 数组字符串，保存来源会话 ID、文件路径或标注，支持点击溯源。
    var sourceRefs: String
    /// 0 = 普通, 1 = 置顶
    var pinned: Int
    /// active / superseded / deleted
    var status: String
    let createdAt: TimeInterval
    var lastConfirmedAt: TimeInterval

    var categoryEnum: ScreenMemoryFactCategory {
        ScreenMemoryFactCategory(rawValue: category) ?? .docKnowledge
    }

    var decodedSourceRefs: [String] {
        guard let data = sourceRefs.data(using: .utf8),
              let arr = try? JSONDecoder().decode([String].self, from: data) else {
            return []
        }
        return arr
    }
}

/// 已索引文件概览（供「文件与范围」标签页展示）。
struct ScreenMemoryIndexedFileItem: Identifiable, Sendable {
    var id: String { path }
    let path: String
    let fileName: String
    let fileExtension: String
    let modifiedAt: TimeInterval
    let chunkCount: Int
    let snippet: String
}

/// 文件索引统计快照。
struct ScreenMemoryFileIndexSummary: Sendable {
    var totalFiles: Int = 0
    var totalChunks: Int = 0
    var extensionCounts: [(ext: String, count: Int)] = []
    var latestModifiedAt: TimeInterval?
}

struct ScreenMemoryParsedQuery: Equatable, Sendable {
    let rawQuery: String
    let keywords: [String]
    let startTime: TimeInterval?
    let endTime: TimeInterval?
    let colorFilter: String?
    let timeLabel: String?
    /// 用户显式询问过去某段时间（如昨天/前天/上周/上个月）时为 true，用于关闭 6 小时近因加成。
    var isExplicitHistoricalTime: Bool = false
}

/// 自然语言屏幕记忆查询解析器：零耗时提取时间词、主色调词与关键词。
enum ScreenMemoryQueryParser {
    static func parse(_ query: String, now: Date = Date(), calendar: Calendar = .current) -> ScreenMemoryParsedQuery {
        var remaining = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var startTime: TimeInterval?
        var endTime: TimeInterval?
        var timeLabel: String?
        var colorFilter: String?
        var isExplicitHistoricalTime = false

        let dayStart = calendar.startOfDay(for: now)

        if remaining.contains("刚才") || remaining.contains("刚刚") {
            startTime = now.addingTimeInterval(-3600).timeIntervalSince1970
            endTime = now.timeIntervalSince1970
            timeLabel = "最近 1 小时"
            remaining = remaining.replacingOccurrences(of: "刚才", with: " ").replacingOccurrences(of: "刚刚", with: " ")
        } else if remaining.contains("今天") {
            startTime = dayStart.timeIntervalSince1970
            endTime = now.timeIntervalSince1970
            timeLabel = "今天"
            remaining = remaining.replacingOccurrences(of: "今天", with: " ")
        } else if remaining.contains("前天") {
            if let twoDaysAgo = calendar.date(byAdding: .day, value: -2, to: dayStart),
               let yesterday = calendar.date(byAdding: .day, value: -1, to: dayStart) {
                startTime = twoDaysAgo.timeIntervalSince1970
                endTime = yesterday.timeIntervalSince1970
                timeLabel = "前天"
                isExplicitHistoricalTime = true
            }
            remaining = remaining.replacingOccurrences(of: "前天", with: " ")
        } else if remaining.contains("昨天") {
            if let yesterday = calendar.date(byAdding: .day, value: -1, to: dayStart) {
                startTime = yesterday.timeIntervalSince1970
                endTime = dayStart.timeIntervalSince1970
                timeLabel = "昨天"
                isExplicitHistoricalTime = true
                if remaining.contains("下午"),
                   let pmStart = calendar.date(byAdding: .hour, value: 12, to: yesterday),
                   let pmEnd = calendar.date(byAdding: .hour, value: 19, to: yesterday) {
                    startTime = pmStart.timeIntervalSince1970
                    endTime = pmEnd.timeIntervalSince1970
                    timeLabel = "昨天 12:00–19:00"
                    remaining = remaining.replacingOccurrences(of: "下午", with: " ")
                } else if remaining.contains("上午"),
                          let amEnd = calendar.date(byAdding: .hour, value: 12, to: yesterday) {
                    endTime = amEnd.timeIntervalSince1970
                    timeLabel = "昨天 00:00–12:00"
                    remaining = remaining.replacingOccurrences(of: "上午", with: " ")
                }
            }
            remaining = remaining.replacingOccurrences(of: "昨天", with: " ")
        } else if remaining.contains("这周") || remaining.contains("本周") {
            if let weekStart = calendar.date(byAdding: .day, value: -7, to: dayStart) {
                startTime = weekStart.timeIntervalSince1970
                endTime = now.timeIntervalSince1970
                timeLabel = "近 7 天"
            }
            remaining = remaining.replacingOccurrences(of: "这周", with: " ").replacingOccurrences(of: "本周", with: " ")
        } else if remaining.contains("上周") {
            if let weekAgo = calendar.date(byAdding: .day, value: -14, to: dayStart),
               let lastWeekEnd = calendar.date(byAdding: .day, value: -1, to: dayStart) {
                startTime = weekAgo.timeIntervalSince1970
                endTime = lastWeekEnd.timeIntervalSince1970
                timeLabel = "近两周"
                isExplicitHistoricalTime = true
            }
            remaining = remaining.replacingOccurrences(of: "上周", with: " ")
        } else if remaining.contains("上个月") || remaining.contains("上月") {
            if let monthAgo = calendar.date(byAdding: .day, value: -45, to: dayStart) {
                startTime = monthAgo.timeIntervalSince1970
                endTime = now.timeIntervalSince1970
                timeLabel = "近 45 天"
                isExplicitHistoricalTime = true
            }
            remaining = remaining.replacingOccurrences(of: "上个月", with: " ").replacingOccurrences(of: "上月", with: " ")
        }

        let colorRules: [(words: [String], tag: String)] = [
            (["红色的", "红色", "红框", "red"], "red"),
            (["蓝色的", "蓝色", "blue"], "blue"),
            (["绿色的", "绿色", "green"], "green"),
            (["黄色的", "黄色", "橙色", "yellow", "orange"], "yellow"),
            (["深色", "暗色", "黑色", "dark"], "dark"),
        ]
        for rule in colorRules {
            if let hit = rule.words.first(where: { remaining.localizedCaseInsensitiveContains($0) }) {
                colorFilter = rule.tag
                remaining = remaining.replacingOccurrences(of: hit, with: " ", options: .caseInsensitive)
                break
            }
        }

        // 用统一分词器：中文 bigram + 口语词过滤 + 英文整词保留。
        let keywords = ScreenMemoryTextIndex.tokens(for: remaining)

        return ScreenMemoryParsedQuery(
            rawQuery: query,
            keywords: keywords,
            startTime: startTime,
            endTime: endTime,
            colorFilter: colorFilter,
            timeLabel: timeLabel,
            isExplicitHistoricalTime: isExplicitHistoricalTime
        )
    }
}

/// 输入意图文本落盘前脱敏：SecureInput 只覆盖系统级安全输入态，
/// 网页登录框（非密码管理器）等场景敲入的账号、手机号、密钥会被拼进输入文本，
/// 这里在入库前把明显敏感的片段打码，保留可检索的普通文字。
enum ScreenMemoryInputSanitizer {
    /// 邮箱地址 → `***@***`
    private static let emailPattern = try! NSRegularExpression(pattern: #"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#)
    /// API Key / Token：sk-、ghp_、github_pat_、AKIA、xox*、Bearer、JWT（eyJ 三段式）。
    /// 边界用 lookaround 表达（同上，中文夹密钥时 \b 不可靠）。
    private static let secretPatterns: [NSRegularExpression] = [
        try! NSRegularExpression(pattern: #"(?<![A-Za-z0-9_-])(?:sk|pk|rk)-[A-Za-z0-9_-]{8,}"#),
        try! NSRegularExpression(pattern: #"(?<![A-Za-z0-9_-])(?:ghp|gho|ghu|ghs|ghr)_[A-Za-z0-9]{16,}"#),
        try! NSRegularExpression(pattern: #"(?<![A-Za-z0-9_-])github_pat_[A-Za-z0-9_]{16,}"#),
        try! NSRegularExpression(pattern: #"(?<![A-Za-z0-9])AKIA[0-9A-Z]{16}(?![0-9A-Z])"#),
        try! NSRegularExpression(pattern: #"(?<![A-Za-z0-9-])xox[baprs]-[A-Za-z0-9-]{10,}"#),
        try! NSRegularExpression(pattern: #"(?<![A-Za-z0-9])Bearer\s+[A-Za-z0-9._-]{12,}"#),
        try! NSRegularExpression(pattern: #"(?<![A-Za-z0-9])eyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{4,}\.[A-Za-z0-9_-]{4,}"#),
    ]
    /// ≥11 位连续数字（手机号/银行卡/证件号）→ 打码。用 lookaround 而非 \b：
    /// ICU 里中文也算 \w，「手机号13812345678存一下」这种中文夹数字 \b 不成立。
    private static let longDigitPattern = try! NSRegularExpression(pattern: #"(?<!\d)\d{11,}(?!\d)"#)
    private static let longHexPattern = try! NSRegularExpression(pattern: #"(?<![0-9a-fA-F])[0-9a-fA-F]{32,64}(?![0-9a-fA-F])"#)

    static func sanitize(_ text: String) -> String {
        guard !text.isEmpty else { return text }
        var result = text
        result = emailPattern.stringByReplacingMatches(in: result, range: NSRange(result.startIndex..., in: result), withTemplate: "***@***")
        for pattern in secretPatterns {
            result = pattern.stringByReplacingMatches(in: result, range: NSRange(result.startIndex..., in: result), withTemplate: "***")
        }
        result = longDigitPattern.stringByReplacingMatches(in: result, range: NSRange(result.startIndex..., in: result), withTemplate: "***")
        result = longHexPattern.stringByReplacingMatches(in: result, range: NSRange(result.startIndex..., in: result), withTemplate: "***")
        return result
    }
}

/// 64-bit 差异感知哈希（dHash），用于低功耗过滤静止或微变屏幕帧。
enum PerceptualHash64 {
    static func compute(from image: CGImage) -> UInt64 {
        let width = 9
        let height = 8
        var pixels = [UInt8](repeating: 0, count: width * height)
        let colorSpace = CGColorSpaceCreateDeviceGray()
        guard let ctx = CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else {
            return 0
        }
        ctx.interpolationQuality = .low
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))

        var hash: UInt64 = 0
        var bit: UInt64 = 1
        for y in 0..<height {
            for x in 0..<(width - 1) {
                let left = pixels[y * width + x]
                let right = pixels[y * width + x + 1]
                if left > right {
                    hash |= bit
                }
                bit <<= 1
            }
        }
        return hash
    }

    static func hammingDistance(_ a: UInt64, _ b: UInt64) -> Int {
        (a ^ b).nonzeroBitCount
    }
}

/// 轻量 32x32 缩略图主色调统计，用于支持“红色图表 / 蓝色弹窗 / 暗色界面”检索。
enum DominantColorClassifier {
    static func extractTags(from image: CGImage) -> String {
        let size = 24
        var rgba = [UInt8](repeating: 0, count: size * size * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &rgba,
            width: size,
            height: size,
            bitsPerComponent: 8,
            bytesPerRow: size * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return ""
        }
        ctx.interpolationQuality = .low
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))

        var red = 0, green = 0, blue = 0, yellow = 0, dark = 0, light = 0
        let total = size * size
        for i in 0..<total {
            let r = Int(rgba[i * 4])
            let g = Int(rgba[i * 4 + 1])
            let b = Int(rgba[i * 4 + 2])
            let maxC = max(r, g, b)
            let minC = min(r, g, b)
            let sat = maxC - minC
            if maxC < 55 {
                dark += 1
            } else if minC > 210 && sat < 25 {
                light += 1
            } else if sat >= 45 {
                if r > g + 35 && r > b + 35 { red += 1 }
                else if r > 170 && g > 140 && b < 100 { yellow += 1 }
                else if g > r + 25 && g > b + 20 { green += 1 }
                else if b > r + 25 && b > g + 15 { blue += 1 }
            }
        }

        var tags: [String] = []
        if Double(red) / Double(total) >= 0.04 { tags.append("red") }
        if Double(blue) / Double(total) >= 0.05 { tags.append("blue") }
        if Double(green) / Double(total) >= 0.05 { tags.append("green") }
        if Double(yellow) / Double(total) >= 0.05 { tags.append("yellow") }
        if Double(dark) / Double(total) >= 0.45 { tags.append("dark") }
        else if Double(light) / Double(total) >= 0.45 { tags.append("light") }
        return tags.joined(separator: ",")
    }
}

/// 零依赖本地轻量语义向量编码器（128 维归一化字符/词哈希向量，零下载体积、毫秒级余弦相似度）。
enum LightweightTextEmbedder {
    static let dimension = 128

    static func embed(_ text: String) -> Data? {
        let normalized = text.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return nil }

        var vec = [Float](repeating: 0, count: dimension)
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.string = normalized
        tokenizer.enumerateTokens(in: normalized.startIndex..<normalized.endIndex) { range, _ in
            let token = String(normalized[range])
            let bucket = stableBucket(token)
            vec[bucket] += 1.0
            // 兼顾中文双字切分召回
            if token.count >= 2 {
                let chars = Array(token)
                for i in 0..<(chars.count - 1) {
                    let bigram = String([chars[i], chars[i + 1]])
                    vec[stableBucket(bigram)] += 0.6
                }
            }
            return true
        }

        let norm = sqrt(vec.reduce(0) { $0 + $1 * $1 })
        guard norm > 0 else { return nil }
        for i in 0..<dimension {
            vec[i] /= norm
        }
        return vec.withUnsafeBufferPointer { Data(buffer: $0) }
    }

    static func cosineSimilarity(_ a: Data?, _ b: Data?) -> Double {
        guard let a, let b, a.count == dimension * MemoryLayout<Float>.size, b.count == a.count else {
            return 0
        }
        return a.withUnsafeBytes { rawA in
            b.withUnsafeBytes { rawB in
                let fa = rawA.bindMemory(to: Float.self)
                let fb = rawB.bindMemory(to: Float.self)
                var dot: Float = 0
                for i in 0..<dimension {
                    dot += fa[i] * fb[i]
                }
                return Double(dot)
            }
        }
    }

    private static func stableBucket(_ token: String) -> Int {
        var hash: UInt64 = 14695981039346656037
        for byte in token.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1099511628211
        }
        return Int(hash % UInt64(dimension))
    }
}
