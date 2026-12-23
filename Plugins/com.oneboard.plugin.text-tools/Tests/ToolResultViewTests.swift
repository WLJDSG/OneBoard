@testable import OneBoardTextTools
import AppKit
import SwiftUI
import XCTest
@testable import OneBoardKit

final class ToolResultViewTests: XCTestCase {
    func testFoldNestedObjectAndArrayWithoutChangingLargeNumberOrQuotedBraces() throws {
        let source = #"{"items":[{"number":12345678901234567890,"text":"braces { [ ] } and \"quote\""}],"empty":{}}"#
        let formatted = try TextToolService.formatJSON(source)
        let document = FoldableJSONDocument(formattedText: formatted)
        XCTAssertEqual(document.lines.map(\.text).joined(separator: "\n"), formatted)
        XCTAssertEqual(document.foldableIDs.count, 3)
        XCTAssertEqual(document.visibleLines(collapsed: [0]).count, 1)
        XCTAssertEqual(document.displayText(for: document.lines[0], collapsed: [0]), "{ … }")
        let array = try XCTUnwrap(document.lines.first { $0.text.contains("\"items\"") })
        let visible = document.visibleLines(collapsed: [array.id])
        XCTAssertTrue(visible.contains { $0.text.contains("\"empty\"") })
        XCTAssertFalse(visible.contains { $0.text.contains("\"number\"") })
        XCTAssertTrue(document.displayText(for: array, collapsed: [array.id]).hasSuffix("],"))
        XCTAssertEqual(document.visibleLines(collapsed: []).count, document.lines.count)
    }

    func testCollapseAllAndEmptyContainers() throws {
        let document = FoldableJSONDocument(formattedText: try TextToolService.formatJSON(#"[{},[],{"a":[1,2]}]"#))
        XCTAssertEqual(document.visibleLines(collapsed: document.foldableIDs).count, 1)
        XCTAssertFalse(document.lines.filter { $0.text.contains("{}") || $0.text.contains("[]") }.contains { $0.closingLine != nil })
    }

    func testFoldNestedXMLDocument() throws {
        let formatted = try TextToolService.formatXML(#"<root><items><item>1</item></items><empty/></root>"#)
        let document = FoldableXMLDocument(formattedText: formatted)
        XCTAssertEqual(document.foldableIDs.count, 2)
        XCTAssertEqual(document.visibleLines(collapsed: [0]).count, 1)
        XCTAssertEqual(document.displayText(for: document.lines[0], collapsed: [0]), "<root> … </root>")

        let longLine = String(repeating: "a", count: 250)
        let longXML = FoldableXMLDocument(formattedText: "<root>\n  <ext>\(longLine)</ext>\n</root>")
        XCTAssertGreaterThan(longXML.contentWidth, 1400)
        let longJSON = FoldableJSONDocument(formattedText: "{\n  \"ext\": \"\(longLine)\"\n}")
        XCTAssertGreaterThan(longJSON.contentWidth, 1400)
    }

    @MainActor
    func testLargeResultWindowRetainsSnapshotAndSupportsFullScreen() async throws {
        _ = NSApplication.shared
        let source = try TextToolService.formatJSON(#"{"message":"读取结果","items":[1,2,3]}"#)
        let window = ToolResultWindowController.makeWindow(tool: .json, output: source)
        defer { window.close() }
        let hosting = try XCTUnwrap(window.contentView as? NSHostingView<ToolResultReader>)
        XCTAssertEqual(hosting.rootView.output, source)
        XCTAssertTrue(window.styleMask.contains(.resizable))
        XCTAssertTrue(window.collectionBehavior.contains(.fullScreenPrimary))
        window.orderFront(nil)
        // 等待 SwiftUI 的后台折叠索引发布后，再检查原生布局和可选的视觉输出。
        try await Task.sleep(for: .milliseconds(250))
        hosting.layoutSubtreeIfNeeded()
        XCTAssertGreaterThan(hosting.bounds.width, 600)
        if let directory = ProcessInfo.processInfo.environment["ONEBOARD_RESULTS_RENDER"] {
            try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
            for dark in [false, true] {
                window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                for tool in [TextTool.json, .explainError] {
                    let output = tool == .json ? source : "## 错误原因\n\n**上游请求超时**，请依次检查网络与服务状态。\n\n- 查看请求耗时\n- 核对连接与超时配置\n\n```java\nfeign.FeignException.GatewayTimeout\n```"
                    window.title = "\(tool.rawValue) · 结果"
                    hosting.rootView = ToolResultReader(tool: tool, output: output)
                    try await Task.sleep(for: .milliseconds(250))
                    hosting.layoutSubtreeIfNeeded()
                    let frame = try XCTUnwrap(window.contentView?.superview)
                    let bitmap = try XCTUnwrap(frame.bitmapImageRepForCachingDisplay(in: frame.bounds))
                    frame.cacheDisplay(in: frame.bounds, to: bitmap)
                    try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(tool.rawValue)-\(dark).png"))
                }
            }
        }
    }
}
