@testable import OneBoardTextTools
import XCTest
@testable import OneBoardKit

final class TextToolsPresentationTests: XCTestCase {
    @MainActor
    func testEveryTextToolHasDirectShortcutTarget() {
        let targets = QuickLaunchBindings.tools.compactMap { QuickLaunchBindings.textToolTarget($0.0) }
        XCTAssertEqual(Set(targets), Set(TextTool.allCases))
        // 选文动作保留原路径，不能被直接打开窗口的动作吞掉。
        for target in ["polish", "summarize", "explainError"] {
            XCTAssertNil(QuickLaunchBindings.textToolTarget(target))
        }
    }
    func testMarkdownPreservesHeadingsCodeAndLists() {
        let blocks = ToolMarkdownBlock.parse("## 原因\n\n**连接失败**\n\n- 检查配置\n\n```swift\nlet value = 1\n```\n> 注意")
        XCTAssertEqual(blocks.map(\.kind), [.heading(2), .paragraph, .paragraph, .code("swift"), .quote])
        XCTAssertEqual(blocks[3].text, "let value = 1")
        XCTAssertEqual(blocks[2].text, "• 检查配置")
    }
    func testMarkdownTableUsesHeaderAndDataWithoutSeparatorRow() {
        let blocks = ToolMarkdownBlock.parse("| 原因 | 处理 |\n| --- | --- |\n| 超时 | 重试 |")
        XCTAssertEqual(blocks.first?.kind, .table([["原因", "处理"], ["超时", "重试"]]))
    }
    func testUnclosedCodeFenceRetainsContent() {
        XCTAssertEqual(ToolMarkdownBlock.parse("```\n# literal\n").first?.kind, .code(""))
    }
    func testPublicIPDecodingAndFailures() throws {
        let data = Data(#"{"success":true,"ip":"203.0.113.1","country":"示例","connection":{"asn":123}}"#.utf8)
        let info = try PublicIPService.decode(data, status: 200)
        XCTAssertEqual(info.location, "示例")
        XCTAssertEqual(info.connection?.asn, 123)
        XCTAssertThrowsError(try PublicIPService.decode(data, status: 429))
        XCTAssertThrowsError(try PublicIPService.decode(Data(#"{"success":false,"message":"limit"}"#.utf8), status: 200))
    }
}
