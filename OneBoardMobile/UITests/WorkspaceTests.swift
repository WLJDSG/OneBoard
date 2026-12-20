import UIKit
import XCTest

/// Keep the WebRTC send and receive tracks real while isolating the source from the user's display.
final class VideoQualityTests: RemoteUITestCase {
    override func setUp() async throws {
        app.launchEnvironment["ONEBOARD_TEST_HD"] = "1"
        try await super.setUp()
    }

    func testHDNegotiationWhileViewing() throws {
        try connect()
        XCTAssertTrue(app.staticTexts["等待画面"].disappears(within: 12))
        let menu = app.buttons["remote.quality"]
        for label in ["1080p", "720p", "1080p"] {
            menu.tap()
            app.buttons.matching(NSPredicate(format: "label == %@ AND identifier != %@", label, "remote.quality")).firstMatch.tap()
            Thread.sleep(forTimeInterval: 2)
            menu.tap()
            let pixels = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "当前画面")).firstMatch
            XCTAssertTrue(pixels.appears(within: 4))
            #if targetEnvironment(simulator)
            let fallback = label == "1080p" && pixels.label.hasSuffix("1280 × 720")
            #else
            let fallback = false
            #endif
            XCTAssertTrue(pixels.label.hasSuffix(label == "720p" || fallback ? "1280 × 720" : "1920 × 1080"))
            evidence("quality-" + label)
            app.buttons.matching(NSPredicate(format: "label == %@ AND identifier != %@", label, "remote.quality")).firstMatch.tap()
        }
    }
}

/// The synthetic Mac checks the received inputs independently of the controls shown here.
final class WorkspaceTests: RemoteUITestCase {
    func testBoardAndLockedChord() throws {
        try connectWithControl()
        let pad = try workspaceElement("remote.pad")
        let copy = try workspaceElement("复制")
        XCTAssertGreaterThan(pad.frame.width, app.frame.width * 0.88)
        XCTAssertLessThan(copy.frame.maxY, pad.frame.minY)
        evidence("pad-main")
        try pressButton("remote.mode.board")
        evidence("board")
        try pressButton("固定到快捷栏")
        try pressButton("remote.binding.V")
        try pressButton("完成")
        try pressButton("remote.mode.pointer")
        try pressButton("剪贴板")
        try pressButton("remote.mode.keyboard")
        try pressButton("组合键")
        try pressButton("⌥")
        try pressButton("⌃")
        try pressButton("1")
        XCTAssertTrue(app.buttons["⌥"].isSelected && app.buttons["⌃"].isSelected)
        evidence("locked-chord")
        try pressButton("组合键")
        XCTAssertFalse(app.buttons["⌥"].isSelected)
        try pressButton("remote.mode.search")
        XCTAssertTrue(app.buttons["组合键"].appears(within: 6))
        XCTAssertTrue(app.buttons["退出搜索"].appears(within: 5))
        let video = try workspaceElement("remote.video")
        XCTAssertGreaterThan(try XCTUnwrap(numbers(video)["zoom"]), 1.2)
        evidence("quick-search")
    }

    func testLandscapePadAndResume() throws {
        try connectWithControl()
        _ = try workspaceElement("remote.video")
        _ = try workspaceElement("remote.quality")
        XCTAssertEqual(app.buttons.matching(identifier: "断开连接").count, 1)
        evidence("desktop")
        try pressButton("纯触控板")
        let pad = try workspaceElement("remote.pad")
        let wide = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            MainActor.assumeIsolated { pad.frame.width > pad.frame.height }
        }, object: pad)
        XCTAssertEqual(XCTWaiter.wait(for: [wide], timeout: 6), .completed)
        XCTAssertFalse(app.otherElements["remote.video"].exists)
        evidence("landscape-pad")
        try pressButton("返回画面")
        _ = try workspaceElement("remote.video")
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 2)
        app.activate()
        _ = try workspaceElement("remote.pad")
        _ = try confirmedVideo()
    }

    func testVideoQualityWhenViewing() throws {
        try connect()
        _ = try confirmedVideo()
        for label in ["720p", "1080p"] {
            try pressButton("remote.quality")
            app.buttons.matching(NSPredicate(format: "label == %@ AND identifier != %@", label, "remote.quality")).firstMatch.tap()
            try pressButton("remote.quality")
            let size = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "640 × 360")).firstMatch
            XCTAssertTrue(size.appears(within: 4), "Small sources must not be enlarged.")
            evidence("quality-" + label)
            app.buttons.matching(NSPredicate(format: "label == %@ AND identifier != %@", label, "remote.quality")).firstMatch.tap()
        }
        try clicks(0)
    }

    @MainActor
    private func workspaceElement(_ id: String, file: StaticString = #filePath, line: UInt = #line) throws -> XCUIElement {
        let item = app.descendants(matching: .any).matching(identifier: id).firstMatch
        return try XCTUnwrap(item.appears(within: 5) ? item : nil, id, file: file, line: line)
    }

    @MainActor
    private func pressButton(_ name: String, file: StaticString = #filePath, line: UInt = #line) throws {
        let button = app.buttons[name]
        let target = try XCTUnwrap(button.appears(within: 5) ? button : nil, name, file: file, line: line)
        XCTAssertTrue(target.isEnabled, name, file: file, line: line)
        target.tap()
    }

    @MainActor
    private func drag(_ surface: XCUIElement, hold: TimeInterval) {
        let start = surface.coordinate(withNormalizedOffset: CGVector(dx: 0.36, dy: 0.5))
        let end = surface.coordinate(withNormalizedOffset: CGVector(dx: 0.66, dy: 0.5))
        start.press(forDuration: hold, thenDragTo: end)
    }

    private func settledVideo(landscape: Bool) throws -> XCUIElement {
        let item = try workspaceElement("remote.video")
        var previous = CGRect.null
        for _ in 0..<24 {
            let current = item.frame
            let window = app.windows.firstMatch.frame
            if (window.width > window.height) == landscape,
               current.width > 80, current.height > 80, window.contains(current),
               current == previous, item.isHittable { return item }
            previous = current
            Thread.sleep(forTimeInterval: 0.15)
        }
        throw NSError(domain: "RemoteUITests.unstableVideoLayout", code: 1)
    }

    @MainActor
    private func changingVideo(_ surface: XCUIElement) throws {
        // Ignore the outer letterbox, cursor and transient labels when comparing the synthetic feed.
        @MainActor func sample() throws -> Data {
            let image = try XCTUnwrap(surface.screenshot().image.cgImage)
            let width = CGFloat(image.width), height = CGFloat(image.height)
            let interior = CGRect(x: width * 0.25, y: height * 0.4, width: width * 0.5, height: height * 0.2)
            let cropped = try XCTUnwrap(image.cropping(to: interior.integral))
            return try XCTUnwrap(UIImage(cgImage: cropped).pngData())
        }
        let before = try sample()
        for _ in 0..<5 {
            if try sample() != before { return }
        }
        XCTFail("The synthetic display stopped changing after entering full screen.")
    }

    private func numbers(_ element: XCUIElement) throws -> [String: CGFloat] {
        let value = try XCTUnwrap(element.value as? String, element.identifier)
        var values: [String: CGFloat] = [:]
        for pair in value.split(separator: ",") {
            let parts = pair.split(separator: "=")
            guard parts.count == 2, let number = Double(parts[1]), number.isFinite else { continue }
            values[String(parts[0])] = CGFloat(number)
        }
        return values
    }

    @discardableResult
    private func clicks(_ count: Int, file: StaticString = #filePath, line: UInt = #line) throws -> [String: CGFloat] {
        let peer = try workspaceElement("remote.metrics")
        var metrics = try numbers(peer)
        for _ in 0..<12 {
            if metrics["up"] == CGFloat(count) { break }
            Thread.sleep(forTimeInterval: 0.1)
            metrics = try numbers(peer)
        }
        XCTAssertEqual(metrics["down"], CGFloat(count), "Peer \(metrics)", file: file, line: line)
        XCTAssertEqual(metrics["up"], CGFloat(count), "Peer \(metrics)", file: file, line: line)
        return metrics
    }

    private func hit(_ video: XCUIElement, x: CGFloat, y: CGFloat, count: Int) throws {
        let state = try numbers(video)
        let frame = video.frame
        let width = try XCTUnwrap(state["width"]), height = try XCTUnwrap(state["height"])
        let scale = min(frame.width / width, frame.height / height) * (try XCTUnwrap(state["zoom"]))
        let dx = (x - 0.5) * frame.width - (try XCTUnwrap(state["x"]))
        let dy = (y - 0.5) * frame.height - (try XCTUnwrap(state["y"]))
        video.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)).tap()
        let metrics = try clicks(count)
        XCTAssertEqual(try XCTUnwrap(metrics["lastX"]), 0.5 + dx / (width * scale), accuracy: 0.016)
        XCTAssertEqual(try XCTUnwrap(metrics["lastY"]), 0.5 + dy / (height * scale), accuracy: 0.016)
    }

    private func confirmedVideo() throws -> XCUIElement {
        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(app.staticTexts["等待画面"].disappears(within: 8))
        let video = try settledVideo(landscape: false)
        XCTAssertGreaterThan(try XCTUnwrap(numbers(video)["width"]), 0)
        XCTAssertFalse(app.buttons["指针"].exists || app.buttons["触屏"].exists)
        return video
    }

    func testTouchAndPadSharePointer() throws {
        try connectWithControl()
        let video = try confirmedVideo()
        let pad = try workspaceElement("remote.pad")
        XCTAssertGreaterThan(pad.frame.height, 30)
        evidence("portrait-control")
        video.twoFingerTap()
        pad.twoFingerTap()
        let firstRight = try clicks(0)
        XCTAssertEqual(firstRight["secondary"], 1)
        try hit(video, x: 0.32, y: 0.55, count: 1)
        pad.tap()
        let same = try clicks(2)
        drag(pad, hold: 0.05)
        pad.tap()
        let moved = try clicks(3)
        XCTAssertGreaterThan(try XCTUnwrap(moved["lastX"]), try XCTUnwrap(same["lastX"]) + 0.05)
        XCTAssertGreaterThan(try XCTUnwrap(moved["moves"]), 0)
        video.doubleTap()
        try clicks(5)
        drag(video, hold: 0.5)
        let dragged = try clicks(6)
        XCTAssertGreaterThan(try XCTUnwrap(dragged["moves"]), try XCTUnwrap(moved["moves"]))
        drag(pad, hold: 0.5)
        try clicks(7)
        pad.tap()
        try clicks(8)
        pad.twoFingerTap()
        Thread.sleep(forTimeInterval: 0.35)
        let received = try clicks(8)
        XCTAssertEqual(received["secondary"], 2)
    }

    #if targetEnvironment(simulator)
    func testHardwareWheel() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "iPad pointer input")
        try connectWithControl()
        let pad = try workspaceElement("remote.pad")
        // XCUI generates a pointer wheel event, distinct from two moving touchscreen fingers.
        let receiver = try workspaceElement("remote.metrics")
        for distance: CGFloat in [-70, 70] {
            let before = try XCTUnwrap(numbers(receiver)["scroll"])
            let cursor = pad.coordinate(withNormalizedOffset: CGVector(dx: distance > 0 ? 0.6 : 0.4, dy: 0.5))
            cursor.hover()
            let hovered = try numbers(pad)
            cursor.scroll(byDeltaX: 0, deltaY: distance)
            // The click count is already satisfied. Wait for this wheel message on the data channel.
            for _ in 0..<24 {
                if try XCTUnwrap(numbers(receiver)["scroll"]) > before { break }
                Thread.sleep(forTimeInterval: 0.12)
            }
            let result = try clicks(0)
            let delivered = try numbers(pad)
            XCTContext.runActivity(named: "Pointer \(hovered) delivery \(delivered) peer \(result)") { _ in }
            XCTAssertGreaterThan(try XCTUnwrap(result["scroll"]), before, "Hover \(hovered), wheel \(delivered)")
        }
    }
    #endif

    func testViewOnlyLocalZoomAndPan() throws {
        try connect()
        try pressButton("切回只看")
        let video = try confirmedVideo()
        video.pinch(withScale: 1.8, velocity: 2)
        XCTAssertGreaterThan(try XCTUnwrap(numbers(video)["zoom"]), 1.2)
        drag(video, hold: 0.04)
        XCTAssertGreaterThan(try XCTUnwrap(numbers(video)["x"]), 10)
        video.tap()
        video.doubleTap()
        drag(video, hold: 0.55)
        XCTAssertFalse(app.otherElements["remote.pad"].exists)
        let result = try clicks(0)
        XCTAssertEqual(result["moves"], 0)
        XCTAssertEqual(result["scroll"], 0)
        evidence("view-only-zoom")
    }

    func testPointerTouchZoomFullScreenAndRotation() throws {
        try connectWithControl()
        let video = try confirmedVideo()
        let pad = try workspaceElement("remote.pad")
        let initialHeight = video.frame.height
        video.pinch(withScale: 1.8, velocity: 2)
        XCTAssertGreaterThan(video.frame.height, initialHeight)
        let first = try XCTUnwrap(numbers(video)["zoom"])
        XCTAssertGreaterThan(first, 1.2)
        XCTAssertTrue(app.buttons["适应窗口"].appears(within: 3))
        drag(video, hold: 0.05)
        let pan = try XCTUnwrap(numbers(video)["x"])
        XCTAssertGreaterThan(pan, 10)
        video.pinch(withScale: 1.4, velocity: 2)
        let second = try XCTUnwrap(numbers(video)["zoom"])
        // XCUI's finger travel on large simulator screens may reach the cap on the first pinch.
        // A second physical spread must then preserve both the cap and the panned anchor.
        if first == 8 { XCTAssertEqual(second, 8) }
        else { XCTAssertGreaterThan(second, first) }
        XCTAssertLessThanOrEqual(second, 8)
        XCTAssertEqual(try XCTUnwrap(numbers(video)["x"]) / second, pan / first, accuracy: 5)
        try hit(video, x: 0.63, y: 0.46, count: 1)
        video.pinch(withScale: 0.55, velocity: -2)
        XCTAssertLessThan(try XCTUnwrap(numbers(video)["zoom"]), second)
        if app.buttons["适应窗口"].exists { try pressButton("适应窗口") }
        video.pinch(withScale: 1.7, velocity: 2)
        try pressButton("适应窗口")
        try pressButton("全屏")
        XCTAssertTrue(app.buttons["退出全屏"].appears(within: 4))
        XCTAssertTrue(pad.disappears(within: 3))
        let expanded = try settledVideo(landscape: false)
        XCTAssertGreaterThan(expanded.frame.height, initialHeight)
        expanded.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.08)).tap()
        try clicks(1)
        expanded.pinch(withScale: 1.6, velocity: 2)
        XCTAssertGreaterThan(try XCTUnwrap(numbers(expanded)["zoom"]), 1.15)
        try hit(expanded, x: 0.41, y: 0.54, count: 2)
        XCUIDevice.shared.orientation = .landscapeLeft
        let rotated = try settledVideo(landscape: true)
        XCTAssertGreaterThan(rotated.frame.width, rotated.frame.height)
        XCTAssertFalse(app.buttons["remote.mode.pointer"].exists)
        try changingVideo(rotated)
        evidence("landscape-full-screen")
        try pressButton("退出全屏")
        try pressButton("适应窗口")
        let tools = try workspaceElement("remote.pad")
        XCTAssertGreaterThan(tools.frame.midX, video.frame.midX)
        try pressButton("横屏工具靠左")
        XCTAssertLessThan(tools.frame.midX, video.frame.midX)
        evidence("landscape-tools-left")
        try pressButton("全屏")
        XCUIDevice.shared.orientation = .portrait
        _ = try settledVideo(landscape: false)
        try pressButton("退出全屏")
        XCTAssertTrue(pad.appears(within: 5))
        XCTAssertEqual(video.frame.height, initialHeight, accuracy: 2)
    }

    func testOffCenterPinch() throws {
        try connectWithControl()
        XCUIDevice.shared.orientation = .landscapeLeft
        let video = try settledVideo(landscape: true)
        // The side tools put the window's midpoint to one side of the video midpoint.
        let window = app.windows.firstMatch
        let delta = window.frame.midX - video.frame.midX
        XCTAssertGreaterThan(abs(delta), 40)
        XCTAssertTrue(video.frame.contains(CGPoint(x: window.frame.midX, y: window.frame.midY)))
        window.pinch(withScale: 1.45, velocity: 2)
        let state = try numbers(video)
        let zoom = try XCTUnwrap(state["zoom"])
        XCTAssertGreaterThan(zoom, 1.15)
        XCTAssertEqual(try XCTUnwrap(state["x"]), delta * (1 - zoom), accuracy: 8)
        try hit(video, x: 0.51, y: 0.49, count: 1)
    }

    @MainActor
    func testShortcutsSlidesTextAndComputerKeyboard() throws {
        try connectWithControl()
        try pressButton("复制")
        try pressButton("编辑快捷键")
        try pressButton("重做")
        try pressButton("完成")
        let shortcuts = try workspaceElement("remote.shortcuts")
        let redo = app.buttons["重做"]
        if !redo.exists || !redo.isHittable { shortcuts.swipeLeft() }
        try pressButton("重做")
        try pressButton("编辑快捷键")
        let reset = app.buttons["恢复默认"]
        for _ in 0..<3 where !reset.exists || !reset.isHittable { app.swipeUp() }
        try pressButton("恢复默认")
        try pressButton("完成")
        XCTAssertTrue(app.buttons["重做"].disappears(within: 3))
        XCTAssertTrue(app.buttons["复制"].exists)

        try pressButton("演示")
        try pressButton("上一页")
        try pressButton("下一页")
        try pressButton("结束放映（Esc）")
        try pressButton("remote.mode.keyboard")
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        for key in ["F1", "F12", "⇥", "↑", "↓", "↵"] { try pressButton(key) }
        try pressButton("切换大小写")
        try pressButton("A")
        try pressButton("切换大小写")
        try pressButton("⇧")
        try pressButton("C")
        XCTAssertTrue(app.buttons["c"].exists)
        try pressButton("⌘")
        XCTAssertFalse(app.buttons["q"].isEnabled)
        XCTAssertFalse(app.buttons["空格"].isEnabled)
        XCTAssertTrue(app.buttons["c"].isEnabled)
        evidence("computer-keyboard-command")
        try pressButton("c")
        XCTAssertTrue(app.buttons["q"].isEnabled)
        try pressButton("空格")
        try pressButton("⌫")
        try pressButton("remote.mode.pointer")
        XCTAssertTrue(app.otherElements["remote.pad"].exists)
    }

    func testRevokeStaysViewOnly() throws {
        try connectWithControl()
        for action in ["取消", "打开"] {
            XCTAssertTrue(app.otherElements["remote.pad"].exists)
            let open = try workspaceElement("打开应用")
            XCTAssertTrue(open.wait(for: \.isHittable, toEqual: true, timeout: 5))
            open.tap()
            let document = app.buttons["测试文稿"].firstMatch
            XCTAssertTrue(document.appears(within: 5))
            document.tap()
            let prompt = app.alerts["在 Mac 上打开应用？"]
            XCTAssertTrue(prompt.appears(within: 5))
            try tapDialog(prompt.buttons[action])
            XCTAssertTrue(prompt.disappears(within: 4))
        }
        XCTAssertTrue(app.staticTexts["已切回观看"].appears(within: 6))
        XCTAssertFalse(app.buttons["左键"].exists)
        let locked = try confirmedVideo()
        locked.tap()
        try clicks(0)
        try changingVideo(workspaceElement("remote.video"))
        XCTAssertFalse(app.buttons["请求控制"].exists)
        XCTAssertFalse(app.otherElements["remote.pad"].exists)
    }
}

#if targetEnvironment(simulator)
extension WorkspaceTests {
    /// The second app is the seeded Photos app on the dedicated iPad simulator.
    func testWindowSplitView() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "Split View requires iPadOS")
        XCUIDevice.shared.orientation = .portrait
        let screen = app.windows.firstMatch
        for _ in 0..<24 where screen.frame.width > screen.frame.height { Thread.sleep(forTimeInterval: 0.15) }
        let width = screen.frame.width
        Thread.sleep(forTimeInterval: 1)
        let board = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        func menuItem(_ labels: [String]) throws -> XCUIElement {
            let filter = NSPredicate(format: "label IN %@", labels)
            for _ in 0..<5 {
                for owner in [board, app] {
                    let element = owner.descendants(matching: .any).matching(filter).firstMatch
                    if element.exists, element.isHittable { return element }
                }
                Thread.sleep(forTimeInterval: 0.25)
            }
            evidence("Split-menu")
            throw NSError(domain: "RemoteUITests.missingMenu." + labels[0], code: 1)
        }
        func openMenu() {
            screen.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0))
                .withOffset(CGVector(dx: 0, dy: 12)).tap()
            Thread.sleep(forTimeInterval: 0.8)
        }
        func chooseMenu(_ names: [String]) throws {
            openMenu()
            if let item = try? menuItem(names) { item.tap(); return }
            openMenu()
            try menuItem(names).tap()
        }
        try chooseMenu(["Split View", "分屏浏览"])
        let photos = board.icons.matching(NSPredicate(format: "label IN %@", ["Photos", "照片"])).firstMatch
        Thread.sleep(forTimeInterval: 0.85)
        evidence("Split-picker")
        if photos.exists && photos.isHittable {
            photos.tap()
        } else {
            // iPadOS 18.2's split app picker draws the default Dock without publishing its icons.
            // Scope the fallback to the dedicated 11-inch simulator with that exact configuration.
            XCTAssertEqual(width, 834, accuracy: 1)
            XCTAssertEqual(UIDevice.current.systemVersion, "18.2")
            board.coordinate(withNormalizedOffset: CGVector(dx: 0.529, dy: 0.938)).tap()
        }
        Thread.sleep(forTimeInterval: 1)
        if screen.frame.minX < -50 {
            // SpringBoard sometimes exposes the destination only through the app switcher.
            XCUIApplication(bundleIdentifier: "com.apple.mobileslideshow").activate()
        }
        if screen.frame.minX >= 0, !field.isHittable {
            screen.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.75)).tap()
        }
        for _ in 0..<20 {
            if screen.frame.width > width * 0.28 && screen.frame.width < width * 0.80 && field.isHittable { break }
            Thread.sleep(forTimeInterval: 0.2)
        }
        evidence("Split-pairing")
        XCTAssertTrue(field.appears(within: 8))
        XCTAssertLessThan(screen.frame.width, width * 0.8)
        try connectWithControl()
        let video = try workspaceElement("remote.video")
        let pad = try workspaceElement("remote.pad")
        XCTAssertGreaterThan(pad.frame.minY, video.frame.maxY)
        video.pinch(withScale: 1.5, velocity: 2)
        try hit(video, x: 0.44, y: 0.5, count: 1)
        pad.tap()
        try clicks(2)
        evidence("Split-control")
        try pressButton("断开连接")
        XCTAssertTrue(field.appears(within: 5))
        try chooseMenu(["Full Screen", "Fullscreen", "全屏幕", "全屏"])
        for _ in 0..<24 where screen.frame.width < width - 2 { Thread.sleep(forTimeInterval: 0.15) }
        XCTAssertEqual(screen.frame.width, width, accuracy: 2)
        Thread.sleep(forTimeInterval: 1)
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 8))
    }
}
#endif
