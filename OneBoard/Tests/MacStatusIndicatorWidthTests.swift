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

    @MainActor
    func testMenuBarIconsUseUnified18ptTemplateCanvas() {
        let main = MenuBarManager.oneBoardMenuBarIcon()
        XCTAssertEqual(main.size, NSSize(width: 18, height: 18))
        XCTAssertTrue(main.isTemplate)

        let calendar = MenuBarManager.calendarIcon(for: Date())
        XCTAssertEqual(calendar.size, NSSize(width: 18, height: 18))
        XCTAssertTrue(calendar.isTemplate)

        let fallback = MenuBarManager.macStatusFallbackIcon()
        XCTAssertEqual(fallback.size, NSSize(width: 18, height: 18))
        XCTAssertTrue(fallback.isTemplate)

        let cpuSmall = MenuBarManager.macStatusMetricImage(symbolName: "cpu", text: "5%", reservedTemplate: "100%")
        let cpuFull = MenuBarManager.macStatusMetricImage(symbolName: "cpu", text: "100%", reservedTemplate: "100%")
        XCTAssertEqual(cpuSmall.size, cpuFull.size)
        XCTAssertEqual(cpuSmall.size.height, 18)
        XCTAssertTrue(cpuSmall.isTemplate)
    }
}
