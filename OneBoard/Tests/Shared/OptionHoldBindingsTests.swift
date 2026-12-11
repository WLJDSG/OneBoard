import AppKit
import XCTest
@testable import OneBoardKit

final class OptionHoldBindingsTests: XCTestCase {
    func testHoldThresholdReleaseAndShortcutSuppression() {
        var state = OptionHoldState()
        XCTAssertFalse(state.update(optionOnly: true, optionDown: true, now: 0))
        XCTAssertFalse(state.update(optionOnly: true, optionDown: true, now: 0.99))
        XCTAssertTrue(state.update(optionOnly: true, optionDown: true, now: 1.0))
        state.shortcutTriggered()
        XCTAssertFalse(state.update(optionOnly: true, optionDown: true, now: 4))
        XCTAssertFalse(state.update(optionOnly: false, optionDown: false, now: 5))
        XCTAssertFalse(state.update(optionOnly: true, optionDown: true, now: 6))
        XCTAssertTrue(state.update(optionOnly: true, optionDown: true, now: 7.0))
        XCTAssertFalse(state.update(optionOnly: false, optionDown: false, now: 7.6))
    }
    func testOtherModifiersSuppressUntilOptionReleased() {
        var state = OptionHoldState()
        _ = state.update(optionOnly: true, optionDown: true, now: 0)
        XCTAssertFalse(state.update(optionOnly: false, optionDown: true, now: 1))
        XCTAssertFalse(state.update(optionOnly: true, optionDown: true, now: 3))
    }
}

extension OptionHoldBindingsTests {
    @MainActor
    func testPanelAppearsWithoutTakingKeyAndClosesOnReleaseAndShortcut() throws {
        let controller = OptionHoldBindingsPanel()
        let previous = NSApplication.shared.keyWindow
        controller.update(modifiers: .option, now: 0)
        XCTAssertNil(controller.panel)
        controller.update(modifiers: .option, now: 1.0)
        let panel = try XCTUnwrap(controller.panel)
        XCTAssertTrue(panel.isVisible)
        XCTAssertTrue(NSApp.keyWindow === previous)
        if let directory = ProcessInfo.processInfo.environment["ONEBOARD_TOOLS_RENDER"], let view = panel.contentView {
            view.layoutSubtreeIfNeeded()
            let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: directory).appendingPathComponent("快捷键速查.png"))
        }
        controller.update(modifiers: [], now: 1.6)
        XCTAssertNil(controller.panel)
        controller.update(modifiers: .option, now: 2)
        controller.update(modifiers: .option, now: 3.0)
        XCTAssertNotNil(controller.panel)
        controller.shortcutTriggered()
        XCTAssertNil(controller.panel)
        controller.update(modifiers: .option, now: 6)
        XCTAssertNil(controller.panel)
    }

    @MainActor
    func testActiveSheetHostResolvesTopmostAttachedSheet() throws {
        let controller = OptionHoldBindingsPanel()
        controller.update(modifiers: .option, now: 0)
        controller.update(modifiers: .option, now: 1.0)
        let panel = try XCTUnwrap(controller.panel)
        XCTAssertTrue(OptionHoldBindingsPanel.activeSheetHost(startingFrom: panel) === panel)

        let sheetWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 240),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        panel.beginSheet(sheetWindow)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))

        XCTAssertTrue(OptionHoldBindingsPanel.activeSheetHost(startingFrom: panel) === sheetWindow)

        panel.endSheet(sheetWindow, returnCode: .cancel)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        controller.shortcutTriggered()
        XCTAssertNil(controller.panel)
    }
}
