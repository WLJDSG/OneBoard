import AppKit
import Carbon.HIToolbox
import XCTest
import OneBoardCore
@testable import OneBoardKit

final class OptionHoldBindingsTests: XCTestCase {
    @MainActor
    func testHotKeyProbeRejectsOccupiedCombinationAndReleasesItsOwnReservation() throws {
        let preset = QuickLaunchModifierPreset.controlOption
        let code = UInt32(kVK_ANSI_Z)
        let modifiers = preset.carbonModifiers
        var ref: EventHotKeyRef?
        let result = RegisterEventHotKey(code, modifiers, EventHotKeyID(signature: 0x4F425453, id: 9),
                                         GetApplicationEventTarget(), UInt32(kEventHotKeyExclusive), &ref)
        guard result == noErr, let ref else { throw XCTSkip("Control-Option-Z unavailable") }
        XCTAssertEqual(QuickLaunchBindings.probeRegistration(code: code, modifiers: modifiers), OSStatus(eventHotKeyExistsErr))
        XCTAssertNotNil(QuickLaunchBindings.registrationIssue(for: "Z", preset: preset))
        XCTAssertEqual(UnregisterEventHotKey(ref), noErr)
        for _ in 0..<2 {
            XCTAssertEqual(QuickLaunchBindings.probeRegistration(code: code, modifiers: modifiers), noErr)
        }
        XCTAssertNotNil(QuickLaunchBindings.registrationIssue(for: "unknown", preset: preset))
    }

    @MainActor
    func testShortcutCoverageForOfficialTools() throws {
        let ids = QuickLaunchBindings.tools.map { $0.0 }
        let visible = Set(ids).subtracting(QuickLaunchBindings.hiddenAliasIDs)
        let grouped = QuickLaunchBindings.toolCategories.flatMap { $0.ids }
        XCTAssertEqual(Set(ids).count, ids.count)
        XCTAssertEqual(grouped.count, Set(grouped).count)
        XCTAssertEqual(Set(grouped), visible)
        XCTAssertTrue(visible.isDisjoint(with: ["shelf", "fileStaging", "clipboardTemplates"]))
        XCTAssertTrue(visible.contains("lanDrop"))
        for id in ids { XCTAssertNotNil(QuickLaunchBindings.pluginID(forTool: id), id) }

        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let plugins = root.appendingPathComponent("Plugins")
        let launcher = try String(contentsOf: plugins.appendingPathComponent(
            "com.oneboard.plugin.launcher/Sources/LauncherPluginSupport.swift"), encoding: .utf8)
        let start = try XCTUnwrap(launcher.range(of: "static let tools:"))
        let catalog = try XCTUnwrap(launcher[start.upperBound...].components(separatedBy: "\n    ]").first)
        let searchIDs = Set(catalog.matches(of: #/\("([^"]+)",/#).map { String($0.1) })
        XCTAssertTrue(searchIDs.contains("appManager"))
        XCTAssertTrue(searchIDs.subtracting(QuickLaunchBindings.hiddenAliasIDs).isSubset(of: visible),
                      "快捷搜索工具缺少快捷键入口 \(searchIDs.subtracting(visible))")
        // Finder supplies the contextual new-file submenu, not a standalone global command.
        XCTAssertEqual(PanelTool.newFile.info.plugin, OneBoardPluginID.finderEnhancements)
        let registered = Set(ids.compactMap { QuickLaunchBindings.pluginID(forTool: $0) } + [PanelTool.newFile.info.plugin])
        // 仅提供持续生效的系统行为或主题编辑，没有独立的工具动作。
        let settingsOnly: Set<String> = ["com.oneboard.plugin.mouse-scrolling", "com.oneboard.plugin.theme-studio"]
        let official = try FileManager.default.contentsOfDirectory(at: plugins, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("com.oneboard.plugin.") &&
                FileManager.default.fileExists(atPath: $0.appendingPathComponent("manifest.json").path) }
        for plugin in official where !settingsOnly.contains(plugin.lastPathComponent) {
            XCTAssertTrue(registered.contains(plugin.lastPathComponent), "请检查新增插件的快捷键入口 \(plugin.lastPathComponent)")
        }
        for tool in QuickLaunchBindings.resolveFeatures([]) {
            let folder = plugins.appendingPathComponent(tool.plugin)
            switch tool.destination {
            case .command:
                XCTFail("旧版原生入口不能调用脚本命令")
            case .settings(let page):
                // 设置页也可以来自独立分发的插件，源码随仓库提供时校验清单。
                guard FileManager.default.fileExists(atPath: folder.path) else { continue }
                let data = try Data(contentsOf: folder.appendingPathComponent("manifest.json"))
                let manifest = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
                let pages = try XCTUnwrap(manifest["settingsPages"] as? [[String: Any]])
                XCTAssertTrue(pages.contains { $0["id"] as? String == page }, tool.id)
            case .action(let action):
                let entries = try FileManager.default.contentsOfDirectory(at: folder.appendingPathComponent("Sources"),
                    includingPropertiesForKeys: nil).filter { $0.lastPathComponent.hasSuffix("PluginEntry.swift") }
                let implemented = try entries.contains { entry in
                    try String(contentsOf: entry, encoding: .utf8).contains("\"" + action + "\"")
                }
                XCTAssertTrue(implemented, "插件未提供快捷键动作 \(tool.id) / \(action)")
            }
        }
        let manager = try XCTUnwrap(QuickLaunchBindings.pluginTools.first { $0.id == "appManager" })
        XCTAssertEqual(manager.plugin, OneBoardPluginID.appUninstaller)
        guard case .action("openApplicationManager") = manager.destination else {
            return XCTFail("应用管理应打开独立窗口")
        }
    }

    @MainActor
    func testOnlyOrdinaryKeysAndAuxiliaryButtonsDeferInput() {
        XCTAssertEqual(BindingsHoldKey("physicalKeyCode:50").tapTarget, .keyboard(50))
        XCTAssertEqual(BindingsHoldKey("A").tapTarget, .keyboard(0))
        XCTAssertEqual(BindingsHoldKey("mouse:2").tapTarget, .mouse(2))
        XCTAssertEqual(BindingsHoldKey("mouse:3").tapTarget, .mouse(3))
        for key in ["⌥", "mouse:0", "mouse:1", "physicalKeyCode:58", "physicalKeyCode:63", "physicalKeyCode:57"] {
            XCTAssertNil(BindingsHoldKey(key).tapTarget)
        }
    }

    @MainActor
    func testShortPressReplaysOnceAndLongPressConsumesRepeats() throws {
        let filter = HoldKeyTap(target: .keyboard(50))
        let down = try XCTUnwrap(CGEvent(keyboardEventSource: nil, virtualKey: 50, keyDown: true))
        let up = try XCTUnwrap(CGEvent(keyboardEventSource: nil, virtualKey: 50, keyDown: false))
        down.flags = []
        let repeated = try XCTUnwrap(down.copy())
        repeated.setIntegerValueField(.keyboardEventAutorepeat, value: 1)
        var replayed: [Int64] = []
        func send(_ event: CGEvent, _ time: TimeInterval) -> Bool {
            filter.handle(event.type, event, now: time) {
                replayed.append($0.getIntegerValueField(.keyboardEventKeycode))
            }
        }
        XCTAssertFalse(send(down, 0))
        XCTAssertFalse(send(repeated, 0.6))
        XCTAssertTrue(replayed.isEmpty)
        XCTAssertTrue(send(up, 0.99))
        XCTAssertEqual(replayed, [50])
        XCTAssertFalse(send(down, 2))
        XCTAssertFalse(send(repeated, 2.6))
        XCTAssertFalse(send(repeated, 3))
        XCTAssertFalse(send(up, 3.1))
        XCTAssertEqual(replayed, [50])
        XCTAssertNil(filter.startedAt)
    }

    @MainActor
    func testTypingOrderAndBypass() throws {
        let filter = HoldKeyTap(target: .keyboard(50))
        let down = try XCTUnwrap(CGEvent(keyboardEventSource: nil, virtualKey: 50, keyDown: true))
        let other = try XCTUnwrap(CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: true))
        down.flags = .maskShift
        XCTAssertTrue(filter.handle(.keyDown, down, now: 0) { _ in XCTFail() })
        down.flags = []
        filter.recording = true
        XCTAssertTrue(filter.handle(.keyDown, down, now: 1) { _ in XCTFail() })
        filter.recording = false
        XCTAssertTrue(filter.handle(.keyDown, other, now: 2) { _ in XCTFail() })
        XCTAssertFalse(filter.handle(.keyDown, down, now: 3) { _ in XCTFail() })
        var replayed = false
        XCTAssertTrue(filter.handle(.keyDown, other, now: 3.05) { _ in replayed = true })
        XCTAssertTrue(replayed)
        XCTAssertNil(filter.startedAt)
    }

    @MainActor
    func testMouseShortClickAndLongHoldIsolation() throws {
        for button in [2, 3, 4, 31] {
            let filter = HoldKeyTap(target: .mouse(button))
            var delivered: [CGEventType] = []
            func send(_ type: CGEventType, _ time: TimeInterval, number: Int, flags: CGEventFlags = []) throws {
                let event = try XCTUnwrap(CGEvent(mouseEventSource: nil, mouseType: type,
                    mouseCursorPosition: CGPoint(x: 42, y: 36), mouseButton: .center))
                event.setIntegerValueField(.mouseEventButtonNumber, value: Int64(number))
                event.flags = flags
                let pass = filter.handle(type, event, now: time) { saved in
                    XCTAssertEqual(saved.getIntegerValueField(.mouseEventButtonNumber), Int64(button))
                    XCTAssertEqual(saved.location, CGPoint(x: 42, y: 36))
                    delivered.append(saved.type)
                }
                if pass { delivered.append(type) }
            }
            try send(.otherMouseDown, 0, number: button)
            XCTAssertTrue(delivered.isEmpty)
            try send(.otherMouseUp, 0.99, number: button)
            XCTAssertEqual(delivered, [.otherMouseDown, .otherMouseUp])
            delivered.removeAll()
            try send(.otherMouseDown, 2, number: button)
            try send(.otherMouseDragged, 2.2, number: button)
            try send(.otherMouseDown, 2.4, number: button == 2 ? 3 : 2)
            try send(.otherMouseUp, 2.5, number: button == 2 ? 3 : 2)
            XCTAssertEqual(filter.startedAt, 2)
            XCTAssertEqual(delivered, [.otherMouseDown, .otherMouseUp])
            delivered.removeAll()
            try send(.otherMouseUp, 3, number: button)
            XCTAssertTrue(delivered.isEmpty)
            XCTAssertNil(filter.startedAt)
            try send(.otherMouseDown, 4, number: button, flags: .maskShift)
            try send(.otherMouseUp, 5.2, number: button)
            filter.recording = true
            try send(.otherMouseDown, 6, number: button)
            try send(.otherMouseUp, 7.5, number: button)
            XCTAssertEqual(delivered, [.otherMouseDown, .otherMouseUp, .otherMouseDown, .otherMouseUp])
        }
    }

    @MainActor
    func testPhysicalModifierLabels() {
        for (left, right, symbol) in [(55, 54, "⌘"), (56, 60, "⇧"), (58, 61, "⌥"), (59, 62, "⌃")] {
            XCTAssertEqual(PhysicalHoldKey(UInt16(left))?.label, L10n.format("左 %@", symbol))
            XCTAssertEqual(PhysicalHoldKey(UInt16(right))?.label, L10n.format("右 %@", symbol))
        }
        XCTAssertEqual(PhysicalHoldKey(37)?.label, "L")
        XCTAssertEqual(PhysicalHoldKey(15)?.label, "R")
    }

    @MainActor
    func testDragRestoresOriginalPressAndNeverRestartsHold() throws {
        for button in [2, 3, 4] {
            let filter = HoldKeyTap(target: .mouse(button))
            let origin = CGPoint(x: -100, y: 75)
            var delivered: [CGEventType] = []
            func send(_ type: CGEventType, _ time: TimeInterval, _ dx: CGFloat, _ dy: CGFloat) throws {
                let event = try XCTUnwrap(CGEvent(mouseEventSource: nil, mouseType: type,
                    mouseCursorPosition: CGPoint(x: origin.x + dx, y: origin.y + dy), mouseButton: .center))
                event.setIntegerValueField(.mouseEventButtonNumber, value: Int64(button))
                event.flags = []
                if filter.handle(type, event, now: time, replay: { saved in
                    XCTAssertEqual(saved.location, origin)
                    XCTAssertEqual(saved.getIntegerValueField(.mouseEventButtonNumber), Int64(button))
                    delivered.append(saved.type)
                }) { delivered.append(type) }
            }
            try send(.otherMouseDown, 0, 0, 0)
            try send(.otherMouseDragged, 0.2, 3, 4)
            XCTAssertTrue(delivered.isEmpty)
            XCTAssertEqual(filter.startedAt, 0)
            try send(.otherMouseDragged, 0.3, 4, 4)
            XCTAssertEqual(delivered, [.otherMouseDown, .otherMouseDragged])
            XCTAssertNil(filter.startedAt)
            try send(.otherMouseDragged, 1.2, 0, 0)
            try send(.otherMouseUp, 1.4, 0, 0)
            XCTAssertEqual(delivered, [.otherMouseDown, .otherMouseDragged, .otherMouseDragged, .otherMouseUp])
            delivered.removeAll()
            try send(.otherMouseDown, 2, 0, 0)
            try send(.otherMouseDragged, 2.3, -5, 0)
            try send(.otherMouseDragged, 3.2, 20, 20)
            try send(.otherMouseUp, 3.4, 20, 20)
            XCTAssertTrue(delivered.isEmpty)
        }
    }

    @MainActor
    func testMousePanelStaysAfterReleaseUntilDismissed() throws {
        for key in ["mouse:2", "mouse:3", "mouse:4"] {
            let controller = OptionHoldBindingsPanel()
            controller.setTrigger(key)
            controller.update(modifiers: [], keyDown: true, now: 0)
            controller.update(modifiers: [], keyDown: false, now: 0.8)
            XCTAssertNil(controller.panel)
            controller.update(modifiers: [], keyDown: true, now: 1)
            controller.update(modifiers: [], keyDown: true, now: 2)
            let panel = try XCTUnwrap(controller.panel)
            controller.update(modifiers: [], keyDown: false, now: 2.1)
            XCTAssertFalse(controller.mousePressed)
            XCTAssertTrue(panel.isVisible)
            controller.update(modifiers: .option, keyDown: false, now: 3)
            XCTAssertTrue(panel === controller.panel)
            controller.shortcutTriggered()
            XCTAssertNil(controller.panel)
            controller.update(modifiers: [], keyDown: false, now: 4)
            XCTAssertNil(controller.panel)
        }
    }

    @MainActor
    func testMouseFeedbackBeforeThreshold() {
        let panel = OptionHoldBindingsPanel()
        panel.setTrigger("mouse:3")
        panel.update(modifiers: [], keyDown: true, now: 0)
        XCTAssertTrue(panel.mousePressed)
        XCTAssertNil(panel.panel)
        panel.update(modifiers: [], keyDown: false, now: 0.1)
        XCTAssertFalse(panel.mousePressed)
        panel.setTrigger("A")
        panel.update(modifiers: [], keyDown: true, now: 1)
        XCTAssertFalse(panel.mousePressed)
    }

    @MainActor
    func testRecorderKeyboardMapping() {
        for (index, key) in QuickLaunchBindings.keys.enumerated() {
            let legacy = QuickLaunchBindings.allKeyIDs[index]
            XCTAssertEqual(BindingsHoldKey(legacy).keyCode, UInt16(key.rawValue))
            XCTAssertEqual(PhysicalHoldKey(UInt16(key.rawValue))?.label, legacy)
        }
        for code in UInt16(0)...127 where code != 53 {
            let id = PhysicalHoldKey(code)?.id ?? ""
            XCTAssertEqual(BindingsHoldKey(id).keyCode, code)
        }
        XCTAssertNil(PhysicalHoldKey(53))
        XCTAssertNil(PhysicalHoldKey(id: "physicalKeyCode:53"))
        XCTAssertNotEqual(PhysicalHoldKey(18)?.id, PhysicalHoldKey(83)?.id)
        XCTAssertEqual(PhysicalHoldKey(50)?.label, "· / `")
    }

    @MainActor
    func testPhysicalRecordingIgnoresInputCharacters() throws {
        for text in ["·", "`", "~"] {
            let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                timestamp: 0, windowNumber: 0, context: nil, characters: text,
                charactersIgnoringModifiers: text, isARepeat: false, keyCode: 50))
            XCTAssertEqual(BindingsHoldKey.recordedID(event), "physicalKeyCode:50")
        }
    }

    @MainActor
    func testPhysicalOptionRequiresCorrectSideAndNoOtherModifiers() {
        let controller = OptionHoldBindingsPanel()
        controller.setTrigger("physicalKeyCode:61")
        controller.update(modifiers: .option, keyDown: false, now: 0)
        controller.update(modifiers: .option, keyDown: true, now: 2)
        XCTAssertNil(controller.panel)
        controller.update(modifiers: .option, keyDown: true, now: 3)
        XCTAssertNotNil(controller.panel)
        controller.update(modifiers: [.option, .command], keyDown: true, now: 4)
        XCTAssertNil(controller.panel)
    }

    @MainActor
    func testMouseHoldRecordingAndRelease() throws {
        for button in [0, 1, 32] {
            XCTAssertNil(BindingsHoldKey.mouseID(button))
            XCTAssertEqual(BindingsHoldKey("mouse:\(button)").flag, .option)
        }
        for button in [2, 3, 4, 31] {
            let event = try XCTUnwrap(CGEvent(mouseEventSource: nil, mouseType: .otherMouseDown,
                                              mouseCursorPosition: .zero, mouseButton: .center))
            event.setIntegerValueField(.mouseEventButtonNumber, value: Int64(button))
            let id = try XCTUnwrap(BindingsHoldKey.recordedID(try XCTUnwrap(NSEvent(cgEvent: event))))
            XCTAssertEqual(id, "mouse:\(button)")
            let key = BindingsHoldKey(id)
            var state = OptionHoldState()
            XCTAssertFalse(state.update(modifiers: [], target: key.flag, keyDown: key.mouseDown(in: 1 << button), now: 0))
            XCTAssertTrue(state.update(modifiers: [], target: key.flag, keyDown: key.mouseDown(in: 1 << button), now: 1))
            XCTAssertFalse(state.update(modifiers: [], target: key.flag, keyDown: key.mouseDown(in: 3), now: 2))
        }
    }

    @MainActor
    func testSingleKeyHoldAndRelease() {
        let controller = OptionHoldBindingsPanel()
        controller.setTrigger("A")
        XCTAssertEqual(BindingsHoldKey("A").keyCode, 0)
        XCTAssertEqual(BindingsHoldKey("unknown").flag, .option)
        controller.update(modifiers: .option, keyDown: true, now: 0)
        controller.update(modifiers: [], keyDown: true, now: 2)
        XCTAssertNil(controller.panel)
        controller.update(modifiers: [], now: 2.1)
        controller.update(modifiers: [], keyDown: true, now: 3)
        controller.update(modifiers: [], keyDown: true, now: 3.99)
        XCTAssertNil(controller.panel)
        controller.update(modifiers: [], keyDown: true, now: 4)
        XCTAssertTrue(controller.panel?.isVisible == true)
        controller.update(modifiers: [], now: 4.1)
        XCTAssertNil(controller.panel)
        controller.update(modifiers: [], keyDown: true, now: 5)
        controller.setTrigger("B")
        controller.update(modifiers: [], keyDown: true, now: 6.1)
        XCTAssertNil(controller.panel)
    }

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
