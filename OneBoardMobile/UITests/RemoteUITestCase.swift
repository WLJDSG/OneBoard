import XCTest

@MainActor
class RemoteUITestCase: XCTestCase {
    let app = XCUIApplication()
    let code = "0123456789abcdef0123456789abcdef"
    var field: XCUIElement { app.secureTextFields["remote.code"] }
    var fixture: XCUIElement { app.buttons["remote.nearby.fixture"] }
    var stalled: XCUIElement { app.buttons["remote.nearby.stall"] }
    var quickConnect: XCUIElement { app.buttons["remote.quickConnect"] }
    var pairResult: XCUIElement {
        app.descendants(matching: .any).matching(identifier: "remote.pairResult").firstMatch
    }

    override func setUp() async throws {
        continueAfterFailure = false
        app.launchEnvironment["ONEBOARD_TEST_SESSION"] = "1"
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        XCTAssertTrue(field.appears(within: 25))
        #if targetEnvironment(simulator)
        if UIDevice.current.userInterfaceIdiom == .pad {
            // iPadOS may restore the previous split pair on the next simulator boot.
            let window = app.windows.firstMatch
            if window.frame.width < 820 {
                let board = XCUIApplication(bundleIdentifier: "com.apple.springboard")
                window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0))
                    .withOffset(CGVector(dx: 0, dy: 12)).tap()
                try await Task.sleep(for: .milliseconds(800))
                let id = "top-affordance-full-screen-button"
                let button = board.buttons[id].exists ? board.buttons[id] : app.buttons[id]
                XCTAssertTrue(button.appears(within: 4))
                button.tap()
                try await Task.sleep(for: .seconds(1))
                XCTAssertEqual(window.frame.width, 834, accuracy: 2)
            }
        }
        #endif
        XCTAssertTrue(fixture.appears(within: 10))
    }

    override func tearDown() async throws {
        if app.state == .runningForeground { app.terminate() }
        XCUIDevice.shared.orientation = .portrait
    }

    func evidence(_ name: String) {
        #if targetEnvironment(simulator)
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        #endif
    }

    func enterCode(_ value: String, replacing count: Int = 0) {
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 6))
        XCTAssertTrue(field.wait(for: \.isHittable, toEqual: true, timeout: 5))
        field.tap()
        // During the foreground animation the first tap may precede keyboard activation.
        if !app.keyboards.firstMatch.appears(within: 1.5) { field.tap() }
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: count) + value)
    }

    /// A dedicated process generates fresh host keys and a new invitation.
    /// The runner knows the fixture's synthetic digits but never the TLS secret.
    func launchShortCodeFixture(trustGrants: Int? = nil) {
        app.terminate()
        app.launchEnvironment["ONEBOARD_TEST_PAIRING_CHOICE"] = trustGrants == nil ? "once" : "trust"
        app.launchEnvironment["ONEBOARD_TEST_PAIRING_GRANTS"] = trustGrants.map { String($0) }
        app.launch()
        XCTAssertTrue(field.appears(within: 25))
        XCTAssertTrue(fixture.appears(within: 10))
    }

    func submitShortCode(_ value: String = "001234", replacing count: Int = 0) {
        enterCode(value, replacing: count)
        XCTAssertTrue(quickConnect.appears(within: 5))
        XCTAssertTrue(quickConnect.isEnabled)
        XCTAssertFalse(fixture.exists)
        XCTAssertFalse(stalled.exists)
        quickConnect.tap()
    }

    func tapDialog(_ item: XCUIElement, file: StaticString = #filePath, line: UInt = #line) throws {
        // On iPad the popover may still cover a button in the newly presented alert.
        guard item.appears(within: 6) else {
            XCTFail("Dialog did not appear", file: file, line: line)
            return
        }
        var previous = CGRect.null
        var settled = 0
        for _ in 0..<20 {
            let frame = item.frame
            settled = item.isHittable && frame == previous && !frame.isEmpty ? settled + 1 : 0
            if settled >= 3 {
                item.tap()
                XCTAssertTrue(item.disappears(within: 4), file: file, line: line)
                return
            }
            previous = frame
            Thread.sleep(forTimeInterval: 0.15)
        }
        XCTFail("Dialog did not settle", file: file, line: line)
    }

    func connect() throws {
        enterCode(code)
        XCTAssertTrue(fixture.isEnabled)
        fixture.tap()
        XCTAssertTrue(app.otherElements["remote.pad"].appears(within: 25))
        XCTAssertFalse(app.buttons["请求控制"].exists)
    }

    func connectWithControl() throws {
        try connect()
        // Data-channel control can be granted before the decoder emits its first frame.
        XCTAssertTrue(app.staticTexts["等待画面"].disappears(within: 12))
    }
}

@MainActor
extension XCUIElement {
    func appears(within limit: TimeInterval) -> Bool { exists || waitForExistence(timeout: limit) }
    func disappears(within limit: TimeInterval) -> Bool { !exists || waitForNonExistence(timeout: limit) }
}
