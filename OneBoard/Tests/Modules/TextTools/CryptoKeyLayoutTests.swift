@testable import OneBoardTextTools
import AppKit
import SwiftUI
import XCTest
@testable import OneBoardKit

final class CryptoKeyLayoutTests: XCTestCase {
    @MainActor
    func testSwitchingAlgorithmsDoesNotResizeToolWindow() {
        let model = TextToolsViewModel(tool: .crypto)
        let window = TextToolsWindowManager.makeWindow(model: model)
        defer { window.close() }
        window.setContentSize(NSSize(width: 960, height: 680))
        let original = window.frame.size
        for algorithm in CryptoAlgorithm.all {
            model.cryptoOperation = algorithm.forward
            model.key = String(repeating: "A", count: 2048)
            model.cryptoOptions.signature = String(repeating: "B", count: 2048)
            window.contentView?.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
            XCTAssertEqual(window.frame.size, original, algorithm.title)
        }
    }

    @MainActor
    func testLongHMACKeyDoesNotExpandParameterArea() {
        let model = TextToolsViewModel(tool: .crypto)
        model.cryptoOperation = .hmacSHA1
        var heights: [CGFloat] = []
        for key in ["short", String(repeating: "A", count: 2048)] {
            model.key = key
            var measured: CGFloat = 0
            let view = NSHostingView(rootView: VStack {
                CryptoOptionsView(model: model)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { measured = $0 }
                Color.clear.frame(minHeight: 100)
            }.frame(width: 870, height: 800))
            view.frame = NSRect(x: 0, y: 0, width: 870, height: 800)
            view.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            XCTAssertGreaterThan(measured, 0)
            heights.append(measured)
        }
        XCTAssertEqual(heights[0], heights[1], accuracy: 1)
        XCTAssertLessThan(heights[1], 330)
    }
}
