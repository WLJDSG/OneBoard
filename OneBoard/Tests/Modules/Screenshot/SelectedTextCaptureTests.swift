import AppKit
import XCTest
@testable import OneBoardKit

@MainActor
final class SelectedTextCaptureTests: XCTestCase {
    func testDelayedCopyIsCapturedAndOriginalClipboardRestored() async {
        let board = NSPasteboard(name: .init("oneboard-selection-\(UUID().uuidString)"))
        board.setString("原剪贴板", forType: .string)
        let write = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(320))
            board.clearContents(); board.setString("选中的内容", forType: .string)
        }
        let text = await SelectedTextReader.copySelectedText(pasteboard: board, sendCopy: {})
        XCTAssertEqual(text, "选中的内容")
        await write.value
        XCTAssertEqual(board.string(forType: .string), "原剪贴板")
        board.releaseGlobally()
    }
}
