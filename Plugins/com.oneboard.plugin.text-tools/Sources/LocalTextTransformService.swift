import Foundation

/// L1 零模型离线文本处理服务：隐私一键脱敏、杂乱文本/CSV/KV 转 Markdown 表格或 JSON Schema。
/// 全机型毫秒级响应，同时作为云端 AI 后台分析前的强制脱敏护栏。
public enum LocalTextTransformService {
    public struct RedactionOptions: Equatable, Sendable {
        public var maskPhoneAndEmail: Bool = true
        public var maskSecretsAndTokens: Bool = true
        public var maskIPAddresses: Bool = true
        public var maskIDAndBankCards: Bool = true

        public init(
            maskPhoneAndEmail: Bool = true,
            maskSecretsAndTokens: Bool = true,
            maskIPAddresses: Bool = true,
            maskIDAndBankCards: Bool = true
        ) {
            self.maskPhoneAndEmail = maskPhoneAndEmail
            self.maskSecretsAndTokens = maskSecretsAndTokens
            self.maskIPAddresses = maskIPAddresses
            self.maskIDAndBankCards = maskIDAndBankCards
        }

        public static let all = RedactionOptions()
    }

    public struct RedactionResult: Equatable, Sendable {
        public let output: String
        public let hitCount: Int
        public let categoryCounts: [String: Int]
    }

    /// 离线隐私脱敏：优先调用 CoreRust 共享内核，缺失时自动回退至 Swift 实现。
    public static func redact(_ text: String, options: RedactionOptions = .all) -> RedactionResult {
        guard !text.isEmpty else {
            return RedactionResult(output: "", hitCount: 0, categoryCounts: [:])
        }

        var flags: UInt32 = 0
        if options.maskPhoneAndEmail { flags |= (1 << 0) }
        if options.maskSecretsAndTokens { flags |= (1 << 1) }
        if options.maskIPAddresses { flags |= (1 << 2) }
        if options.maskIDAndBankCards { flags |= (1 << 3) }
        if let rustResult = TextToolsCoreRustBridge.shared.redact(text, maskFlags: flags) {
            return RedactionResult(
                output: rustResult.output,
                hitCount: rustResult.hitCount,
                categoryCounts: rustResult.categoryCounts
            )
        }

        var working = text
        var totalHits = 0
        var counts: [String: Int] = [:]

        func apply(pattern: String, category: String, replacement: (String) -> String) {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else { return }
            let ns = working as NSString
            let matches = regex.matches(in: working, range: NSRange(location: 0, length: ns.length))
            guard !matches.isEmpty else { return }
            var mutable = working
            for match in matches.reversed() {
                guard let range = Range(match.range, in: mutable) else { continue }
                let raw = String(mutable[range])
                mutable.replaceSubrange(range, with: replacement(raw))
            }
            working = mutable
            totalHits += matches.count
            counts[category, default: 0] += matches.count
        }

        if options.maskSecretsAndTokens {
            // JWT (三段 Base64URL)
            apply(pattern: #"\beyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\b"#, category: "JWT") { _ in
                "[JWT_REDACTED]"
            }
            // 常见云厂商与 AI Key 前缀
            apply(pattern: #"\b(sk-[A-Za-z0-9_-]{12,}|ghp_[A-Za-z0-9]{20,}|AKIA[0-9A-Z]{16}|AIza[0-9A-Za-z_-]{20,})\b"#, category: "API Key") { _ in
                "[KEY_REDACTED]"
            }
            // Bearer Token
            apply(pattern: #"(?i)(Bearer\s+)[A-Za-z0-9._~+/-]{12,}"#, category: "Token") { _ in
                "Bearer [TOKEN_REDACTED]"
            }
        }

        if options.maskIDAndBankCards {
            // 18 位中国大陆身份证号
            apply(pattern: #"\b[1-9]\d{5}(19|20)\d{2}(0[1-9]|1[0-2])(0[1-9]|[12]\d|3[01])\d{3}[\dXx]\b"#, category: "身份证") { raw in
                let head = raw.prefix(3)
                let tail = raw.suffix(4)
                return "\(head)***********\(tail)"
            }
        }

        if options.maskPhoneAndEmail {
            // 中国大陆手机号
            apply(pattern: #"(?<!\d)1[3-9]\d{9}(?!\d)"#, category: "手机号") { raw in
                let head = raw.prefix(3)
                let tail = raw.suffix(4)
                return "\(head)****\(tail)"
            }
            // 邮箱
            apply(pattern: #"\b[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}\b"#, category: "邮箱") { raw in
                let parts = raw.split(separator: "@", maxSplits: 1)
                guard parts.count == 2 else { return "[EMAIL_REDACTED]" }
                let first = parts[0].prefix(1)
                return "\(first)***@\(parts[1])"
            }
        }

        if options.maskIPAddresses {
            var ipIndex = 0
            var ipMap: [String: String] = [:]
            apply(pattern: #"\b(?:(?:25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)\.){3}(?:25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)\b"#, category: "IP") { raw in
                if raw == "127.0.0.1" || raw == "0.0.0.0" { return raw }
                if let existing = ipMap[raw] { return existing }
                ipIndex += 1
                let label = "[IP_\(ipIndex)]"
                ipMap[raw] = label
                return label
            }
        }

        return RedactionResult(output: working, hitCount: totalHits, categoryCounts: counts)
    }

    /// 将杂乱的 CSV / TSV / 空白对齐列 / Key-Value 文本清洗为标准 Markdown 表格；优先调用 CoreRust 共享内核。
    public static func toMarkdownTable(_ text: String) -> String {
        if let rustTable = TextToolsCoreRustBridge.shared.toMarkdownTable(text), !rustTable.isEmpty {
            return rustTable
        }
        let rawLines = text
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard !rawLines.isEmpty else { return "" }

        // 1. 优先检测 TSV / CSV / 竖线分隔
        let rows: [[String]]
        if rawLines.allSatisfy({ $0.contains("\t") }) {
            rows = rawLines.map { $0.components(separatedBy: "\t").map { $0.trimmingCharacters(in: .whitespaces) } }
        } else if rawLines.count >= 2 && rawLines.allSatisfy({ $0.contains(",") }) {
            rows = rawLines.map { splitCSVLine($0) }
        } else if rawLines.allSatisfy({ $0.contains(":") || $0.contains("：") }) {
            var kvRows: [[String]] = [["字段", "值"]]
            for line in rawLines {
                let normalized = line.replacingOccurrences(of: "：", with: ":")
                let parts = normalized.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                if parts.count == 2 {
                    kvRows.append([parts[0], parts[1]])
                }
            }
            rows = kvRows
        } else {
            // 按 2 个以上连续空格分列
            rows = rawLines.map { line in
                line.replacingOccurrences(of: #"\s{2,}"#, with: "\t", options: .regularExpression)
                    .components(separatedBy: "\t")
                    .map { $0.trimmingCharacters(in: .whitespaces) }
            }
        }

        let colCount = rows.map(\.count).max() ?? 0
        guard colCount >= 1 else { return text }

        let padded = rows.map { row -> [String] in
            var copy = row.map { $0.replacingOccurrences(of: "|", with: "\\|") }
            while copy.count < colCount { copy.append("") }
            return copy
        }

        let header = "| " + padded[0].joined(separator: " | ") + " |"
        let divider = "| " + Array(repeating: "---", count: colCount).joined(separator: " | ") + " |"
        let body = padded.dropFirst().map { "| " + $0.joined(separator: " | ") + " |" }
        return ([header, divider] + body).joined(separator: "\n")
    }

    private static func splitCSVLine(_ line: String) -> [String] {
        var result: [String] = []
        var current = ""
        var inQuotes = false
        for ch in line {
            if ch == "\"" {
                inQuotes.toggle()
            } else if ch == "," && !inQuotes {
                result.append(current.trimmingCharacters(in: .whitespaces))
                current = ""
            } else {
                current.append(ch)
            }
        }
        result.append(current.trimmingCharacters(in: .whitespaces))
        return result
    }
}
