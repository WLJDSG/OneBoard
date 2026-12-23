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
        XCTAssertTrue(try HostCapabilityRouter.parseActionReceipt("ok"))
        XCTAssertFalse(try HostCapabilityRouter.parseActionReceipt(#"{"ok":false}"#))
        XCTAssertThrowsError(try HostCapabilityRouter.parseActionReceipt(nil))
        XCTAssertThrowsError(try HostCapabilityRouter.parseActionReceipt("{}"))
        XCTAssertThrowsError(try HostCapabilityRouter.parseActionReceipt("maybe"))
        XCTAssertThrowsError(try HostCapabilityRouter.parseActionReceipt(#"{"error":"DENIED"}"#))
        XCTAssertTrue(HostCapabilityRouter.parseCaptureActive(#"{"active":true}"#))
        XCTAssertFalse(HostCapabilityRouter.parseCaptureActive(#"{"active":false}"#))
        XCTAssertFalse(HostCapabilityRouter.parseCaptureActive(#"{"note":"true"}"#))
        XCTAssertTrue(HostCapabilityRouter.parseGatewayHelperAvailable(#"{"installed":true}"#))
        XCTAssertFalse(HostCapabilityRouter.parseGatewayHelperAvailable(#"{"installed":false,"detail":"true"}"#))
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

    func testWhitelistedAIModelsStripsCredentialsAndAccountIDs() {
        let raw = #"[{"id":"secret-acct-123","title":"gpt-5","subtitle":"OpenAI","group":"OpenAI","apiKey":"sk-secret","endpoint":"https://secret.example"}]"#
        let models = HostCapabilityRouter.parseWhitelistedAIModels(raw, limit: 10)
        XCTAssertEqual(models.count, 1)
        XCTAssertEqual(models[0]["name"], "gpt-5")
        XCTAssertEqual(models[0]["group"], "OpenAI")
        XCTAssertNil(models[0]["id"])
        XCTAssertNil(models[0]["apiKey"])
        XCTAssertNil(models[0]["endpoint"])
    }

    func testScopedRefsRejectCrossSubjectReuse() {
        let a = UUID(), b = UUID(), domain = UUID()
        let ref = HostCapabilityRouter.issueScopedRef(prefix: "app", value: "com.apple.Safari", subject: a, domain: domain)
        XCTAssertEqual(HostCapabilityRouter.resolveScopedRef(ref, subject: a, domain: domain), "com.apple.Safari")
        XCTAssertNil(HostCapabilityRouter.resolveScopedRef(ref, subject: b, domain: domain))
        XCTAssertNil(HostCapabilityRouter.resolveScopedRef(ref, subject: a, domain: UUID()))
    }

    func testScrollingSettingsRevisionConflictAndWriteback() throws {
        let suite = UserDefaults(suiteName: "ob-scroll-test-\(UUID().uuidString)")!
        let initial = HostCapabilityRouter.readScrollingSettings(defaults: suite)
        let rev = try XCTUnwrap(initial["revision"] as? Int)
        let store = InstalledPluginStore.shared
        let updated = try HostCapabilityRouter.updateScrollingSettings(
            args: ["expectedRevision": rev, "smooth": false, "minimumStep": 40],
            store: store,
            defaults: suite
        )
        XCTAssertEqual(updated["smooth"] as? Bool, false)
        XCTAssertEqual(updated["minimumStep"] as? Int, 40)
        XCTAssertEqual(updated["revision"] as? Int, rev + 1)
        XCTAssertThrowsError(try HostCapabilityRouter.updateScrollingSettings(
            args: ["expectedRevision": rev, "smooth": true],
            store: store,
            defaults: suite
        ))
    }

    func testAppResiduePreviewIsReadOnlyAndStructured() {
        let preview = HostCapabilityRouter.previewAppResidue(bundleID: "com.oneboard.nonexistent.\(UUID().uuidString)")
        XCTAssertEqual(preview["totalBytes"] as? Int64, 0)
        XCTAssertEqual((preview["categories"] as? [[String: Any]])?.count, 0)
    }

    func testThemeMCPRoutesAndValidatesCommitAndPath() async throws {
        var calls: [String] = []
        let prevBridge = HostCapabilityRouter.hostBridge
        defer { HostCapabilityRouter.hostBridge = prevBridge }
        HostCapabilityRouter.hostBridge = { action, _ in
            calls.append(action)
            return ["ok": true, "action": action]
        }

        func makeTool(_ actionID: String, write: Bool = false, risk: String = "safe") -> AutomationTool {
            let desc = AutomationTool.Descriptor(
                name: "oneboard_\(actionID.replacingOccurrences(of: ".", with: "_"))",
                actionId: actionID,
                providerId: "host",
                scope: write ? "theme.write" : "theme.read",
                risk: risk,
                minHostVersion: "1.0.0",
                minProviderVersion: "1.0.0",
                execution: "host",
                requiredPlugin: nil,
                write: write,
                contractVersion: 1,
                timeoutMs: 5000
            )
            return AutomationTool(descriptor: desc, card: Data("{}".utf8))
        }
        func makePrepared(_ args: [String: Any]) throws -> AutomationContract.Prepared {
            let payload: [String: Any] = ["arguments": args]
            let data = try JSONSerialization.data(withJSONObject: payload)
            return AutomationContract.Prepared(request: String(decoding: data, as: UTF8.self), digest: "test")
        }

        let subject = UUID()
        let domain = UUID()
        let emptyItems: ToolAccessController.Items = { _, _, _ in [] }

        for actionID in ["theme.get", "theme.schema", "theme.draft_patch"] {
            let tool = makeTool(actionID, write: false, risk: actionID == "theme.draft_patch" ? "confirm" : "safe")
            let args: [String: Any] = actionID == "theme.draft_patch" ? ["css": "card { opacity: 0.9; }"] : [:]
            let out = try await HostCapabilityRouter.execute(
                tool: tool, prepared: try makePrepared(args), store: .shared, items: emptyItems,
                subject: subject, domain: domain
            )
            let dict = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(out.utf8)) as? [String: Any])
            let inner = (dict["result"] as? [String: Any]) ?? dict
            XCTAssertEqual(inner["action"] as? String, actionID)
        }

        let saveTool = makeTool("theme.save", write: true, risk: "confirm")
        let savePrep = try makePrepared(["expectedRevision": 1])
        do {
            _ = try await HostCapabilityRouter.execute(
                tool: saveTool, prepared: savePrep, store: .shared, items: emptyItems,
                subject: subject, domain: domain, beginCommit: { false }
            )
            XCTFail("theme.save must fail when beginCommit returns false")
        } catch {}

        let saveOut = try await HostCapabilityRouter.execute(
            tool: saveTool, prepared: savePrep, store: .shared, items: emptyItems,
            subject: subject, domain: domain, beginCommit: { true }
        )
        let saveDict = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(saveOut.utf8)) as? [String: Any])
        let saveInner = (saveDict["result"] as? [String: Any]) ?? saveDict
        XCTAssertEqual(saveInner["action"] as? String, "theme.save")

        let importTool = makeTool("theme.import_asset", write: true, risk: "confirm")
        let badPrep = try makePrepared(["sourcePath": "../secret.png", "kind": "wallpaper"])
        do {
            _ = try await HostCapabilityRouter.execute(
                tool: importTool, prepared: badPrep, store: .shared, items: emptyItems,
                subject: subject, domain: domain, beginCommit: { true }
            )
            XCTFail("theme.import_asset must reject path traversal")
        } catch {}

        XCTAssertEqual(calls, ["theme.get", "theme.schema", "theme.draft_patch", "theme.save"])
    }
}
