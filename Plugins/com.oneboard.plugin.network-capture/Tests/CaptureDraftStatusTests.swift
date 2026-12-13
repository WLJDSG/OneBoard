@testable import OneBoardNetworkCapture
import XCTest
import AppKit
import SwiftUI
@testable import OneBoardKit

final class CaptureDraftStatusTests: XCTestCase {
    @MainActor private func statusCell(_ flow: CaptureFlow) -> (String, NSColor?) {
        let value = CaptureRequestTable(flows: [flow], selectedIDs: [], favoriteIDs: [],
                                        sortOrder: .constant([]), select: { _ in }, contextActions: { _ in [] })
        let coordinator = value.makeCoordinator()
        let table = CaptureRequestTable.RequestTable()
        let column = NSTableColumn(identifier: .init("status"))
        table.addTableColumn(column)
        table.dataSource = coordinator
        table.delegate = coordinator
        coordinator.update(value, table: table)
        let text = coordinator.tableView(table, objectValueFor: column, row: 0) as? String ?? ""
        let cell = CaptureRequestTable.RequestCell(textCell: text)
        coordinator.tableView(table, willDisplayCell: cell, for: column, row: 0)
        return (text, cell.textColor)
    }

    @MainActor func testUnexecutedCurlDraftUsesNeutralStatusAndPreservesStoredMarker() throws {
        let draft = try CaptureCurlParser.parse("curl 'http://127.0.0.1:8899/controlled' --data-raw 'test'")
        let stored = try JSONDecoder().decode(CaptureFlow.self, from: JSONEncoder().encode(draft))
        XCTAssertEqual(stored.error, "导入草稿，尚未执行", "历史草稿存储格式保持兼容")
        let (text, color) = statusCell(stored)
        XCTAssertEqual(text, L10n.tr("未执行"))
        XCTAssertEqual(color, .secondaryLabelColor)
    }

    func testDraftClassificationAndEvidenceDoNotInventNetworkFailure() throws {
        var flow = try CaptureCurlParser.parse("curl 'http://127.0.0.1:8899/controlled'")
        XCTAssertTrue(flow.isUnexecutedDraft)
        XCTAssertFalse(flow.hasFailure)
        let evidence = CaptureRedaction.material([flow], includeBody: true)
        XCTAssertTrue(evidence.contains("无（尚未执行）"))
        XCTAssertFalse(evidence.contains("网络错误"))
        flow.error = "controlled connection refused"
        XCTAssertTrue(flow.hasFailure)
        flow.error = ""
        flow.completed = false
        flow.status = 503
        XCTAssertTrue(flow.hasFailure, "已收到 HTTP 错误状态，即使正文还在接收也应进入异常筛选")
    }

    @MainActor func testPendingNetworkFailureAndHTTPStatusRemainDistinct() throws {
        var flow = try CaptureCurlParser.parse("curl 'http://127.0.0.1:8899/controlled'")
        flow.completed = false
        var cell = statusCell(flow)
        XCTAssertEqual(cell.0, "等待")
        XCTAssertEqual(cell.1, .secondaryLabelColor)
        flow.completed = true
        flow.error = "controlled connection refused"
        cell = statusCell(flow)
        XCTAssertEqual(cell.0, "失败")
        XCTAssertEqual(cell.1, .systemOrange)
        flow.error = ""
        flow.status = 200
        cell = statusCell(flow)
        XCTAssertEqual(cell.0, "200")
        flow.status = 503
        cell = statusCell(flow)
        XCTAssertEqual(cell.0, "503")
        XCTAssertEqual(cell.1, .systemOrange)
    }
}
