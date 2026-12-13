import CryptoKit
import Foundation

struct InlineToolResult: Equatable, Sendable {
    let id: String
    let title: String
    let subtitle: String
    let copyValue: String
    let symbol: String
    let colorHex: UInt32
}

/// 命令面板内联即时工具：算术计算器、时间戳、UUID/ULID、Base64/URL、MD5/SHA256、Cron 解析、HEX 颜色、JWT 解析。
enum InlineToolEvaluator {
    static func evaluate(_ rawQuery: String, now: Date = Date(), timeZone: TimeZone = .current) -> [InlineToolResult] {
        let trimmed = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        var results: [InlineToolResult] = []
        let lower = trimmed.lowercased()

        if let math = evaluateMathIfApplicable(trimmed) {
            results.append(math)
        }
        if let ts = evaluateTimestampIfApplicable(trimmed, lower: lower, now: now, timeZone: timeZone) {
            results.append(ts)
        }
        if lower == "uuid" {
            let value = UUID().uuidString
            results.append(InlineToolResult(
                id: "inline.uuid",
                title: value,
                subtitle: L10n.tr("随机 UUID v4 · 回车复制"),
                copyValue: value,
                symbol: "key.fill",
                colorHex: 0x7C3AED
            ))
        } else if lower == "uuid7" || lower == "uuidv7" {
            let value = makeUUIDv7(date: now)
            results.append(InlineToolResult(
                id: "inline.uuid7",
                title: value,
                subtitle: L10n.tr("时间有序 UUID v7 · 回车复制"),
                copyValue: value,
                symbol: "number.square.fill",
                colorHex: 0x0D9488
            ))
        } else if lower == "ulid" {
            let value = makeULID(date: now)
            results.append(InlineToolResult(
                id: "inline.ulid",
                title: value,
                subtitle: L10n.tr("时间有序 ULID · 回车复制"),
                copyValue: value,
                symbol: "number.square.fill",
                colorHex: 0x0D9488
            ))
        }
        if let encoded = evaluateCodingPrefix(trimmed, lower: lower) {
            results.append(encoded)
        }
        if let hashed = evaluateHashPrefix(trimmed, lower: lower) {
            results.append(hashed)
        }
        if let cron = evaluateCronPrefix(trimmed, lower: lower, now: now, timeZone: timeZone) {
            results.append(cron)
        }
        if let color = evaluateColorIfApplicable(trimmed, lower: lower) {
            results.append(color)
        }
        if let jwt = evaluateJWTIfApplicable(trimmed, timeZone: timeZone) {
            results.append(jwt)
        }

        return results
    }

    // MARK: - 算术计算器（递归下降解析器，不依赖 NSExpression）

    static func evaluateArithmetic(_ expression: String) -> Double? {
        let cleaned = expression
            .replacingOccurrences(of: "×", with: "*")
            .replacingOccurrences(of: "÷", with: "/")
            .replacingOccurrences(of: " ", with: "")
        guard !cleaned.isEmpty else { return nil }

        let chars = Array(cleaned)
        var index = 0

        func peek() -> Character? {
            index < chars.count ? chars[index] : nil
        }

        func consume() -> Character? {
            guard index < chars.count else { return nil }
            let ch = chars[index]
            index += 1
            return ch
        }

        func matchIdentifier() -> String? {
            let start = index
            while let ch = peek(), ch.isLetter {
                index += 1
            }
            guard index > start else { return nil }
            return String(chars[start..<index]).lowercased()
        }

        func parseExpression() throws -> Double {
            var value = try parseTerm()
            while let op = peek(), op == "+" || op == "-" {
                _ = consume()
                let rhs = try parseTerm()
                value = (op == "+") ? (value + rhs) : (value - rhs)
            }
            return value
        }

        func parseTerm() throws -> Double {
            var value = try parsePower()
            while let op = peek(), op == "*" || op == "/" || op == "%" {
                _ = consume()
                let rhs = try parsePower()
                switch op {
                case "*": value *= rhs
                case "/":
                    guard rhs != 0 else { throw ArithmeticError.divisionByZero }
                    value /= rhs
                case "%":
                    guard rhs != 0 else { throw ArithmeticError.divisionByZero }
                    value = value.truncatingRemainder(dividingBy: rhs)
                default: break
                }
            }
            return value
        }

        func parsePower() throws -> Double {
            let base = try parseUnary()
            if peek() == "^" {
                _ = consume()
                let exponent = try parsePower()
                return pow(base, exponent)
            }
            return base
        }

        func parseUnary() throws -> Double {
            if peek() == "+" {
                _ = consume()
                return try parseUnary()
            }
            if peek() == "-" {
                _ = consume()
                return -(try parseUnary())
            }
            return try parsePrimary()
        }

        func parsePrimary() throws -> Double {
            if peek() == "(" {
                _ = consume()
                let inner = try parseExpression()
                guard consume() == ")" else { throw ArithmeticError.syntax }
                return inner
            }
            if let ident = matchIdentifier() {
                if ident == "pi" { return Double.pi }
                if ident == "e" { return M_E }
                guard consume() == "(" else { throw ArithmeticError.syntax }
                let arg = try parseExpression()
                guard consume() == ")" else { throw ArithmeticError.syntax }
                switch ident {
                case "sqrt":
                    guard arg >= 0 else { throw ArithmeticError.domain }
                    return sqrt(arg)
                case "abs":
                    return abs(arg)
                case "round":
                    return arg.rounded()
                default:
                    throw ArithmeticError.syntax
                }
            }
            let start = index
            var seenDot = false
            while let ch = peek() {
                if ch.isNumber {
                    index += 1
                } else if ch == ".", !seenDot {
                    seenDot = true
                    index += 1
                } else {
                    break
                }
            }
            guard index > start,
                  let number = Double(String(chars[start..<index])) else {
                throw ArithmeticError.syntax
            }
            return number
        }

        guard let result = try? parseExpression(),
              index == chars.count,
              result.isFinite else {
            return nil
        }
        return result
    }

    private enum ArithmeticError: Error {
        case syntax
        case divisionByZero
        case domain
    }

    private static func evaluateMathIfApplicable(_ trimmed: String) -> InlineToolResult? {
        let hasOperator = trimmed.contains(where: { "+-*/%^×÷".contains($0) })
            || trimmed.lowercased().hasPrefix("sqrt(")
            || trimmed.lowercased().hasPrefix("abs(")
            || trimmed.lowercased().hasPrefix("round(")
        guard hasOperator, let value = evaluateArithmetic(trimmed) else { return nil }
        let formatted = formatNumber(value)
        return InlineToolResult(
            id: "inline.math",
            title: "= \(formatted)",
            subtitle: L10n.format("表达式：%@ · 回车复制结果", trimmed),
            copyValue: formatted,
            symbol: "equal.circle.fill",
            colorHex: 0x385CE0
        )
    }

    private static func formatNumber(_ value: Double) -> String {
        if abs(value.rounded() - value) < 1e-10, abs(value) < Double(Int64.max) {
            return String(Int64(value.rounded()))
        }
        let rounded = (value * 1_000_000_000).rounded() / 1_000_000_000
        var text = String(rounded)
        if text.contains(".") {
            while text.last == "0" { text.removeLast() }
            if text.last == "." { text.removeLast() }
        }
        return text
    }

    // MARK: - Unix 时间戳

    private static func evaluateTimestampIfApplicable(
        _ trimmed: String,
        lower: String,
        now: Date,
        timeZone: TimeZone
    ) -> InlineToolResult? {
        if lower == "now" || lower == "ts" {
            let seconds = Int64(now.timeIntervalSince1970)
            let millis = Int64((now.timeIntervalSince1970 * 1000).rounded())
            let copy = String(seconds)
            return InlineToolResult(
                id: "inline.timestamp.now",
                title: "\(seconds)  (\(millis) ms)",
                subtitle: L10n.tr("当前 Unix 时间戳 · 回车复制秒级"),
                copyValue: copy,
                symbol: "clock.fill",
                colorHex: 0x0891B2
            )
        }
        guard trimmed.allSatisfy(\.isNumber),
              trimmed.count == 10 || trimmed.count == 13,
              let raw = Double(trimmed) else {
            return nil
        }
        let date = Date(timeIntervalSince1970: trimmed.count == 13 ? raw / 1000.0 : raw)
        let localFormatter = DateFormatter()
        localFormatter.locale = Locale(identifier: "zh_CN")
        localFormatter.timeZone = timeZone
        localFormatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let localText = localFormatter.string(from: date)

        let isoFormatter = ISO8601DateFormatter()
        isoFormatter.timeZone = timeZone
        let isoText = isoFormatter.string(from: date)

        return InlineToolResult(
            id: "inline.timestamp.\(trimmed)",
            title: localText,
            subtitle: "ISO: \(isoText) · 回车复制",
            copyValue: localText,
            symbol: "clock.fill",
            colorHex: 0x0891B2
        )
    }

    // MARK: - Base64 / URL 编解码

    private static func makeUUIDv7(date: Date = Date()) -> String {
        let ms = UInt64(max(0, date.timeIntervalSince1970 * 1000.0))
        var bytes = [UInt8](repeating: 0, count: 16)
        bytes[0] = UInt8((ms >> 40) & 0xFF)
        bytes[1] = UInt8((ms >> 32) & 0xFF)
        bytes[2] = UInt8((ms >> 24) & 0xFF)
        bytes[3] = UInt8((ms >> 16) & 0xFF)
        bytes[4] = UInt8((ms >> 8) & 0xFF)
        bytes[5] = UInt8(ms & 0xFF)
        for i in 6..<16 { bytes[i] = UInt8.random(in: 0...255) }
        bytes[6] = (bytes[6] & 0x0F) | 0x70
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        let hex = bytes.map { String(format: "%02x", $0) }.joined()
        let i1 = hex.index(hex.startIndex, offsetBy: 8)
        let i2 = hex.index(i1, offsetBy: 4)
        let i3 = hex.index(i2, offsetBy: 4)
        let i4 = hex.index(i3, offsetBy: 4)
        return "\(hex[..<i1])-\(hex[i1..<i2])-\(hex[i2..<i3])-\(hex[i3..<i4])-\(hex[i4...])"
    }

    private static func makeULID(date: Date = Date()) -> String {
        let crockfordChars = Array("0123456789ABCDEFGHJKMNPQRSTVWXYZ")
        var ms = UInt64(max(0, date.timeIntervalSince1970 * 1000.0))
        var timeChars = [Character](repeating: "0", count: 10)
        for i in stride(from: 9, through: 0, by: -1) {
            timeChars[i] = crockfordChars[Int(ms & 0x1F)]
            ms >>= 5
        }
        var randChars: [Character] = []
        randChars.reserveCapacity(16)
        for _ in 0..<16 {
            randChars.append(crockfordChars[Int.random(in: 0..<32)])
        }
        return String(timeChars) + String(randChars)
    }

    private static func evaluateCodingPrefix(_ trimmed: String, lower: String) -> InlineToolResult? {
        if lower.hasPrefix("b64 ") || lower.hasPrefix("base64 ") {
            let dropCount = lower.hasPrefix("base64 ") ? 7 : 4
            let payload = String(trimmed.dropFirst(dropCount))
            guard !payload.isEmpty, let data = payload.data(using: .utf8) else { return nil }
            let encoded = data.base64EncodedString()
            return InlineToolResult(
                id: "inline.b64",
                title: encoded,
                subtitle: L10n.tr("Base64 编码结果 · 回车复制"),
                copyValue: encoded,
                symbol: "lock.fill",
                colorHex: 0x4F46E5
            )
        }
        if lower.hasPrefix("b64d ") || lower.hasPrefix("base64d ") {
            let dropCount = lower.hasPrefix("base64d ") ? 8 : 5
            let payload = String(trimmed.dropFirst(dropCount)).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !payload.isEmpty,
                  let data = Data(base64Encoded: normalizeBase64(payload)),
                  let decoded = String(data: data, encoding: .utf8) else { return nil }
            return InlineToolResult(
                id: "inline.b64d",
                title: decoded,
                subtitle: L10n.tr("Base64 解码结果 · 回车复制"),
                copyValue: decoded,
                symbol: "lock.open.fill",
                colorHex: 0x4F46E5
            )
        }
        if lower.hasPrefix("url ") {
            let payload = String(trimmed.dropFirst(4))
            guard !payload.isEmpty,
                  let encoded = payload.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) else { return nil }
            return InlineToolResult(
                id: "inline.url",
                title: encoded,
                subtitle: L10n.tr("URL 编码结果 · 回车复制"),
                copyValue: encoded,
                symbol: "link",
                colorHex: 0x0284C7
            )
        }
        if lower.hasPrefix("urld ") {
            let payload = String(trimmed.dropFirst(5))
            guard !payload.isEmpty, let decoded = payload.removingPercentEncoding else { return nil }
            return InlineToolResult(
                id: "inline.urld",
                title: decoded,
                subtitle: L10n.tr("URL 解码结果 · 回车复制"),
                copyValue: decoded,
                symbol: "link",
                colorHex: 0x0284C7
            )
        }
        return nil
    }

    // MARK: - JWT 解析

    private static func evaluateJWTIfApplicable(_ trimmed: String, timeZone: TimeZone) -> InlineToolResult? {
        let parts = trimmed.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 3,
              parts.allSatisfy({ $0.count >= 4 }),
              let headerData = decodeBase64URL(parts[0]),
              let payloadData = decodeBase64URL(parts[1]),
              let headerObj = try? JSONSerialization.jsonObject(with: headerData) as? [String: Any],
              let payloadObj = try? JSONSerialization.jsonObject(with: payloadData) as? [String: Any] else {
            return nil
        }

        let alg = (headerObj["alg"] as? String) ?? "unknown"
        let sub = (payloadObj["sub"] as? String) ?? (payloadObj["email"] as? String) ?? "-"
        var expSummary = ""
        if let exp = payloadObj["exp"] as? TimeInterval {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "zh_CN")
            formatter.timeZone = timeZone
            formatter.dateFormat = "yyyy-MM-dd HH:mm"
            expSummary = " · exp: \(formatter.string(from: Date(timeIntervalSince1970: exp)))"
        }
        let prettyPayloadData = (try? JSONSerialization.data(withJSONObject: payloadObj, options: [.prettyPrinted, .sortedKeys])) ?? payloadData
        let prettyPayload = String(data: prettyPayloadData, encoding: .utf8) ?? ""
        return InlineToolResult(
            id: "inline.jwt",
            title: "JWT (\(alg)) · sub: \(sub)\(expSummary)",
            subtitle: L10n.tr("回车复制完整 Payload JSON"),
            copyValue: prettyPayload,
            symbol: "key.horizontal.fill",
            colorHex: 0x9333EA
        )
    }

    private static func decodeBase64URL(_ input: String) -> Data? {
        let replaced = input
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        return Data(base64Encoded: normalizeBase64(replaced))
    }

    private static func evaluateHashPrefix(_ trimmed: String, lower: String) -> InlineToolResult? {
        if lower.hasPrefix("md5 ") {
            let payload = String(trimmed.dropFirst(4))
            guard !payload.isEmpty else { return nil }
            let digest = Insecure.MD5.hash(data: Data(payload.utf8)).map { String(format: "%02x", $0) }.joined()
            return InlineToolResult(
                id: "inline.md5",
                title: digest,
                subtitle: L10n.tr("MD5 哈希（32 位小写）· 回车复制"),
                copyValue: digest,
                symbol: "number.circle.fill",
                colorHex: 0x6366F1
            )
        }
        if lower.hasPrefix("sha256 ") {
            let payload = String(trimmed.dropFirst(7))
            guard !payload.isEmpty else { return nil }
            let digest = SHA256.hash(data: Data(payload.utf8)).map { String(format: "%02x", $0) }.joined()
            return InlineToolResult(
                id: "inline.sha256",
                title: digest,
                subtitle: L10n.tr("SHA-256 哈希 · 回车复制"),
                copyValue: digest,
                symbol: "shield.lefthalf.filled",
                colorHex: 0x4F46E5
            )
        }
        return nil
    }

    private static func evaluateCronPrefix(
        _ trimmed: String,
        lower: String,
        now: Date,
        timeZone: TimeZone
    ) -> InlineToolResult? {
        guard lower.hasPrefix("cron ") else { return nil }
        let expr = String(trimmed.dropFirst(5)).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !expr.isEmpty, let parsed = try? CronParserService.parse(expr, from: now, count: 1, timeZone: timeZone) else {
            return nil
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        let nextText = parsed.nextRuns.first.map { formatter.string(from: $0) } ?? "-"
        return InlineToolResult(
            id: "inline.cron",
            title: parsed.summary,
            subtitle: L10n.format("下次触发：%@ · 回车复制", nextText),
            copyValue: "\(parsed.summary)（下次：\(nextText)）",
            symbol: "clock.arrow.2.circlepath",
            colorHex: 0xD97706
        )
    }

    private enum CronParserService {
        struct Result {
            let summary: String
            let nextRuns: [Date]
        }

        static func parse(_ raw: String, from referenceDate: Date = Date(), count: Int = 1, timeZone: TimeZone = .current) throws -> Result {
            let parts = raw.trimmingCharacters(in: .whitespacesAndNewlines).split(whereSeparator: \.isWhitespace).map(String.init)
            guard parts.count == 5 || parts.count == 6 else { throw NSError(domain: "CronParser", code: -1) }
            let hasSeconds = parts.count == 6
            let secSet = try hasSeconds ? parseField(parts[0], min: 0, max: 59) : Set([0])
            let minSet = try parseField(parts[hasSeconds ? 1 : 0], min: 0, max: 59)
            let hourSet = try parseField(parts[hasSeconds ? 2 : 1], min: 0, max: 23)
            let domSet = try parseField(parts[hasSeconds ? 3 : 2], min: 1, max: 31)
            let monthSet = try parseField(parts[hasSeconds ? 4 : 3], min: 1, max: 12)
            let dowSet = Set(try parseField(parts[hasSeconds ? 5 : 4], min: 0, max: 7).map { $0 == 7 ? 0 : $0 })

            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = timeZone
            var candidate = Date(timeIntervalSince1970: floor(referenceDate.timeIntervalSince1970) + (hasSeconds ? 1 : 60))
            if !hasSeconds {
                var comps = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: candidate)
                comps.second = 0
                candidate = calendar.date(from: comps) ?? candidate
            }
            var runs: [Date] = []
            var iterations = 0
            let maxIterations = hasSeconds ? 200_000 : 120_000
            while runs.count < count && iterations < maxIterations {
                iterations += 1
                let comps = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second, .weekday], from: candidate)
                let month = comps.month ?? 1, day = comps.day ?? 1, hour = comps.hour ?? 0, minute = comps.minute ?? 0, second = comps.second ?? 0
                let weekday = (comps.weekday ?? 1) - 1
                if !monthSet.contains(month) {
                    var nextMonth = DateComponents(year: comps.year, month: month + 1, day: 1, hour: 0, minute: 0, second: 0)
                    if month == 12 { nextMonth.year = (comps.year ?? 2026) + 1; nextMonth.month = 1 }
                    candidate = calendar.date(from: nextMonth) ?? candidate.addingTimeInterval(86400)
                    continue
                }
                if !domSet.contains(day) || !dowSet.contains(weekday) {
                    candidate = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: candidate)) ?? candidate.addingTimeInterval(86400)
                    continue
                }
                if !hourSet.contains(hour) { candidate = candidate.addingTimeInterval(TimeInterval((60 - minute) * 60 - second)); continue }
                if !minSet.contains(minute) { candidate = candidate.addingTimeInterval(TimeInterval(60 - second)); continue }
                if hasSeconds && !secSet.contains(second) { candidate = candidate.addingTimeInterval(1); continue }
                runs.append(candidate)
                candidate = candidate.addingTimeInterval(hasSeconds ? 1 : 60)
            }
            return Result(summary: "\(hasSeconds ? "6 段" : "5 段") Cron：\(parts.joined(separator: " "))", nextRuns: runs)
        }

        private static func parseField(_ field: String, min: Int, max: Int) throws -> Set<Int> {
            var result = Set<Int>()
            for segment in field.split(separator: ",").map(String.init) {
                let stepParts = segment.split(separator: "/").map(String.init)
                guard stepParts.count <= 2, let step = stepParts.count == 2 ? Int(stepParts[1]) : 1, step > 0 else {
                    throw NSError(domain: "CronParser", code: -1)
                }
                let base = stepParts[0]
                if base == "*" {
                    for v in stride(from: min, through: max, by: step) { result.insert(v) }
                } else if base.contains("-") {
                    let bounds = base.split(separator: "-").map(String.init)
                    guard bounds.count == 2, let lo = Int(bounds[0]), let hi = Int(bounds[1]), lo >= min, hi <= max, lo <= hi else {
                        throw NSError(domain: "CronParser", code: -1)
                    }
                    for v in stride(from: lo, through: hi, by: step) { result.insert(v) }
                } else if let single = Int(base), single >= min, single <= max {
                    if stepParts.count == 2 {
                        for v in stride(from: single, through: max, by: step) { result.insert(v) }
                    } else {
                        result.insert(single)
                    }
                } else {
                    throw NSError(domain: "CronParser", code: -1)
                }
            }
            guard !result.isEmpty else { throw NSError(domain: "CronParser", code: -1) }
            return result
        }
    }

    private static func evaluateColorIfApplicable(_ trimmed: String, lower: String) -> InlineToolResult? {
        let hexCandidate: String
        if lower.hasPrefix("color ") {
            hexCandidate = String(trimmed.dropFirst(6)).trimmingCharacters(in: .whitespacesAndNewlines)
        } else if trimmed.hasPrefix("#") && (trimmed.count == 7 || trimmed.count == 4) {
            hexCandidate = trimmed
        } else {
            return nil
        }
        var raw = hexCandidate.hasPrefix("#") ? String(hexCandidate.dropFirst()) : hexCandidate
        if raw.count == 3 {
            raw = raw.map { "\($0)\($0)" }.joined()
        }
        guard raw.count == 6, let value = UInt32(raw, radix: 16) else { return nil }
        let r = (value >> 16) & 0xFF
        let g = (value >> 8) & 0xFF
        let b = value & 0xFF
        let rgb = "rgb(\(r), \(g), \(b))"
        return InlineToolResult(
            id: "inline.color",
            title: "#\(raw.uppercased())  →  \(rgb)",
            subtitle: L10n.tr("颜色值转换 · 回车复制 RGB"),
            copyValue: rgb,
            symbol: "paintpalette.fill",
            colorHex: value
        )
    }

    private static func normalizeBase64(_ input: String) -> String {
        let rem = input.count % 4
        guard rem != 0 else { return input }
        return input + String(repeating: "=", count: 4 - rem)
    }
}
