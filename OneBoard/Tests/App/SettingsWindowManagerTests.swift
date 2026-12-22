import AppKit
import XCTest
@testable import OneBoardKit

@MainActor
final class SettingsWindowManagerTests: XCTestCase {
    private final class SettingsPanel: NSPanel {
        var minimized = false
        var hideCount = 0
        override var isVisible: Bool { !minimized && hideCount == 0 }
        override var isMiniaturized: Bool { minimized }
        override var isKeyWindow: Bool { false }
        override func orderOut(_ sender: Any?) { hideCount += 1 }
    }

    func testRepeatedAuxiliaryActivationPreservesNonKeySettings() {
        let app = NSApplication.shared
        let policy = app.activationPolicy()
        for minimized in [false, true] {
            let panel = SettingsPanel(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: true)
            panel.minimized = minimized
            let center = NotificationCenter()
            let manager = SettingsWindowManager(window: panel, notifications: center)
            for name in ["OneBoardWillActivateAuxiliaryWindow", "com.oneboard.willActivateAuxiliaryWindow",
                         "oneBoardWillActivateAuxiliaryWindow", "OneBoardWillActivateAuxiliaryWindow"] {
                center.post(name: Notification.Name(name), object: nil)
            }
            XCTAssertEqual(panel.hideCount, 0)
            XCTAssertEqual(manager.isWindowVisible, !minimized)
            XCTAssertEqual(app.activationPolicy(), policy)
        }
    }

    func testAuxiliaryPanelToggleLeavesSettingsInWindowList() {
        let app = NSApplication.shared
        let policy = app.activationPolicy()
        let center = NotificationCenter()
        func fixture() -> NSPanel {
            let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 40, height: 40),
                                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.alphaValue = 0
            panel.ignoresMouseEvents = true
            panel.hidesOnDeactivate = false
            panel.animationBehavior = .none
            return panel
        }
        let settings = fixture()
        let floating = fixture()
        defer {
            floating.orderOut(nil)
            settings.orderOut(nil)
        }
        let manager = SettingsWindowManager(window: settings, notifications: center)
        settings.orderBack(nil)
        XCTAssertTrue(manager.isWindowVisible)
        XCTAssertFalse(settings.isKeyWindow)
        let event = Notification.Name("OneBoardWillActivateAuxiliaryWindow")
        for _ in 0..<3 {
            center.post(name: event, object: nil)
            floating.orderFront(nil)
            XCTAssertTrue(floating.isVisible)
            center.post(name: event, object: nil)
            floating.orderOut(nil)
            XCTAssertFalse(floating.isVisible)
            XCTAssertTrue(manager.isWindowVisible)
        }
        settings.orderOut(nil)
        center.post(name: event, object: nil)
        XCTAssertFalse(manager.isWindowVisible)
        XCTAssertEqual(app.activationPolicy(), policy)
    }
}
