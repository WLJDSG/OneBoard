import Foundation

struct InlineToolResult: Equatable, Sendable {
    let id: String
    let title: String
    let subtitle: String
    let copyValue: String
    let symbol: String
    let colorHex: UInt32
}

/// 命令面板内联即时工具：递归下降算术计算器、时间戳互转、UUID、Base64/URL、JWT 解析。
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
        }
        if let encoded = evaluateCodingPrefix(trimmed, lower: lower) {
            results.append(encoded)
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

    private static func evaluateCodingPrefix(_ trimmed: String, lower: String) -> InlineToolResult? {
        if lower.hasPrefix("b64 ") {
            let payload = String(trimmed.dropFirst(4))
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
        if lower.hasPrefix("b64d ") {
            let payload = String(trimmed.dropFirst(5)).trimmingCharacters(in: .whitespacesAndNewlines)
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

    private static func normalizeBase64(_ input: String) -> String {
        let rem = input.count % 4
        guard rem != 0 else { return input }
        return input + String(repeating: "=", count: 4 - rem)
    }
}
