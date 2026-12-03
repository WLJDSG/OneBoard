import AppKit
import Carbon.HIToolbox
import XCTest
@testable import OneBoardKit

@MainActor
final class QuickLaunchModifierAndSecureInputTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suiteName = "com.oneboard.tests.modifier.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        suiteName = nil
        super.tearDown()
    }

    func testModifierPresetDefaultsToOptionAndMapsCarbonMasks() {
        XCTAssertEqual(QuickLaunchModifierPreset.current(defaults: defaults), .option)
        XCTAssertEqual(QuickLaunchModifierPreset.option.carbonModifiers, UInt32(optionKey))
        XCTAssertEqual(QuickLaunchModifierPreset.controlOption.carbonModifiers, UInt32(controlKey | optionKey))
        XCTAssertEqual(QuickLaunchModifierPreset.optionShift.carbonModifiers, UInt32(optionKey | shiftKey))
        XCTAssertEqual(QuickLaunchModifierPreset.commandOption.carbonModifiers, UInt32(cmdKey | optionKey))
    }

    func testSwitchingModifierPresetPreservesBindingsAndUpdatesShortcutLabel() throws {
        let bindings = ["A": QuickLaunchBinding(kind: "tool", target: "screenshot", title: "截图")]
        defaults.set(try JSONEncoder().encode(bindings), forKey: QuickLaunchBindings.storageKey)

        XCTAssertEqual(QuickLaunchBindings.shortcutLabel(forTool: "screenshot", defaults: defaults), "⌥A")

        QuickLaunchModifierPreset.setCurrent(.controlOption, defaults: defaults)
        XCTAssertEqual(QuickLaunchModifierPreset.current(defaults: defaults), .controlOption)
        XCTAssertEqual(QuickLaunchBindings.shortcutLabel(forTool: "screenshot", defaults: defaults), "⌃⌥A")
        XCTAssertEqual(QuickLaunchBindings.load(defaults: defaults)["A"]?.target, "screenshot")
    }

    func testLocalBindingRespectsActiveModifierPreset() {
        let bindings = ["V": QuickLaunchBinding(kind: "tool", target: "clipboard", title: "剪贴板")]
        let vKeyCode = UInt16(QuickLaunchBindings.keys[QuickLaunchBindings.allKeyIDs.firstIndex(of: "V")!].rawValue)

        let optionEvent = NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [.option],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: "v",
            charactersIgnoringModifiers: "v",
            isARepeat: false,
            keyCode: vKeyCode
        )!
        let ctrlOptEvent = NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [.control, .option],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: "v",
            charactersIgnoringModifiers: "v",
            isARepeat: false,
            keyCode: vKeyCode
        )!

        XCTAssertEqual(QuickLaunchBindings.localBinding(for: optionEvent, bindings: bindings, preset: .option)?.target, "clipboard")
        XCTAssertNil(QuickLaunchBindings.localBinding(for: optionEvent, bindings: bindings, preset: .controlOption))
        XCTAssertEqual(QuickLaunchBindings.localBinding(for: ctrlOptEvent, bindings: bindings, preset: .controlOption)?.target, "clipboard")
    }

    func testConfigurationSnapshotIncludesModifierPresetAndLegacyDefaultsToOption() throws {
        XCTAssertTrue(ConfigurationSnapshotCodec.standardKeys.contains(QuickLaunchModifierPreset.storageKey))

        QuickLaunchModifierPreset.setCurrent(.optionShift, defaults: defaults)
        let encoded = try ConfigurationSnapshotCodec.encodeDefaults(defaults, keys: ConfigurationSnapshotCodec.standardKeys)

        let restoredSuite = "com.oneboard.tests.modifier.restore.\(UUID().uuidString)"
        let restoredDefaults = UserDefaults(suiteName: restoredSuite)!
        defer { restoredDefaults.removePersistentDomain(forName: restoredSuite) }

        try ConfigurationSnapshotCodec.applyDefaults(encoded, to: restoredDefaults, keys: ConfigurationSnapshotCodec.standardKeys)
        XCTAssertEqual(QuickLaunchModifierPreset.current(defaults: restoredDefaults), .optionShift)
    }

    func testSecureInputStateFormatting() {
        let named = SecureInputState(isLocked: true, ownerPID: 123, ownerAppName: "Google Chrome")
        XCTAssertTrue(named.bannerTitle.contains("Google Chrome"))
        XCTAssertTrue(named.compactSubtitle.contains("Google Chrome"))

        let fallback = SecureInputState(isLocked: true, ownerPID: nil, ownerAppName: nil)
        XCTAssertFalse(fallback.bannerTitle.isEmpty)
        XCTAssertFalse(fallback.compactSubtitle.isEmpty)
    }
}
