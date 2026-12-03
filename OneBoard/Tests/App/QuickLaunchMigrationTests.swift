import XCTest
import AppKit
@testable import OneBoardKit

@MainActor
final class QuickLaunchMigrationTests: XCTestCase {
    func testSecureInputFallbackOnlyConsumesBoundOptionKeyCodes() throws {
        let binding = QuickLaunchBinding(kind: "tool", target: "screenshot", title: "截图")
        func event(_ flags: NSEvent.ModifierFlags, code: UInt16 = 0) throws -> NSEvent {
            try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                timestamp: 0, windowNumber: 0, context: nil, characters: "å", charactersIgnoringModifiers: "a",
                isARepeat: false, keyCode: code))
        }
        XCTAssertEqual(QuickLaunchBindings.localBinding(for: try event(.option), bindings: ["A": binding])?.target, "screenshot")
        XCTAssertNil(QuickLaunchBindings.localBinding(for: try event([.option, .command]), bindings: ["A": binding]))
        XCTAssertNil(QuickLaunchBindings.localBinding(for: try event([]), bindings: ["A": binding]))
        XCTAssertNil(QuickLaunchBindings.localBinding(for: try event(.option), bindings: [:]))

        XCTAssertEqual(QuickLaunchBindings.keys.count, QuickLaunchBindings.allKeyIDs.count)
        XCTAssertTrue((1...12).allSatisfy { QuickLaunchBindings.allKeyIDs.contains("F\($0)") })
        XCTAssertEqual(QuickLaunchBindings.localBinding(for: try event(.option, code: 122), bindings: ["F1": binding])?.target, "screenshot")
    }

    func testSecureFieldReleasesFocusAndRoutesScreenshotWithoutTypingOptionCharacter() throws {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: CGRect(x: 100, y: 100, width: 320, height: 160), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let field = NSSecureTextField(frame: CGRect(x: 20, y: 60, width: 200, height: 30))
        field.stringValue = "test-key"
        window.contentView?.addSubview(field)
        window.makeKeyAndOrderFront(nil)
        XCTAssertTrue(window.makeFirstResponder(field))
        let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .option,
            timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "å", charactersIgnoringModifiers: "a", isARepeat: false, keyCode: 0))
        var invoked: [String] = []
        let result = QuickLaunchBindings.handleSecureInputEvent(event, in: window,
            bindings: ["A": QuickLaunchBinding(kind: "tool", target: "screenshot")]) { invoked.append($0.target) }
        XCTAssertNil(result)
        XCTAssertEqual(invoked, ["screenshot"])
        XCTAssertEqual(field.stringValue, "test-key")
        XCTAssertNil(field.currentEditor())
        XCTAssertTrue(window.makeFirstResponder(field))
        let click = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: CGPoint(x: 290, y: 120), modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        XCTAssertNotNil(QuickLaunchBindings.handleSecureInputEvent(click, in: window, bindings: [:]) { _ in XCTFail("空白点击不能触发快捷键") })
        XCTAssertNil(field.currentEditor())
    }

    func testMigrationPreservesOccupiedSlotsAndIsIdempotent() throws {
        let suite = "QuickLaunchTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let existing = ["A": QuickLaunchBinding(kind: "app", target: "/Applications/Example.app", title: "Example"),
                        "-": QuickLaunchBinding(kind: "web", target: "https://example.com", title: "网页")]
        defaults.set(try JSONEncoder().encode(existing), forKey: QuickLaunchBindings.storageKey)
        QuickLaunchBindings.migrate(defaults: defaults)
        let migrated = QuickLaunchBindings.load(defaults: defaults)
        XCTAssertEqual(migrated["A"]?.target, existing["A"]?.target)
        XCTAssertTrue(migrated.values.contains { $0.target == "https://example.com" })
        XCTAssertNil(migrated["-"])
        for target in ["clipboard", "screenshot", "translate", "gateway", "todo", "addTodo"] {
            XCTAssertEqual(migrated.values.filter { $0.kind == "tool" && $0.target == target }.count, 1)
        }
        // 截图历史与录屏由启动阶段的独立迁移补齐，不归 migrate() 负责。
        QuickLaunchBindings.migrateScreenshotHistoryDefault(defaults: defaults)
        QuickLaunchBindings.migrateScreenRecordingDefault(defaults: defaults)
        let withDefaults = QuickLaunchBindings.load(defaults: defaults)
        XCTAssertEqual(withDefaults["H"]?.target, "screenshotHistory")
        XCTAssertEqual(withDefaults["R"]?.target, "screenRecording")
        XCTAssertEqual(withDefaults.values.filter { $0.kind == "tool" && $0.target == "screenshotHistory" }.count, 1)
        XCTAssertEqual(withDefaults.values.filter { $0.kind == "tool" && $0.target == "screenRecording" }.count, 1)
        let data = defaults.data(forKey: QuickLaunchBindings.storageKey)
        QuickLaunchBindings.migrate(defaults: defaults)
        XCTAssertEqual(defaults.data(forKey: QuickLaunchBindings.storageKey), data)
    }

    func testMenuImagesShareHeightAndUptimeIncludesDays() {
        XCTAssertEqual(MenuBarManager.menuSymbol("calendar")?.size.height, 18)
        XCTAssertEqual(MenuBarManager.networkImage(upload: 1048576, download: 1024).size.height, 18)
        XCTAssertEqual(MacStatusModel.uptimeText(23 * 3600), "23 小时")
        XCTAssertEqual(MacStatusModel.uptimeText(24 * 3600), "1 天 0 小时")
        XCTAssertEqual(MacStatusModel.uptimeText(49 * 3600), "2 天 1 小时")
    }
}
