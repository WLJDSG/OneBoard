import AppKit
import XCTest
@testable import OneBoardKit

@MainActor
final class PinnedScreenshotWindowTests: XCTestCase {
    func testZoomedFrameShrinksAndGrowsAroundCenterWithinBounds() {
        let baseSize = CGSize(width: 400, height: 200)
        let initial = NSRect(x: 100, y: 100, width: 400, height: 200)

        // 缩小：保持中心点不变与宽高比一致
        let shrunk = PinnedScreenshotHostingView.zoomedFrame(
            currentFrame: initial,
            baseSize: baseSize,
            currentScale: 1.0,
            scaleFactor: 0.5
        )
        XCTAssertEqual(shrunk.scale, 0.5, accuracy: 0.001)
        XCTAssertEqual(shrunk.frame.width, 200)
        XCTAssertEqual(shrunk.frame.height, 100)
        XCTAssertEqual(shrunk.frame.midX, initial.midX, accuracy: 1.0)
        XCTAssertEqual(shrunk.frame.midY, initial.midY, accuracy: 1.0)

        // 极限缩小：不小于最小安全尺寸（48pt）
        let minResult = PinnedScreenshotHostingView.zoomedFrame(
            currentFrame: initial,
            baseSize: baseSize,
            currentScale: 0.2,
            scaleFactor: 0.1
        )
        XCTAssertGreaterThanOrEqual(minResult.frame.width, 48)
        XCTAssertGreaterThanOrEqual(minResult.frame.height, 48)

        // 极限放大：不超过 5.0 倍上限
        let maxResult = PinnedScreenshotHostingView.zoomedFrame(
            currentFrame: initial,
            baseSize: baseSize,
            currentScale: 4.5,
            scaleFactor: 2.0
        )
        XCTAssertEqual(maxResult.scale, 5.0, accuracy: 0.001)
        XCTAssertEqual(maxResult.frame.width, 2000)
        XCTAssertEqual(maxResult.frame.height, 1000)
    }
}
