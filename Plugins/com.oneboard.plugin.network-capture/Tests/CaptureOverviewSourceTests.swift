@testable import OneBoardNetworkCapture
import XCTest
@testable import OneBoardKit

final class CaptureOverviewSourceTests: XCTestCase {
    @MainActor func testOverviewShowsImportedCurlDraftAfterStoredRoundTrip() throws {
        let draft = try CaptureCurlParser.parse("curl 'https://example.invalid/controlled' --data-raw 'test'")
        let stored = try JSONDecoder().decode(CaptureFlow.self, from: JSONEncoder().encode(draft))

        XCTAssertEqual(stored.error, CaptureFlow.unexecutedDraftMarker)
        XCTAssertEqual(try source(stored), L10n.tr("导入草稿"))
    }

    @MainActor func testHARImportedDraftKeepsItsExplicitSourceMarker() throws {
        let draft = try CaptureCurlParser.parse("curl 'https://example.invalid/controlled'")
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("oneboard-draft-source-\(UUID()).har")
        defer { try? FileManager.default.removeItem(at: file) }
        try CaptureTransfer.har([draft]).write(to: file)
        let imported = try XCTUnwrap(CaptureTransfer.read(file).first)

        XCTAssertEqual(imported.error, CaptureFlow.unexecutedDraftMarker)
        XCTAssertEqual(try source(imported), L10n.tr("导入草稿"))
    }

    @MainActor func testResponseStatusDoesNotSupplyDraftSourceEvidence() throws {
        var flow = CaptureFlow()
        flow.url = "https://example.invalid/controlled"
        for status in [0, 200, 503] {
            flow.status = status
            flow.error = status == 0 ? "controlled connection refused" : ""
            XCTAssertEqual(try source(flow), L10n.tr("捕获"))
        }
        flow.error = CaptureFlow.unexecutedDraftMarker
        XCTAssertEqual(try source(flow), L10n.tr("导入草稿"), "来源取自明确草稿标记，而不是 HTTP 状态码")
    }

    @MainActor func testExplicitReplaySourceRemainsDistinctFromDraftAndResponseStatus() throws {
        var flow = try CaptureCurlParser.parse("curl 'https://example.invalid/controlled'")
        flow.replayOf = "controlled-original-id"
        for status in [0, 200, 503] {
            flow.status = status
            XCTAssertEqual(try source(flow), L10n.tr("重放"))
        }
    }

    @MainActor private func source(_ flow: CaptureFlow) throws -> String { CaptureOverview(flow: flow).sourceLabel }
}
