import AppKit
import SwiftUI
import XCTest
@testable import OneBoardKit
@testable import OneBoardTextTools

final class ScrollAndPanelLayoutTests: XCTestCase {
    @MainActor
    func testCryptoParametersHaveNoOuterScrollContainer() {
        for operation: CryptoOperation in [.hmacSHA512, .rsaEncrypt, .rsaPSSSign] {
            let model = TextToolsViewModel(tool: .crypto)
            model.cryptoOperation = operation
            let hosting = NSHostingView(rootView: CryptoOptionsView(model: model).frame(width: 870))
            hosting.frame = NSRect(x: 0, y: 0, width: 870, height: 400)
            hosting.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            func scrolls(_ view: NSView) -> [NSScrollView] {
                (view as? NSScrollView).map { [$0] } ?? view.subviews.flatMap(scrolls)
            }
            // PEM 编辑器可以滚动文本，但不得有包住整个参数卡片的 ScrollView。
            for scroll in scrolls(hosting) {
                XCTAssertTrue(scroll.documentView is NSTextView, "\(operation): 参数卡片不能滚动")
            }
        }
    }

    @MainActor
    func testTranslationButtonIsNearBottomWithoutError() throws {
        let model = TranslationPanelViewModel(sourceText: "Hello", translationServiceType: .google)
        let hosting = NSHostingView(rootView: TranslationPanelView(viewModel: model, onTranslate: {}, onSelectService: { _ in }, onClose: {}).environment(\.colorScheme, .light))
        hosting.appearance = NSAppearance(named: .aqua)
        hosting.frame = CGRect(x: 0, y: 0, width: 560, height: 660)
        hosting.layoutSubtreeIfNeeded()
        let bitmap = try XCTUnwrap(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
        hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
        let scale = CGFloat(bitmap.pixelsHigh) / 660
        var lastBlueY = 0
        for y in 0..<bitmap.pixelsHigh {
            let color = try XCTUnwrap(bitmap.colorAt(x: Int(510 * scale), y: y)?.usingColorSpace(.sRGB))
            if color.blueComponent > 0.65 && color.redComponent < 0.4 && color.greenComponent < 0.55 { lastBlueY = y }
        }
        let bottomGap = 660 - CGFloat(lastBlueY) / scale
        XCTAssertGreaterThan(lastBlueY, 0)
        XCTAssertLessThanOrEqual(bottomGap, 24, "按钮下面不能为不存在的错误预留空白")
    }
}
