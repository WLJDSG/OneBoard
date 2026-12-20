#if ONEBOARD_LIVE_MAC && !ONEBOARD_REMOTE_UI_TESTS && !targetEnvironment(simulator)
import XCTest

/// Opt-in, attended bench only. The Mac owner chooses the display, approves the
/// document and confirms any pairing. Never read a code, screenshot or OS prompt.
@MainActor
final class LiveMacTests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() async throws {
        continueAfterFailure = false
        try XCTSkipUnless(ProcessInfo.processInfo.environment["ONEBOARD_TEST_DOCUMENT"] == "ready" || ((name.contains("testCurrentSessionLayout") || name.contains("testSearchAndKeyboard")) && ProcessInfo.processInfo.environment["ONEBOARD_TEST_LAYOUT"] == "ready"))
        XCUIDevice.shared.orientation = .portrait
        if (name.contains("testCurrentSessionLayout") || name.contains("testSearchAndKeyboard")) {
            app.activate()
            return
        }
        app.launch()
        try require(app.secureTextFields["remote.code"], within: 30)
        XCTAssertFalse(app.buttons["remote.nearby.fixture"].exists)
    }

    private func phase(_ name: String) {
        XCTContext.runActivity(named: "LiveMac " + name) { _ in }
    }

    private func require(_ element: XCUIElement, within seconds: TimeInterval = 8) throws {
        guard element.waitForExistence(timeout: seconds) else {
            throw NSError(domain: "LiveMac.missingControl", code: 1)
        }
    }

    private func activate(_ item: XCUIElement) throws {
        try require(item)
        XCTAssertTrue(item.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        XCTAssertTrue(item.wait(for: \.isHittable, toEqual: true, timeout: 5))
        item.tap()
    }

    private func tap(_ name: String) throws {
        try activate(app.buttons[name].firstMatch)
    }

    private func view() throws {
        try require(app.otherElements["remote.video"], within: 85)
        try require(app.staticTexts["局域网直连"], within: 15)
        phase("connected")
    }

    private func operate(_ marker: String, automatic: Bool) throws {
        let pad = app.descendants(matching: .any).matching(identifier: "remote.pad").firstMatch
        try require(pad, within: automatic ? 12 : 100)
        phase("granted")
        let video = app.descendants(matching: .any).matching(identifier: "remote.video").firstMatch
        try require(video)
        XCTAssertTrue(app.staticTexts["等待画面"].waitForNonExistence(timeout: 15))
        XCTAssertTrue(video.isHittable && video.frame.width > 100 && video.frame.height > 60)
        XCTAssertTrue(app.buttons["remote.quality"].exists)
        video.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        // Leave the double-tap recognition interval before changing tools.
        // The change deliberately cancels gestures still pending on the old surface.
        Thread.sleep(forTimeInterval: 0.5)
        try send(marker)
        try tap("remote.mode.pointer")
        try require(pad)
        let center = pad.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        center.press(forDuration: 0.05, thenDragTo: center.withOffset(CGVector(dx: 0, dy: 24)))
        pad.tap()
        Thread.sleep(forTimeInterval: 0.5)
        try send("TEST")
        phase("markers-sent")
        // Only the independently checked TextEdit document establishes delivery.
    }

    private func send(_ text: String) throws {
        try tap("remote.mode.keyboard")
        try tap("切换大小写")
        for letter in text { try tap(String(letter)) }
        try tap("切换大小写")
    }

    private func verifyQuality() throws {
        let quality = app.buttons["remote.quality"]
        try require(quality)
        let original = quality.label.contains("720") ? "720p" : "1080p"
        for label in [original == "1080p" ? "720p" : "1080p", original] {
            try activate(quality)
            let option = app.buttons.matching(NSPredicate(format: "label == %@ AND identifier != %@", label, "remote.quality")).firstMatch
            try activate(option)
            XCTAssertTrue(quality.wait(for: \.label, toEqual: label, timeout: 8))
            phase("selected-\(label)")
        }
    }

    private func scan() throws {
        try tap("扫码配对")
        phase("scanner")
        try require(app.otherElements["remote.video"], within: 180)
        try view()
    }

    private func remember() throws {
        let result = app.descendants(matching: .any).matching(identifier: "remote.pairResult").firstMatch
        try require(result, within: 35)
        XCTAssertTrue(result.label.contains("已保存这台 Mac"))
        try tap("完成")
        phase("pairing-confirmed")
        try tap("断开连接")
        try require(app.buttons["remote.saved"].firstMatch)
    }

    // Leave pairing, display selection and local consent to the attended session.
    func testCurrentSessionLayout() throws {
        let video = app.otherElements["remote.video"]
        if !video.exists && app.buttons["remote.saved"].firstMatch.exists {
            try authenticate()
        } else { try view() }
        try require(app.otherElements["remote.pad"], within: 120)
        phase("desktop-control")
        XCTAssertTrue(app.staticTexts["等待画面"].waitForNonExistence(timeout: 45))
        try tap("remote.mode.board")
        let pins = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND enabled == YES", "remote.binding."))
        try require(pins.firstMatch)
        phase("board-populated")
        try tap("remote.mode.pointer")
        try tap("纯触控板")
        try require(app.buttons["返回画面"])
        let pad = app.otherElements["remote.pad"]
        XCTAssertGreaterThan(pad.frame.width, pad.frame.height)
        XCTAssertFalse(video.exists)
        phase("landscape")
        try tap("返回画面")
        try require(video)
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 2)
        app.activate()
        try require(pad, within: 20)
        try require(video)
        XCTAssertTrue(app.staticTexts["等待画面"].waitForNonExistence(timeout: 15))
        phase("resumed")
        try inspectSearch()
    }

    private func inspectSearch() throws {
        let video = app.otherElements["remote.video"]
        try tap("remote.mode.search")
        try require(app.buttons["组合键"])
        try require(app.buttons["退出搜索"], within: 12)
        phase("search-keyboard")
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        for _ in 0..<12 {
            if let size = video.value as? String {
                let pixels = size.split(separator: "×").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
                if pixels.count == 2 && pixels[1] > 1080 {
                    phase("detail-\(pixels[0])x\(pixels[1])")
                    break
                }
            }
            Thread.sleep(forTimeInterval: 0.5)
        }
    }

    func testSearchAndKeyboard() throws {
        if !app.otherElements["remote.video"].exists && app.buttons["remote.saved"].firstMatch.exists {
            try authenticate()
        } else { try view() }
        try require(app.otherElements["remote.pad"], within: 60)
        XCTAssertTrue(app.staticTexts["等待画面"].waitForNonExistence(timeout: 30))
        try inspectSearch()
    }

    func testScanAndOperate() throws {
        try scan()
        try operate("OBLIVE", automatic: false)
        try tap("断开连接")
    }

    func testScanAndRemember() throws {
        try scan()
        try remember()
    }

    func testTrustedMacAndOperate() throws {
        try authenticate()
        try operate("OBRETURN", automatic: true)
        try tap("断开连接")
        try require(app.buttons["remote.saved"].firstMatch)
    }

    func testTrustedMacQuality() throws {
        try authenticate()
        try verifyQuality()
        try tap("断开连接")
        try require(app.buttons["remote.saved"].firstMatch)
    }

    private func authenticate() throws {
        let peers = app.buttons.matching(identifier: "remote.saved")
        try require(peers.firstMatch)
        XCTAssertEqual(peers.count, 1)
        phase("device-authentication")
        try activate(peers.firstMatch)
        // Retry only a Bonjour miss, never an authentication failure or cancellation.
        if app.staticTexts["没有找到已配对的 Mac，请确认它正在同网待命。"].waitForExistence(timeout: 4) {
            phase("discovery-retry")
            try tap("重新查找")
            XCTAssertEqual(peers.count, 1)
            try activate(peers.firstMatch)
        }
        try view()
    }
}
#endif
