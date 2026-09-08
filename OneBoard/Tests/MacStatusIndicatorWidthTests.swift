import AppKit
import XCTest
@testable import OneBoardKit

final class MacStatusIndicatorWidthTests: XCTestCase {
    @MainActor
    func testNetworkCanvasDoesNotResizeAcrossDigitsAndUnits() {
        let baseline = MenuBarManager.networkImage(upload: 0, download: 0).size
        let speeds: [Double] = [9.0 * 1024, 10 * 1024, 999 * 1024, 1_048_576, 123_456_789, 12_345_678_900]
        for speed in speeds {
            XCTAssertEqual(MenuBarManager.networkImage(upload: speed, download: speed / 2).size, baseline)
        }
    }
}
