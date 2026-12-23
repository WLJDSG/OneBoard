import XCTest
import AppKit
import KeyboardShortcuts
@testable import OneBoardKit

@MainActor
final class QuickLaunchMigrationTests: XCTestCase {
    nonisolated func testSystemApplicationsSupplementVisibleRootsWithoutDuplicates() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? fm.removeItem(at: base) }
        for path in ["primary/Notes.app", "primary/.hidden.app", "system/Notes.app", "system/Safari.app",
                     "alternate/Safari.app", "alternate/Other.txt"] {
            try fm.createDirectory(at: base.appendingPathComponent(path), withIntermediateDirectories: true)
        }
        let apps = try QuickLaunchApplicationCatalog.applications(
            roots: [base.appendingPathComponent("primary")],
            supplementalRoots: [base.appendingPathComponent("missing"), base.appendingPathComponent("system"),
                                base.appendingPathComponent("alternate")]
        )
        // 临时目录前缀可能分别表示成 /private/var 和 /var，比较同一夹具内的相对路径。
        XCTAssertEqual(apps.map { $0.pathComponents.suffix(3).joined(separator: "/") },
                       ["primary/Notes.app", "system/Safari.app"].map { base.lastPathComponent + "/" + $0 })
    }

    func testBindingSearchPreservesLocalizedNamesInitialsAndOrder() {
        let entries = [
            QuickLaunchSearchEntry(1, name: "FileTransferBridge", alternate: "剪贴板"),
            QuickLaunchSearchEntry(2, name: "Notes", alternate: "便签"),
            QuickLaunchSearchEntry(3, name: "FileTransferBridge", alternate: "FileTransferBridge")
        ]
        func results(_ query: String) -> [Int] {
            QuickLaunchSearchQuery(query).results(in: entries)
        }
        XCTAssertEqual(results("   \n"), [1, 2, 3])
        XCTAssertEqual(results(" transfer "), [1, 3])
        XCTAssertEqual(results(" F T b "), [1, 3])
        XCTAssertEqual(results("JTB"), [1])
        XCTAssertEqual(results("贴板"), [1])
        XCTAssertEqual(results("b j"), [], "首字母不能跨原始名称和本地化名称匹配")
    }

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
        var reads = 0
        func load() -> [String: QuickLaunchBinding] {
            reads += 1
            return ["A": QuickLaunchBinding(kind: "tool", target: "screenshot")]
        }
        let typing = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "a", charactersIgnoringModifiers: "a", isARepeat: false, keyCode: 0))
        XCTAssertNotNil(QuickLaunchBindings.handleSecureInputEvent(typing, in: window, bindings: load()) { _ in XCTFail() })
        XCTAssertEqual(reads, 0)
        var invoked: [String] = []
        let result = QuickLaunchBindings.handleSecureInputEvent(event, in: window, bindings: load()) { invoked.append($0.target) }
        XCTAssertEqual(reads, 1)
        XCTAssertNil(result)
        XCTAssertEqual(invoked, ["screenshot"])
        XCTAssertEqual(field.stringValue, "test-key")
        XCTAssertNil(field.currentEditor())
        XCTAssertNotNil(QuickLaunchBindings.handleSecureInputEvent(event, in: window, bindings: load()) { _ in XCTFail() })
        XCTAssertEqual(reads, 1)
        XCTAssertTrue(window.makeFirstResponder(field))
        let click = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: CGPoint(x: 290, y: 120), modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        XCTAssertNotNil(QuickLaunchBindings.handleSecureInputEvent(click, in: window, bindings: load()) { _ in XCTFail("空白点击不能触发快捷键") })
        XCTAssertEqual(reads, 1)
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
        for target in ["clipboard", "screenshot", "translate", "gateway"] {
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

    func testMenuImagesShareHeight() {
        XCTAssertEqual(MenuBarManager.menuSymbol("calendar")?.size.height, 18)
        XCTAssertEqual(MenuBarManager.networkImage(upload: 1048576, download: 1024).size.height, 18)
    }

    func testLegacyNamesIncludeShowFileShelfAndUnboundKeysReturnNil() throws {
        XCTAssertTrue(QuickLaunchBindings.legacyNames.contains(.showFileShelf))
        for legacy in [
            .showClipboard,
            .captureScreenshot,
            .translateSelectedText,
            .showFileShelf,
            .showGatewaySwitcher,
            .toggleTodoPanel,
            .addSelectedTextToTodo,
        ] as [KeyboardShortcuts.Name] {
            XCTAssertTrue(QuickLaunchBindings.legacyNames.contains(legacy))
        }

        let bound = ["V": QuickLaunchBinding(kind: "tool", target: "clipboard", title: "剪贴板")]
        let unboundEvent = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: .option,
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: "≈",
            charactersIgnoringModifiers: "x",
            isARepeat: false,
            keyCode: 7
        ))
        XCTAssertNil(QuickLaunchBindings.localBinding(for: unboundEvent, bindings: bound))
    }
}
