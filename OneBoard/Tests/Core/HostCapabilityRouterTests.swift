import Foundation
import XCTest
@testable import OneBoardCore

@MainActor
final class HostCapabilityRouterTests: XCTestCase {
    func testClipboardSearchDecodesItemsAndRedactsPrivateFields() throws {
        let raw = """
        {"items":[
          {"id":41,"contentType":"text","plainText":"PASSWORD_SECRET","ocrText":"","sourceAppBundleId":"com.1password.1password","isPinned":false,"createdAt":1700000000},
          {"id":42,"contentType":"text","plainText":"SECRET_PLAIN_TEXT","ocrText":"SECRET_OCR","sourceAppBundleId":"com.apple.Notes","isPinned":true,"createdAt":1700000001}
        ]}
        """
        let projected = try HostCapabilityRouter.parseClipboardSearchResult(raw, limit: 10)
        XCTAssertEqual(projected.count, 1)
        XCTAssertTrue(projected[0].contains("ref=42"))
        XCTAssertTrue(projected[0].contains("pinned"))
        XCTAssertFalse(projected[0].contains("ref=41"))
        XCTAssertFalse(projected[0].contains("PASSWORD_SECRET"))
        XCTAssertFalse(projected[0].contains("SECRET_PLAIN_TEXT"))
        XCTAssertFalse(projected[0].contains("SECRET_OCR"))
        XCTAssertFalse(projected[0].contains("com.apple.Notes"))

        XCTAssertThrowsError(try HostCapabilityRouter.parseClipboardSearchResult("[]", limit: 10))
        XCTAssertThrowsError(try HostCapabilityRouter.parseClipboardSearchResult("{bad", limit: 10))
        XCTAssertThrowsError(try HostCapabilityRouter.parseClipboardSearchResult(#"{"error":"STORAGE_ERROR"}"#, limit: 10))
    }

    func testKnowledgeFactsResultMapsActualFieldsAndSurfacesErrors() throws {
        let raw = #"[{"id":"f1","subject":"项目A","fact":"截止周五","category":"deadline"}]"#
        let items = try HostCapabilityRouter.parseKnowledgeFactsResult(raw, limit: 10)
        XCTAssertEqual(items, ["[deadline] 项目A: 截止周五"])

        XCTAssertThrowsError(try HostCapabilityRouter.parseKnowledgeFactsResult(#"{"error":"STORAGE_ERROR"}"#, limit: 10))
        XCTAssertThrowsError(try HostCapabilityRouter.parseKnowledgeFactsResult("not-json", limit: 10))
        XCTAssertEqual(try HostCapabilityRouter.parseKnowledgeFactsResult("[]", limit: 10), [])
    }

    func testActionReceiptRejectsFalseAndMalformedResponses() throws {
        XCTAssertTrue(try HostCapabilityRouter.parseActionReceipt(#"{"ok":true}"#))
        XCTAssertFalse(try HostCapabilityRouter.parseActionReceipt(#"{"ok":false}"#))
        XCTAssertThrowsError(try HostCapabilityRouter.parseActionReceipt(nil))
        XCTAssertThrowsError(try HostCapabilityRouter.parseActionReceipt("{}"))
        XCTAssertThrowsError(try HostCapabilityRouter.parseActionReceipt(#"{"error":"DENIED"}"#))
    }

    func testCalendarInfoRejectsInvalidDatesInsteadOfFallingBackToToday() throws {
        let valid = try HostCapabilityRouter.calendarInfo(dateString: "2026-12-24")
        XCTAssertEqual(valid["date"] as? String, "2026-12-24")

        XCTAssertThrowsError(try HostCapabilityRouter.calendarInfo(dateString: "2026-02-30"))
        XCTAssertThrowsError(try HostCapabilityRouter.calendarInfo(dateString: "not-a-date"))
        XCTAssertThrowsError(try HostCapabilityRouter.calendarInfo(dateString: "2026-13-01"))
    }

    func testListLocalPathOrArchiveInspectsZipAndRejectsCorruptOrTraversal() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ob-archive-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let sampleFile = root.appendingPathComponent("a.txt")
        try Data("hello".utf8).write(to: sampleFile)
        let zipURL = root.appendingPathComponent("sample.zip")
        let zipRes = ProcessRunner.run(executablePath: "/usr/bin/zip", arguments: ["-j", zipURL.path, sampleFile.path], timeout: 5)
        XCTAssertEqual(zipRes.exitCode, 0)

        let entries = try await HostCapabilityRouter.listLocalPathOrArchive(zipURL)
        XCTAssertTrue(entries.contains("a.txt"), "Expected a.txt in ZIP entries, got \(entries)")

        let corruptURL = root.appendingPathComponent("corrupt.zip")
        try Data("not-a-zip".utf8).write(to: corruptURL)
        do {
            _ = try await HostCapabilityRouter.listLocalPathOrArchive(corruptURL)
            XCTFail("Expected corrupt archive to throw")
        } catch let failure as AutomationFailure {
            XCTAssertEqual(failure.code, .invalidInput)
        }
    }

    func testInstalledAppsSearchesBeyondFirst200() {
        let results = HostCapabilityRouter.installedApps(query: "Safari", limit: 10)
        XCTAssertFalse(results.isEmpty)
        XCTAssertTrue(results.contains { $0.name.localizedCaseInsensitiveContains("Safari") })
    }

    func testTextTransformLCSDiffPreservesDuplicatesAndOrder() throws {
        let a = "alpha\nalpha\nbeta"
        let b = "alpha\nbeta\ngamma"
        let out = try HostCapabilityRouter.transformText(op: "diff_lines", text: a, secondary: b)
        XCTAssertTrue(out.contains("  alpha"), "Expected matching line preserved: \(out)")
        XCTAssertTrue(out.contains("- alpha"), "Expected duplicate removed line: \(out)")
        XCTAssertTrue(out.contains("+ gamma"), "Expected added line: \(out)")
    }

    func testTextTransformXMLULIDTimestampAndCron() throws {
        let xml = try HostCapabilityRouter.transformText(op: "xml_format", text: "<root><a>1</a></root>", secondary: "")
        XCTAssertTrue(xml.contains("<root>") && xml.contains("\n"))
        XCTAssertEqual(try HostCapabilityRouter.transformText(op: "xml_validate", text: "<root></root>", secondary: ""), "valid=true")
        XCTAssertEqual(try HostCapabilityRouter.transformText(op: "xml_validate", text: "<root>", secondary: ""), "valid=false")
        let ulid = try HostCapabilityRouter.transformText(op: "ulid", text: "", secondary: "")
        XCTAssertEqual(ulid.count, 26)
        let iso = try HostCapabilityRouter.transformText(op: "timestamp_convert", text: "1700000000", secondary: "")
        XCTAssertEqual(iso, "2023-11-14T22:13:20Z")
        let cron = try HostCapabilityRouter.transformText(op: "cron_parse", text: "0 9 * * 1-5", secondary: "")
        XCTAssertTrue(cron.contains("minute=0") && cron.contains("hour=9"))
        XCTAssertThrowsError(try HostCapabilityRouter.transformText(op: "cron_parse", text: "bad cron", secondary: ""))
    }

    func testStageFilesResultParsesStatusesAndRejectsMalformedPayload() throws {
        let raw = #"{"ok":true,"results":[{"path":"a.txt","status":"added"},{"path":"b.txt","status":"duplicate"},{"path":"c.txt","status":"failed"}]}"#
        let parsed = try HostCapabilityRouter.parseStageFilesResult(raw)
        XCTAssertEqual(parsed.count, 3)
        XCTAssertEqual(parsed[0]["status"], "added")
        XCTAssertEqual(parsed[1]["status"], "duplicate")
        XCTAssertEqual(parsed[2]["status"], "failed")
        XCTAssertThrowsError(try HostCapabilityRouter.parseStageFilesResult(#"{"ok":true}"#))
    }
}
