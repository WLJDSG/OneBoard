@testable import OneBoardTextTools
import AppKit
import XCTest
@testable import OneBoardKit

final class DeveloperToolboxServicesTests: XCTestCase {
    func testTextDiffDetectsAdditionsRemovalsAndIgnoreCase() {
        let res = TextDiffService.diff(original: "a\nb\nc", modified: "a\nB\nd", ignoreCase: false)
        XCTAssertEqual(res.removedCount, 2)
        XCTAssertEqual(res.addedCount, 2)
        XCTAssertTrue(res.unifiedText.contains("- b"))
        XCTAssertTrue(res.unifiedText.contains("+ d"))

        let insensitive = TextDiffService.diff(original: "hello\n", modified: "HELLO", ignoreCase: true, ignoreBlankLines: true)
        XCTAssertEqual(insensitive.addedCount, 0)
        XCTAssertEqual(insensitive.removedCount, 0)
    }

    func testTextDiffMarksChangedCharactersInline() throws {
        let res = TextDiffService.diff(
            original: "let flags = [.option]",
            modified: "let flags = [.option, .shift]"
        )
        let removed = try XCTUnwrap(res.lines.first { $0.kind == .removed })
        let added = try XCTUnwrap(res.lines.first { $0.kind == .added })

        // 分段拼接必须还原整行，否则视图会吞字。
        XCTAssertEqual(removed.segments.map(\.text).joined(), removed.text)
        XCTAssertEqual(added.segments.map(\.text).joined(), added.text)

        // 这一段是纯新增：新行标出插入的字符，旧行没有字符被删。
        let addedHighlight = added.segments.filter(\.changed).map(\.text).joined()
        XCTAssertEqual(addedHighlight, ", .shift")
        XCTAssertFalse(removed.segments.contains { $0.changed })
    }

    func testRegexWorkbenchCapturesGroupsAndReplaces() throws {
        let res = try RegexWorkbenchService.evaluate(
            pattern: #"(\d{4})-(\d{2})-(\d{2})"#,
            sample: "Date: 2026-12-03 and 2026-12-08",
            replacement: "$1/$2/$3"
        )
        XCTAssertEqual(res.matches.count, 2)
        XCTAssertEqual(res.matches[0].groups, ["2026", "12", "03"])
        XCTAssertEqual(res.replacedText, "Date: 2026/12/03 and 2026/12/08")
    }

    func testCronParserComputesFutureRunsForFiveAndSixFields() throws {
        let base = Date(timeIntervalSince1970: 1_796_256_000) // 2026-12-03 00:00:00 UTC
        let res = try CronParserService.parse("0 9 * * 1-5", from: base, count: 3, timeZone: TimeZone(secondsFromGMT: 0)!)
        XCTAssertEqual(res.nextRuns.count, 3)
        XCTAssertTrue(res.summary.contains("09:00"))

        let six = try CronParserService.parse("30 */15 * * * *", from: base, count: 2, timeZone: TimeZone(secondsFromGMT: 0)!)
        XCTAssertEqual(six.nextRuns.count, 2)
    }

    func testIdentifierGeneratorSupportsUUIDv7AndULIDTimestampRoundTrip() {
        let now = Date(timeIntervalSince1970: 1_796_284_800.123)
        let ulid = IdentifierGeneratorService.makeULID(date: now)
        XCTAssertEqual(ulid.count, 26)
        if let extracted = IdentifierGeneratorService.extractTimestamp(from: ulid) {
            XCTAssertEqual(extracted.timeIntervalSince1970, floor(now.timeIntervalSince1970 * 1000) / 1000, accuracy: 0.002)
        } else {
            XCTFail("Failed to extract timestamp from ULID")
        }

        let v7 = IdentifierGeneratorService.makeUUIDv7(date: now)
        XCTAssertEqual(v7.count, 36)
        if let extracted = IdentifierGeneratorService.extractTimestamp(from: v7) {
            XCTAssertEqual(extracted.timeIntervalSince1970, floor(now.timeIntervalSince1970 * 1000) / 1000, accuracy: 0.002)
        } else {
            XCTFail("Failed to extract timestamp from UUID v7")
        }
    }

    func testQRCodeGenerationAndVisionScanRoundTrip() throws {
        let payload = "oneboard://test/qrcode-roundtrip"
        let image = try QRCodeService.generateImage(text: payload, correctionLevel: .medium, dimension: 320)
        guard let tiff = image.tiffRepresentation else {
            XCTFail("Missing TIFF representation")
            return
        }
        let decoded = try QRCodeService.scanBarcodes(in: tiff)
        XCTAssertTrue(decoded.contains(payload))
    }
}
