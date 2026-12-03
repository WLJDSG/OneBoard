import AppKit
import XCTest
@testable import OneBoardKit

@MainActor
final class TopAcrylicClipboardPerformanceTests: XCTestCase {
    func testCardPreviewTextTruncatesLargeContentToBoundedPrefix() {
        let longText = String(repeating: "a", count: 5_000)
        let entry = ClipboardEntry(
            id: 1,
            contentType: "text",
            plainText: longText,
            data: Data(longText.utf8)
        )
        let preview = TopClipboardMetadataCache.cardPreviewText(for: entry)
        XCTAssertEqual(preview.count, 240)
    }

    func testAppDisplayNameCachesAndHandlesMissingBundleID() {
        XCTAssertEqual(TopClipboardMetadataCache.appDisplayName(for: nil), "系统")
        XCTAssertEqual(TopClipboardMetadataCache.appDisplayName(for: ""), "系统")
        XCTAssertEqual(
            TopClipboardMetadataCache.appDisplayName(for: "com.example.NonExistentDemoApp"),
            "NonExistentDemoApp"
        )
    }

    func testClipboardStateSeparatesMouseSelectionFromKeyboardScrollRequests() {
        let state = TopAcrylicClipboardState()
        XCTAssertEqual(state.selectedIndex, 0)
        XCTAssertEqual(state.scrollRequestToken, 0)

        state.selectByMouse(3)
        XCTAssertEqual(state.selectedIndex, 3)
        XCTAssertEqual(state.scrollRequestToken, 0)

        state.selectByKeyboard(4)
        XCTAssertEqual(state.selectedIndex, 4)
        XCTAssertEqual(state.scrollRequestToken, 1)

        state.resetSelectionToStart()
        XCTAssertEqual(state.selectedIndex, 0)
        XCTAssertEqual(state.scrollRequestToken, 2)
    }

    func testHorizontalWheelScrollMathAccumulatesReversesAndConverges() {
        // 同向连续滚动累加并钳制边界
        let t1 = HorizontalWheelScrollMath.nextTargetX(
            currentX: 100,
            currentTargetX: 100,
            hasActiveAnimation: false,
            deltaX: 140,
            maxX: 500
        )
        XCTAssertEqual(t1, 240)

        let t2 = HorizontalWheelScrollMath.nextTargetX(
            currentX: 120,
            currentTargetX: t1,
            hasActiveAnimation: true,
            deltaX: 400,
            maxX: 500
        )
        XCTAssertEqual(t2, 500)

        // 反向滚动从当前位置立即转向
        let tReversed = HorizontalWheelScrollMath.nextTargetX(
            currentX: 180,
            currentTargetX: 450,
            hasActiveAnimation: true,
            deltaX: -60,
            maxX: 500
        )
        XCTAssertEqual(tReversed, 120)

        // 指数追随最终收敛到目标值
        var x: CGFloat = 0
        var finished = false
        for _ in 0..<80 {
            let result = HorizontalWheelScrollMath.step(currentX: x, targetX: 200, dt: 1.0 / 120.0)
            x = result.x
            if result.finished {
                finished = true
                break
            }
        }
        XCTAssertTrue(finished)
        XCTAssertEqual(x, 200)
    }

    func testQuickLookPanelSizeAdaptsToScreenAndImageAspect() {
        let screen = NSRect(x: 0, y: 0, width: 1512, height: 944)
        let wideImage = ClipboardEntry(id: 10, contentType: "image", data: Data([0x01]))
        let wideSize = TopAcrylicClipboardWindowManager.quickLookPanelSize(
            for: wideImage,
            imagePixelSize: CGSize(width: 2400, height: 1200),
            in: screen
        )
        XCTAssertGreaterThan(wideSize.width, wideSize.height)
        XCTAssertLessThanOrEqual(wideSize.width, 1160)
        XCTAssertLessThanOrEqual(wideSize.height, 820)
        XCTAssertGreaterThanOrEqual(wideSize.width, 680)

        let textEntry = ClipboardEntry(id: 11, contentType: "text", plainText: "hello", data: Data("hello".utf8))
        let textSize = TopAcrylicClipboardWindowManager.quickLookPanelSize(
            for: textEntry,
            imagePixelSize: nil,
            in: screen
        )
        XCTAssertGreaterThan(textSize.width, 520)
        XCTAssertGreaterThan(textSize.height, 340)
    }
}
