@testable import OneBoardTextTools
import AppKit
import XCTest
@testable import OneBoardKit

final class TextToolsFollowupTests: XCTestCase {
    @MainActor
    func testRebindingMovesSameToolIncludingLegacyAlias() {
        let previous = ["Q": QuickLaunchBinding(kind: "tool", target: "explainError", title: "解释选中报错"),
                        "J": QuickLaunchBinding(kind: "tool", target: "json", title: "JSON"),
                        "A": QuickLaunchBinding(kind: "app", target: "/Example.app", title: "App")]
        let changed = QuickLaunchBindings.assign(QuickLaunchBinding(kind: "tool", target: "openExplainError", title: "解释报错"), to: "W", in: previous)
        XCTAssertNil(changed["Q"])
        XCTAssertEqual(changed["W"]?.target, "openExplainError")
        XCTAssertEqual(changed["J"]?.target, "json")
        XCTAssertEqual(changed["A"]?.target, "/Example.app")
    }
    @MainActor
    func testBrowserSelectionWinsOverPreviousClipboardScreenshot() async {
        var result = ""
        await TextToolShortcutAction.run(tool: .explainError, hasPermission: true,
            requestPermission: { XCTFail() }, readText: { "browser selection" },
            readImages: { [.data(Data([1]))] }, openImages: { _ in XCTFail("旧截图不能覆盖选文") },
            open: { text, autoRun in result = text; XCTAssertTrue(autoRun) })
        XCTAssertEqual(result, "browser selection")
    }
    @MainActor
    func testEmptySelectionFallsBackToScreenshot() async {
        var opened = false
        await TextToolShortcutAction.run(tool: .explainError, hasPermission: true,
            requestPermission: { XCTFail() }, readText: { "" },
            readImages: { [.data(Data([1]))] }, openImages: { _ in opened = true },
            open: { _, _ in XCTFail() })
        XCTAssertTrue(opened)
    }
    @MainActor
    func testScreenshotShortcutBypassesCopyAndPermissionThenOpensImages() async {
        var opened = false
        await TextToolShortcutAction.run(tool: .explainError, hasPermission: false,
            requestPermission: { XCTFail("读剪贴板截图不需要辅助功能") },
            readText: { XCTFail("不能先模拟复制覆盖截图"); return "" },
            readImages: { [.data(Data([1]))] }, openImages: { sources in opened = sources.count == 1 },
            open: { _, _ in XCTFail("截图不能退化为纯文本") })
        XCTAssertTrue(opened)
    }
}

extension TextToolsFollowupTests {
    @MainActor
    func testScreenshotImportPublishesPreviewBeforeAutomaticRequest() async throws {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 8, pixelsHigh: 8, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        let requested = expectation(description: "image request")
        var model: TextToolsViewModel!
        model = TextToolsViewModel(tool: .explainError, completeImages: { _, images, _ in
            XCTAssertEqual(images.count, 1)
            XCTAssertEqual(model.images, images, "请求前已发布截图预览")
            requested.fulfill()
            return "解释完成"
        })
        model.importImages([.data(png)], autoRun: true)
        await fulfillment(of: [requested], timeout: 3)
        model.close()
    }
    @MainActor
    func testRebindingSameKeyKeepsExactlyOneAndDoesNotDeduplicateApps() {
        let tool = QuickLaunchBinding(kind: "tool", target: "json", title: "JSON")
        let result = QuickLaunchBindings.assign(tool, to: "J", in: ["Q": tool, "J": tool])
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result["J"]?.target, "json")
        let app = QuickLaunchBinding(kind: "app", target: "/Example.app", title: "App")
        XCTAssertEqual(QuickLaunchBindings.assign(app, to: "W", in: ["Q": app]).count, 2)
    }
}
