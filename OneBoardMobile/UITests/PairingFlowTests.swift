import XCTest

final class PairingFlowTests: RemoteUITestCase {
    func testHomeIcon() throws {
        XCUIDevice.shared.press(.home)
        let board = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        XCTAssertTrue(board.wait(for: .runningForeground, timeout: 12))
        let candidates = board.icons.matching(NSPredicate(format: "label == 'OneBoard'"))
        // SpringBoard also exposes off-page placeholders with a zero-sized frame.
        for page in 0..<8 {
            if let icon = candidates.allElementsBoundByIndex.first(where: { !$0.frame.isEmpty && $0.isHittable }) {
                evidence("Home-OneBoard")
                icon.tap()
                XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
                XCTAssertTrue(field.appears(within: 8))
                return
            }
            if page == 0 { XCUIDevice.shared.press(.home) }
            else if page < 7 { board.swipeLeft() }
        }
        XCTFail("OneBoard has no tappable home icon")
    }

    func testInvalidCodesScannerCancelRetry() throws {
        XCTAssertFalse(fixture.isEnabled)
        app.buttons["重新查找"].tap()
        #if targetEnvironment(simulator)
        app.buttons["扫码配对"].tap()
        let back = app.buttons["取消"]
        XCTAssertTrue(back.appears(within: 6))
        evidence("Scanner-unavailable")
        back.tap()
        #endif
        enterCode("001")
        XCTAssertTrue(app.staticTexts["请输入 6 位数字，或重新扫码。"].appears(within: 4))
        XCTAssertFalse(quickConnect.exists && quickConnect.isEnabled)
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 3) + code)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "已读取配对码"))
            .firstMatch.appears(within: 4))
        XCTAssertTrue(stalled.appears(within: 4))
        XCTAssertTrue(stalled.isEnabled)
        stalled.tap()
        let cancel = app.buttons["取消连接"]
        XCTAssertTrue(cancel.appears(within: 6))
        cancel.tap()
        XCTAssertTrue(field.appears(within: 6))
        XCTAssertFalse(fixture.isEnabled)
        enterCode(code)
        stalled.tap()
        XCTAssertTrue(cancel.appears(within: 4))
        XCTAssertTrue(app.staticTexts["邀请已到期，请重新连接。"].appears(within: 10))
        XCTAssertTrue(cancel.disappears(within: 3))
        XCTAssertFalse(fixture.isEnabled)
        enterCode(String(repeating: "0", count: 32))
        fixture.tap()
        XCTAssertTrue(cancel.disappears(within: 14))
        XCTAssertFalse(app.otherElements["remote.pad"].exists)
        evidence("Incorrect-code")
        app.buttons["重新查找"].tap()
        try connect()
        evidence("View-only")
        app.buttons["断开连接"].tap()
        XCTAssertTrue(field.appears(within: 6))
    }

    func testWrongShortCodeThenRetryOnce() throws {
        launchShortCodeFixture()
        let saved = app.buttons.matching(identifier: "remote.saved")
        let previous = saved.count
        submitShortCode("001235")
        let rejected = app.staticTexts["配对码不正确或连接已中断，请核对后重试。"]
        XCTAssertTrue(rejected.appears(within: 15))
        XCTAssertFalse(app.otherElements["remote.pad"].exists)
        XCTAssertFalse(pairResult.exists)
        XCTAssertEqual(saved.count, previous)
        submitShortCode(replacing: 6)
        XCTAssertTrue(app.otherElements["remote.pad"].appears(within: 30))
        XCTAssertTrue(app.staticTexts["局域网直连"].appears(within: 12))
        XCTAssertTrue(app.staticTexts["等待画面"].disappears(within: 12))
        XCTAssertFalse(pairResult.appears(within: 2))
        XCTAssertFalse(app.buttons["左键"].exists)
        evidence("Short-code-once")
        app.buttons["断开连接"].tap()
        XCTAssertTrue(field.appears(within: 6))
        XCTAssertTrue(fixture.appears(within: 6))
        XCTAssertEqual(saved.count, previous)
    }

    func testShortCodeTrustForDocuments() throws {
        try verifyTrust(grants: 3, detail: "需在 Mac 上确认桌面授权")
    }

    func testShortCodeTrustForViewing() throws {
        try verifyTrust(grants: 1, detail: "验证身份即可观看")
    }

    func testShortCodeSavedWithoutStandby() throws {
        try verifyTrust(grants: 0, detail: "检查待命权限")
    }

    private func verifyTrust(grants: Int, detail: String) throws {
        launchShortCodeFixture(trustGrants: grants)
        let saved = app.buttons.matching(identifier: "remote.saved")
        let existing = saved.allElementsBoundByIndex.map(\.label)
        let peer = saved.matching(NSPredicate(format: "NOT (label IN %@)", existing as NSArray)).firstMatch
        submitShortCode()
        XCTAssertTrue(pairResult.appears(within: 30))
        XCTAssertTrue(pairResult.label.contains("已保存这台 Mac"))
        XCTAssertTrue(pairResult.label.contains(detail))
        let tools = app.buttons["remote.mode.keyboard"]
        XCTAssertTrue(tools.isHittable)
        XCTAssertFalse(pairResult.frame.intersects(tools.frame))
        XCTAssertTrue(app.staticTexts["等待画面"].disappears(within: 12))
        XCTAssertTrue(app.otherElements["remote.pad"].isHittable)
        evidence("Short-code-trust-\(grants)")
        app.buttons["完成"].tap()
        XCTAssertTrue(pairResult.disappears(within: 6))
        XCTAssertTrue(app.otherElements["remote.pad"].appears(within: 10))
        XCTAssertTrue(app.staticTexts["局域网直连"].appears(within: 12))
        XCTAssertTrue(app.staticTexts["等待画面"].disappears(within: 12))
        XCTAssertFalse(app.buttons["左键"].exists)
        app.buttons["断开连接"].tap()
        XCTAssertTrue(peer.appears(within: 10))
        XCTAssertEqual(saved.count, existing.count + 1)
        // Restart to distinguish Keychain persistence from an in-memory list.
        app.terminate()
        app.launch()
        XCTAssertTrue(peer.appears(within: 20))
        XCTAssertEqual(saved.count, existing.count + 1)
        try forgetFixture(peer)
        XCTAssertEqual(saved.count, existing.count)
    }

    func testBackgroundReconnectionAndSavedDevice() throws {
        try connect()
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 10))
        app.activate()
        XCTAssertTrue(app.otherElements["remote.pad"].appears(within: 8))
        app.buttons["记住这台 Mac"].firstMatch.tap()
        try tapDialog(app.alerts.buttons["记住这台 Mac"])
        let saved = app.staticTexts["已记住这台设备"]
        XCTAssertTrue(saved.appears(within: 10))
        app.buttons["断开连接"].tap()
        let peer = app.buttons["remote.saved"].firstMatch
        XCTAssertTrue(peer.appears(within: 10))
        peer.tap()
        XCTAssertTrue(app.staticTexts["没有找到已配对的 Mac，请确认它正在同网待命。"].appears(within: 6))
        evidence("Remembered-offline")
        try forgetFixture(peer)
    }

    private func forgetFixture(_ peer: XCUIElement) throws {
        peer.swipeLeft(velocity: .slow)
        if app.buttons["忘记"].exists { app.buttons["忘记"].tap() }
        try tapDialog(app.alerts.buttons["忘记"])
        XCTAssertTrue(peer.disappears(within: 8))
    }
}
