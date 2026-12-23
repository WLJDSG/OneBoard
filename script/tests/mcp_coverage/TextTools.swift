import AppKit
import Foundation

@MainActor enum Scenarios {
    static let handlers: [String: Scenario] = [
        "text": { try await exercise($0, rust: true) },
        "text_fallback": { try await exercise($0, rust: false) },
    ]

    private static func exercise(_ c: Checks, rust: Bool) async throws {
        try c.require(TextToolsCoreRustBridge.shared.isAvailable == rust, "text_engine")
        let sample = #" { "z" : 1.000, "a" : [true, null, "☃"] } "#
        try c.require(try TextToolService.formatJSON(sample, compact: true) == #"{"z":1.000,"a":[true,null,"☃"]}"#, "json_precision")
        try c.require((try? TextToolService.formatJSON("{")) == nil, "json_invalid")
        try c.require(try TextToolService.formatJSON(#""{\"k\":1}""#, compact: true) == #"{"k":1}"#, "json_unescape")
        try c.require(try TextToolService.formatXML("&lt;root&gt;&lt;a&gt;1&lt;/a&gt;&lt;/root&gt;", compact: true) == "<root><a>1</a></root>", "xml_unescape")
        try c.require((try? TextToolService.formatXML("<root><a></root>")) == nil, "xml_invalid")
        try c.require((try? TextToolService.validate(String(repeating: "界", count: 333334))) == nil, "input_bytes")
        try c.require((try? TextToolService.validate(String(repeating: "a", count: 1_000_000))) != nil, "input_limit")
        let delta = TextDiffService.diff(original: "甲\nA\n\nB", modified: "甲\na\nC", ignoreCase: true, ignoreBlankLines: true)
        try c.require(delta.addedCount == 1 && delta.removedCount == 1, "line_diff")
        let regex = try RegexWorkbenchService.evaluate(pattern: #"(\d+)"#, sample: "A1 B20", replacement: "[$1]")
        try c.require(regex.matches.count == 2 && regex.replacedText == "A[1] B[20]", "regex")
        try c.require((try? RegexWorkbenchService.evaluate(pattern: "[", sample: "x")) == nil, "regex_invalid")
        let utc = TimeZone(secondsFromGMT: 0)!
        let base = Date(timeIntervalSince1970: 1_735_689_600)
        let schedule = try CronParserService.parse("*/15 * * * *", from: base, count: 3, timeZone: utc)
        try c.require(schedule.nextRuns.map { $0.timeIntervalSince(base) } == [900, 1800, 2700], "cron")
        try c.require((try? CronParserService.parse("75 * * * *", from: base, timeZone: utc)) == nil, "cron_invalid")
        let stamp = try TextToolService.convertTimestamp("1735689600042", unit: .milliseconds, timeZone: utc, localTimeZone: utc)
        try c.require(stamp.contains("2025-01-01 00:00:00.042"), "timestamp")
        try c.require((try? TextToolService.convertTimestamp("99999999999999", unit: .seconds, timeZone: utc)) == nil, "bad_timestamp")
        for kind in IdentifierKind.allCases {
            let ids = IdentifierGeneratorService.generate(kind: kind, count: 102, now: base)
            try c.require(ids.count == 100 && Set(ids).count == 100, "unique_ids")
            if kind != .uuidV4 {
                try c.require(IdentifierGeneratorService.extractTimestamp(from: ids[0]) == base, "id_time")
            } else { try c.require(UUID(uuidString: ids.first!) != nil, "uuid") }
        }
        for encoding in BinaryFormat.allCases {
            let bytes = Data("OneBoard 夹具".utf8)
            try c.require(try encoding.decode(encoding.encode(bytes)) == bytes, "encoding")
        }
        try c.require((try? BinaryFormat.hex.decode("not hex")) == nil, "bad_encoding")
        let secret = UUID().uuidString
        let jwt = try JWTService.generate(#"{"sub":"fixture","exp":1800000000}"#, algorithm: .hs256, key: secret)
        let report = try JWTService.inspect(jwt, verify: true, expected: .hs256, key: secret, now: base)
        try c.require(report.contains("签名有效") && !report.contains(secret), "signed_token")
        try c.require((try? JWTService.inspect("invalid", verify: true, expected: .hs256, key: secret)) == nil, "bad_token")
        let clean = LocalTextTransformService.redact("工单 13812345678 dev@oneboard.example")
        try c.require(clean.hitCount >= 2 && !clean.output.contains("13812345678") && !clean.output.contains("dev@"), "redacted")
        let table = LocalTextTransformService.toMarkdownTable("编号\t语言\n1\t中文")
        try c.require(table.contains("中文") && table.contains("---") && table.contains("|"), "markdown")
        let prompts = [TextTool.polish, .summarize, .explainError].map { $0.prompt(for: "fixture input") }
        try c.require(Set(prompts).count == 3 && prompts.allSatisfy { $0.contains("fixture input") }, "ai_inputs")
        guard let image = try? QRCodeService.generateImage(text: "sample-only-2026") else { throw Failure("QR_GENERATE") }
        guard let tiff = image.tiffRepresentation else { throw Failure("QR_IMAGE") }
        let codes: [String]
        do { codes = try await Task.detached { try QRCodeService.scanBarcodes(in: tiff) }.value }
        catch { throw Failure("QR_SCAN", ["line": (error as NSError).code]) }
        try c.require(codes.contains("sample-only-2026"), "qr_roundtrip")
        try c.require((try? QRCodeService.generateImage(text: "  ")) == nil, "qr_empty")
    }
}
