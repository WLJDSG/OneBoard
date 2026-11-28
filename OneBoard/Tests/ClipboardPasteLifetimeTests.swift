import AppKit
import XCTest
@testable import OneBoardKit

@MainActor
final class ClipboardPasteLifetimeTests: XCTestCase {
    func testClosingFloatingWindowRetainsModelUntilDelayedPasteCompletes() async {
        var model: ClipboardListViewModel?
        weak var observedModel: ClipboardListViewModel?
        let pasted = expectation(description: "delayed paste completed")
        var closed = false
        model = ClipboardListViewModel(pasteCoordinatorFactory: { _, paste in
            ClipboardPasteCoordinator(
                pasteboardWriter: { _ in },
                targetAppProvider: { nil },
                closeClipboardWindow: {
                    model = nil // 模拟浮窗释放最后一个视图所有者。
                    closed = true
                },
                localPasteActionProvider: { nil },
                pasteAction: { app in
                    XCTAssertTrue(closed)
                    XCTAssertNotNil(observedModel, "窗口关闭不能使延迟粘贴的实际模型提前释放")
                    await paste(app) // nil 目标不会激活应用、写剪贴板或发送系统按键。
                    pasted.fulfill()
                }
            )
        })
        observedModel = model
        let entry = ClipboardEntry(contentType: PasteboardTypeMapper.ContentType.text.rawValue,
                                   plainText: "lifetime fixture", data: Data("lifetime fixture".utf8), createdAt: Date())
        model?.selectAndPaste(entry)
        await fulfillment(of: [pasted], timeout: 3)
        for _ in 0..<20 where observedModel != nil {
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertNil(model)
        XCTAssertNil(observedModel, "完成后必须释放模型，不能形成循环引用")
    }
}
