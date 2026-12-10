import OneBoardCore
import AppKit
import CoreImage
import Foundation
import Vision

// MARK: - 1. 文本 Diff 对比

struct TextDiffSegment: Equatable, Sendable {
    let text: String
    /// 该片段是行内真正改动的位置，视图用更深的底色标出。
    let changed: Bool
}

public struct TextDiffLine: Identifiable, Equatable, Sendable {
    public enum Kind: String, Sendable {
        case context
        case removed
        case added
    }

    public let id: Int
    public let kind: Kind
    public let oldLineNumber: Int?
    public let newLineNumber: Int?
    public let text: String
    /// 行内分段；为空时视图整行按 kind 着色。
    var segments: [TextDiffSegment] = []
}

public struct TextDiffResult: Equatable, Sendable {
    public let lines: [TextDiffLine]
    public let addedCount: Int
    public let removedCount: Int
    public let unifiedText: String
}

public enum TextDiffService {
    public static func diff(
        original: String,
        modified: String,
        ignoreCase: Bool = false,
        ignoreBlankLines: Bool = false
    ) -> TextDiffResult {
        var oldLines = original.components(separatedBy: "\n")
        var newLines = modified.components(separatedBy: "\n")
        if ignoreBlankLines {
            oldLines = oldLines.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            newLines = newLines.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        }

        let normOld = ignoreCase ? oldLines.map { $0.lowercased() } : oldLines
        let normNew = ignoreCase ? newLines.map { $0.lowercased() } : newLines
        let difference = normNew.difference(from: normOld)

        var removedOffsets = Set<Int>()
        var insertedOffsets = Set<Int>()
        for change in difference {
            switch change {
            case .remove(let offset, _, _): removedOffsets.insert(offset)
            case .insert(let offset, _, _): insertedOffsets.insert(offset)
            }
        }

        var resultLines: [TextDiffLine] = []
        var unified: [String] = []
        var idCounter = 0
        var oldIdx = 0
        var newIdx = 0

        while oldIdx < oldLines.count || newIdx < newLines.count {
            if oldIdx < oldLines.count, removedOffsets.contains(oldIdx) {
                let text = oldLines[oldIdx]
                resultLines.append(TextDiffLine(id: idCounter, kind: .removed, oldLineNumber: oldIdx + 1, newLineNumber: nil, text: text))
                unified.append("- \(text)")
                idCounter += 1
                oldIdx += 1
            } else if newIdx < newLines.count, insertedOffsets.contains(newIdx) {
                let text = newLines[newIdx]
                resultLines.append(TextDiffLine(id: idCounter, kind: .added, oldLineNumber: nil, newLineNumber: newIdx + 1, text: text))
                unified.append("+ \(text)")
                idCounter += 1
                newIdx += 1
            } else if oldIdx < oldLines.count, newIdx < newLines.count {
                let text = newLines[newIdx]
                resultLines.append(TextDiffLine(id: idCounter, kind: .context, oldLineNumber: oldIdx + 1, newLineNumber: newIdx + 1, text: text))
                unified.append("  \(text)")
                idCounter += 1
                oldIdx += 1
                newIdx += 1
            } else if oldIdx < oldLines.count {
                let text = oldLines[oldIdx]
                resultLines.append(TextDiffLine(id: idCounter, kind: .removed, oldLineNumber: oldIdx + 1, newLineNumber: nil, text: text))
                unified.append("- \(text)")
                idCounter += 1
                oldIdx += 1
            } else {
                let text = newLines[newIdx]
                resultLines.append(TextDiffLine(id: idCounter, kind: .added, oldLineNumber: nil, newLineNumber: newIdx + 1, text: text))
                unified.append("+ \(text)")
                idCounter += 1
                newIdx += 1
            }
        }

        return TextDiffResult(
            lines: annotateInline(resultLines),
            addedCount: insertedOffsets.count,
            removedCount: removedOffsets.count,
            unifiedText: unified.joined(separator: "\n")
        )
    }

    /// 把相邻的「删除块 / 新增块」按顺序配对，算出字符级改动，供视图做行内高亮。
    private static func annotateInline(_ lines: [TextDiffLine]) -> [TextDiffLine] {
        var lines = lines
        var index = 0
        while index < lines.count {
            guard lines[index].kind == .removed else {
                index += 1
                continue
            }
            var removedIndices: [Int] = []
            while index < lines.count, lines[index].kind == .removed {
                removedIndices.append(index)
                index += 1
            }
            var addedIndices: [Int] = []
            while index < lines.count, lines[index].kind == .added {
                addedIndices.append(index)
                index += 1
            }
            guard !addedIndices.isEmpty else { continue }

            for (offset, removedIndex) in removedIndices.enumerated() {
                if offset < addedIndices.count {
                    let addedIndex = addedIndices[offset]
                    let pair = characterSegments(old: lines[removedIndex].text, new: lines[addedIndex].text)
                    lines[removedIndex].segments = pair.old
                    lines[addedIndex].segments = pair.new
                } else {
                    lines[removedIndex].segments = [TextDiffSegment(text: lines[removedIndex].text, changed: true)]
                }
            }
            for extraIndex in addedIndices.dropFirst(removedIndices.count) {
                lines[extraIndex].segments = [TextDiffSegment(text: lines[extraIndex].text, changed: true)]
            }
        }
        return lines
    }

    /// 字符级差异：两侧分别标出被删 / 被插的字符，其余保持原样。
    private static func characterSegments(old: String, new: String) -> (old: [TextDiffSegment], new: [TextDiffSegment]) {
        let oldChars = Array(old)
        let newChars = Array(new)
        let difference = newChars.difference(from: oldChars)
        var removedOffsets = Set<Int>()
        var insertedOffsets = Set<Int>()
        for change in difference {
            switch change {
            case .remove(let offset, _, _): removedOffsets.insert(offset)
            case .insert(let offset, _, _): insertedOffsets.insert(offset)
            }
        }
        return (segments(oldChars, changed: removedOffsets), segments(newChars, changed: insertedOffsets))
    }

    private static func segments(_ chars: [Character], changed: Set<Int>) -> [TextDiffSegment] {
        guard !chars.isEmpty else { return [] }
        var result: [TextDiffSegment] = []
        var buffer = ""
        var bufferChanged = changed.contains(0)
        for (offset, char) in chars.enumerated() {
            let isChanged = changed.contains(offset)
            if isChanged != bufferChanged, !buffer.isEmpty {
                result.append(TextDiffSegment(text: buffer, changed: bufferChanged))
                buffer = ""
            }
            bufferChanged = isChanged
            buffer.append(char)
        }
        if !buffer.isEmpty {
            result.append(TextDiffSegment(text: buffer, changed: bufferChanged))
        }
        return result
    }
}

// MARK: - 2. 正则实时测试

struct RegexMatchItem: Identifiable, Equatable, Sendable {
    let id: Int
    let range: NSRange
    let fullMatch: String
    let groups: [String]
}

struct RegexTestResult: Equatable, Sendable {
    let matches: [RegexMatchItem]
    let replacedText: String?
}

enum RegexWorkbenchService {
    static let presets: [(title: String, pattern: String)] = [
        ("邮箱", #"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#),
        ("URL", #"https?://[^\s/$.?#].[^\s]*"#),
        ("IPv4", #"\b(?:(?:25[0-5]|2[0-4]\d|1?\d?\d)\.){3}(?:25[0-5]|2[0-4]\d|1?\d?\d)\b"#),
        ("日期时间", #"(\d{4}-\d{2}-\d{2})(?:\s+(\d{2}:\d{2}(?::\d{2})?))?"#),
        ("手机号", #"\b1[3-9]\d{9}\b"#),
    ]

    static func evaluate(
        pattern: String,
        sample: String,
        replacement: String? = nil,
        caseInsensitive: Bool = false,
        multiline: Bool = true,
        dotMatchesNewlines: Bool = false
    ) throws -> RegexTestResult {
        guard !pattern.isEmpty else {
            return RegexTestResult(matches: [], replacedText: nil)
        }
        var options: NSRegularExpression.Options = []
        if caseInsensitive { options.insert(.caseInsensitive) }
        if multiline { options.insert(.anchorsMatchLines) }
        if dotMatchesNewlines { options.insert(.dotMatchesLineSeparators) }

        let regex: NSRegularExpression
        do {
            regex = try NSRegularExpression(pattern: pattern, options: options)
        } catch {
            throw TextToolError(message: "正则表达式无效：\(error.localizedDescription)")
        }

        let nsText = sample as NSString
        let fullRange = NSRange(location: 0, length: nsText.length)
        let rawMatches = regex.matches(in: sample, options: [], range: fullRange)
        let limited = rawMatches.prefix(500)

        let items: [RegexMatchItem] = limited.enumerated().map { idx, match in
            let full = match.range.location != NSNotFound ? nsText.substring(with: match.range) : ""
            var groups: [String] = []
            if match.numberOfRanges > 1 {
                for g in 1..<match.numberOfRanges {
                    let r = match.range(at: g)
                    groups.append(r.location != NSNotFound ? nsText.substring(with: r) : "")
                }
            }
            return RegexMatchItem(id: idx, range: match.range, fullMatch: full, groups: groups)
        }

        let replaced: String? = replacement.map {
            regex.stringByReplacingMatches(in: sample, options: [], range: fullRange, withTemplate: $0)
        }
        return RegexTestResult(matches: items, replacedText: replaced)
    }
}

// MARK: - 3. Cron 表达式解析（支持 5 段与 6 段含秒）

public struct CronParseResult: Equatable, Sendable {
    public let summary: String
    public let nextRuns: [Date]
}

public enum CronParserService {
    static let presets: [(title: String, expression: String)] = [
        ("工作日 09:00", "0 9 * * 1-5"),
        ("每 15 分钟", "*/15 * * * *"),
        ("每天零点", "0 0 * * *"),
        ("每周一 08:30", "30 8 * * 1"),
        ("每月 1 号 00:00", "0 0 1 * *"),
    ]

    public static func parse(
        _ raw: String,
        from referenceDate: Date = Date(),
        count: Int = 10,
        timeZone: TimeZone = .current
    ) throws -> CronParseResult {
        let parts = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: \.isWhitespace)
            .map(String.init)
        guard parts.count == 5 || parts.count == 6 else {
            throw TextToolError(message: "请输入标准 5 段（分 时 日 月 周）或 6 段（秒 分 时 日 月 周）Cron 表达式")
        }

        let hasSeconds = parts.count == 6
        let secSet = try hasSeconds ? parseField(parts[0], min: 0, max: 59) : Set([0])
        let minSet = try parseField(parts[hasSeconds ? 1 : 0], min: 0, max: 59)
        let hourSet = try parseField(parts[hasSeconds ? 2 : 1], min: 0, max: 23)
        let domSet = try parseField(parts[hasSeconds ? 3 : 2], min: 1, max: 31)
        let monthSet = try parseField(parts[hasSeconds ? 4 : 3], min: 1, max: 12)
        let dowSet = try parseField(parts[hasSeconds ? 5 : 4], min: 0, max: 7).map { $0 == 7 ? 0 : $0 }
        let dowLookup = Set(dowSet)

        let summary = describe(parts: parts, hasSeconds: hasSeconds)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone

        let startSeconds = floor(referenceDate.timeIntervalSince1970) + (hasSeconds ? 1 : 60)
        var candidate = Date(timeIntervalSince1970: startSeconds)
        if !hasSeconds {
            var comps = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: candidate)
            comps.second = 0
            candidate = calendar.date(from: comps) ?? candidate
        }

        var runs: [Date] = []
        let maxIterations = hasSeconds ? 200_000 : 120_000
        var iterations = 0

        while runs.count < count && iterations < maxIterations {
            iterations += 1
            let comps = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second, .weekday], from: candidate)
            let month = comps.month ?? 1
            let day = comps.day ?? 1
            let hour = comps.hour ?? 0
            let minute = comps.minute ?? 0
            let second = comps.second ?? 0
            let weekday = (comps.weekday ?? 1) - 1 // Sunday = 0

            if !monthSet.contains(month) {
                var nextMonth = DateComponents(year: comps.year, month: month + 1, day: 1, hour: 0, minute: 0, second: 0)
                if month == 12 { nextMonth.year = (comps.year ?? 2026) + 1; nextMonth.month = 1 }
                candidate = calendar.date(from: nextMonth) ?? candidate.addingTimeInterval(86400)
                continue
            }
            if !domSet.contains(day) || !dowLookup.contains(weekday) {
                let nextDay = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: candidate))
                candidate = nextDay ?? candidate.addingTimeInterval(86400)
                continue
            }
            if !hourSet.contains(hour) {
                candidate = candidate.addingTimeInterval(TimeInterval((60 - minute) * 60 - second))
                continue
            }
            if !minSet.contains(minute) {
                candidate = candidate.addingTimeInterval(TimeInterval(60 - second))
                continue
            }
            if hasSeconds && !secSet.contains(second) {
                candidate = candidate.addingTimeInterval(1)
                continue
            }

            runs.append(candidate)
            candidate = candidate.addingTimeInterval(hasSeconds ? 1 : 60)
        }

        return CronParseResult(summary: summary, nextRuns: runs)
    }

    private static func parseField(_ field: String, min: Int, max: Int) throws -> Set<Int> {
        var result = Set<Int>()
        for segment in field.split(separator: ",").map(String.init) {
            let stepParts = segment.split(separator: "/").map(String.init)
            guard stepParts.count <= 2 else {
                throw TextToolError(message: "无法解析 Cron 字段：\(field)")
            }
            let step = stepParts.count == 2 ? (Int(stepParts[1]) ?? 0) : 1
            guard step > 0 else {
                throw TextToolError(message: "Cron 步长必须大于 0：\(field)")
            }

            let base = stepParts[0]
            if base == "*" {
                for v in stride(from: min, through: max, by: step) { result.insert(v) }
            } else if base.contains("-") {
                let bounds = base.split(separator: "-").map(String.init)
                guard bounds.count == 2,
                      let lo = Int(bounds[0]), let hi = Int(bounds[1]),
                      lo >= min, hi <= max, lo <= hi else {
                    throw TextToolError(message: "Cron 范围无效：\(field)")
                }
                for v in stride(from: lo, through: hi, by: step) { result.insert(v) }
            } else if let single = Int(base), single >= min, single <= max {
                if stepParts.count == 2 {
                    for v in stride(from: single, through: max, by: step) { result.insert(v) }
                } else {
                    result.insert(single)
                }
            } else {
                throw TextToolError(message: "Cron 数值超出范围（\(min)-\(max)）：\(field)")
            }
        }
        guard !result.isEmpty else {
            throw TextToolError(message: "Cron 字段不能为空：\(field)")
        }
        return result
    }

    private static func describe(parts: [String], hasSeconds: Bool) -> String {
        let minP = parts[hasSeconds ? 1 : 0]
        let hourP = parts[hasSeconds ? 2 : 1]
        let domP = parts[hasSeconds ? 3 : 2]
        let monthP = parts[hasSeconds ? 4 : 3]
        let dowP = parts[hasSeconds ? 5 : 4]

        if !hasSeconds {
            if minP.hasPrefix("*/") && hourP == "*" && domP == "*" && monthP == "*" && dowP == "*" {
                return "每隔 \(minP.dropFirst(2)) 分钟执行一次"
            }
            if let m = Int(minP), let h = Int(hourP), domP == "*", monthP == "*" {
                let hhmm = String(format: "%02d:%02d", h, m)
                if dowP == "*" { return "每天 \(hhmm) 执行" }
                if dowP == "1-5" { return "每个工作日 \(hhmm) 执行" }
                if dowP == "0,6" || dowP == "6,0" { return "每周末 \(hhmm) 执行" }
                return "每周(\(dowP)) \(hhmm) 执行"
            }
            if let m = Int(minP), let h = Int(hourP), let d = Int(domP), monthP == "*", dowP == "*" {
                return "每月 \(d) 日 \(String(format: "%02d:%02d", h, m)) 执行"
            }
        }
        return "\(hasSeconds ? "6 段" : "5 段") Cron：\(parts.joined(separator: " "))"
    }
}

// MARK: - 4. UUID v4 / UUID v7 / ULID 生成与时间戳反解

enum IdentifierKind: String, CaseIterable, Identifiable, Sendable {
    case uuidV4 = "UUID v4"
    case uuidV7 = "UUID v7"
    case ulid = "ULID"

    var id: String { rawValue }
}

public enum IdentifierGeneratorService {
    private static let crockfordChars = Array("0123456789ABCDEFGHJKMNPQRSTVWXYZ")
    private static let crockfordMap: [Character: UInt64] = {
        var map: [Character: UInt64] = [:]
        for (i, ch) in crockfordChars.enumerated() { map[ch] = UInt64(i) }
        return map
    }()

    static func generate(
        kind: IdentifierKind,
        count: Int = 5,
        uppercase: Bool = false,
        removeHyphens: Bool = false,
        now: Date = Date()
    ) -> [String] {
        let clamped = max(1, min(100, count))
        return (0..<clamped).map { _ in
            var value: String
            switch kind {
            case .uuidV4:
                value = UUID().uuidString.lowercased()
            case .uuidV7:
                value = makeUUIDv7(date: now)
            case .ulid:
                value = makeULID(date: now)
            }
            if removeHyphens { value = value.replacingOccurrences(of: "-", with: "") }
            return uppercase ? value.uppercased() : (kind == .ulid ? value : value.lowercased())
        }
    }

    public static func makeUUIDv7(date: Date = Date()) -> String {
        let ms = UInt64(max(0, date.timeIntervalSince1970 * 1000.0))
        var bytes = [UInt8](repeating: 0, count: 16)
        bytes[0] = UInt8((ms >> 40) & 0xFF)
        bytes[1] = UInt8((ms >> 32) & 0xFF)
        bytes[2] = UInt8((ms >> 24) & 0xFF)
        bytes[3] = UInt8((ms >> 16) & 0xFF)
        bytes[4] = UInt8((ms >> 8) & 0xFF)
        bytes[5] = UInt8(ms & 0xFF)
        for i in 6..<16 { bytes[i] = UInt8.random(in: 0...255) }
        bytes[6] = (bytes[6] & 0x0F) | 0x70 // version 7
        bytes[8] = (bytes[8] & 0x3F) | 0x80 // variant RFC 4122

        let hex = bytes.map { String(format: "%02x", $0) }.joined()
        let i1 = hex.index(hex.startIndex, offsetBy: 8)
        let i2 = hex.index(i1, offsetBy: 4)
        let i3 = hex.index(i2, offsetBy: 4)
        let i4 = hex.index(i3, offsetBy: 4)
        return "\(hex[..<i1])-\(hex[i1..<i2])-\(hex[i2..<i3])-\(hex[i3..<i4])-\(hex[i4...])"
    }

    public static func makeULID(date: Date = Date()) -> String {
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

    /// 解析 UUID v7 或 ULID 内嵌的毫秒时间戳。
    static func extractTimestamp(from input: String) -> Date? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let upper = trimmed.uppercased()
        if upper.count == 26, upper.allSatisfy({ crockfordMap[$0] != nil }) {
            var ms: UInt64 = 0
            for ch in upper.prefix(10) {
                guard let v = crockfordMap[ch] else { return nil }
                ms = (ms << 5) | v
            }
            return Date(timeIntervalSince1970: Double(ms) / 1000.0)
        }

        let hex = trimmed.replacingOccurrences(of: "-", with: "").lowercased()
        if hex.count == 32, hex.dropFirst(12).first == "7",
           let ms = UInt64(hex.prefix(12), radix: 16) {
            return Date(timeIntervalSince1970: Double(ms) / 1000.0)
        }
        return nil
    }
}

// MARK: - 5. 二维码生成（CoreImage）与扫码识别（Vision）

enum QRCodeCorrectionLevel: String, CaseIterable, Identifiable, Sendable {
    case low = "L"
    case medium = "M"
    case quartile = "Q"
    case high = "H"

    var id: String { rawValue }
}

enum QRCodeService {
    static func generateImage(
        text: String,
        correctionLevel: QRCodeCorrectionLevel = .medium,
        dimension: CGFloat = 512
    ) throws -> NSImage {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let data = trimmed.data(using: .utf8) else {
            throw TextToolError(message: "请输入要生成二维码的内容")
        }
        guard let filter = CIFilter(name: "CIQRCodeGenerator") else {
            throw TextToolError(message: "系统二维码生成器不可用")
        }
        filter.setValue(data, forKey: "inputMessage")
        filter.setValue(correctionLevel.rawValue, forKey: "inputCorrectionLevel")
        guard let outputImage = filter.outputImage else {
            throw TextToolError(message: "二维码生成失败")
        }

        let scale = max(1.0, dimension / max(outputImage.extent.width, 1.0))
        let scaled = outputImage.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let context = CIContext()
        guard let cgImage = context.createCGImage(scaled, from: scaled.extent) else {
            throw TextToolError(message: "二维码图像渲染失败")
        }
        return NSImage(cgImage: cgImage, size: NSSize(width: dimension, height: dimension))
    }

    static func scanBarcodes(in imageData: Data) throws -> [String] {
        guard let nsImage = NSImage(data: imageData),
              let cgImage = nsImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            throw TextToolError(message: "无法解析图片内容")
        }
        let request = VNDetectBarcodesRequest()
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        try handler.perform([request])
        let payloads = (request.results ?? []).compactMap(\.payloadStringValue).filter { !$0.isEmpty }
        return payloads
    }
}
