import AppKit
import XCTest
@testable import OneBoardKit

@MainActor
final class WindowSessionCoordinatorTests: XCTestCase {
    private final class MockPersistentWindow: OneBoardManagedWindow {
        var mockVisible = false
        var mockMinimized = false
        var mockKey = false
        var orderFrontCount = 0
        var orderBackCount = 0
        var orderOutCount = 0
        var deminiaturizeCount = 0

        override var isVisible: Bool { mockVisible }
        override var isMiniaturized: Bool { mockMinimized }
        override var isKeyWindow: Bool { mockKey }

        override func makeKeyAndOrderFront(_ sender: Any?) {
            guard !suppressAutomaticKeyOrdering else { return }
            orderFrontCount += 1
            mockVisible = true
            mockKey = true
        }

        override func orderFront(_ sender: Any?) {
            guard !suppressAutomaticKeyOrdering else { return }
            orderFrontCount += 1
            mockVisible = true
        }

        override func orderBack(_ sender: Any?) {
            orderBackCount += 1
            mockKey = false
        }

        override func orderOut(_ sender: Any?) {
            orderOutCount += 1
            mockVisible = false
            mockKey = false
        }

        override func deminiaturize(_ sender: Any?) {
            deminiaturizeCount += 1
            mockMinimized = false
            mockVisible = true
        }
    }

    private final class MockPopoverPanel: NSPanel {
        var mockVisible = false
        var mockKey = false
        var orderFrontCount = 0
        var orderOutCount = 0

        override var isVisible: Bool { mockVisible }
        override var isKeyWindow: Bool { mockKey }

        override func makeKeyAndOrderFront(_ sender: Any?) {
            orderFrontCount += 1
            mockVisible = true
            mockKey = true
        }

        override func orderOut(_ sender: Any?) {
            orderOutCount += 1
            mockVisible = false
            mockKey = false
        }
    }

    func testExternalAppWithMultipleBackgroundPersistentWindowsRestoresExternalFocus() {
        let externalApp = NSRunningApplication.current
        var restoredPIDs: [pid_t] = []
        var policies: [NSApplication.ActivationPolicy] = []
        let center = NotificationCenter()

        let coord = WindowSessionCoordinator(
            notifications: center,
            workspaceNotifications: nil,
            restoreFocusHandler: { restoredPIDs.append($0.processIdentifier) },
            frontmostExternalAppProvider: { externalApp },
            activeAppWindowProvider: { nil },
            isAppActiveProvider: { true },
            canRestoreFocusProvider: { true },
            activateSelfHandler: {},
            setActivationPolicyHandler: { policies.append($0) }
        )

        let settings = MockPersistentWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: true)
        settings.mockVisible = true
        let textTools = MockPersistentWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: true)
        textTools.mockVisible = true
        let popover = MockPopoverPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)

        coord.register(window: settings, role: .persistent, windowID: "SettingsWindow")
        coord.register(window: textTools, role: .persistent, windowID: "TextToolsWindow")
        coord.register(window: popover, role: .transientPopover, windowID: "GatewaySwitcher")

        coord.beginPresentation(for: popover, role: .transientPopover, activateApp: true)

        XCTAssertTrue(settings.suppressAutomaticKeyOrdering)
        XCTAssertTrue(textTools.suppressAutomaticKeyOrdering)
        XCTAssertEqual(settings.orderFrontCount, 0)
        XCTAssertEqual(textTools.orderFrontCount, 0)
        XCTAssertEqual(popover.orderFrontCount, 1)

        popover.orderOut(nil)
        coord.endPresentation(for: popover, restoreFocus: true)

        XCTAssertEqual(restoredPIDs, [externalApp.processIdentifier])
        XCTAssertTrue(settings.mockVisible)
        XCTAssertTrue(textTools.mockVisible)
        XCTAssertEqual(policies.last, .regular)
    }

    func testSubwindowOriginRestoresExactSubwindowWithoutWakingBackgroundSettings() {
        var isExternal = false
        var activeWin: NSWindow?
        var restoredPIDs: [pid_t] = []
        let center = NotificationCenter()

        let coord = WindowSessionCoordinator(
            notifications: center,
            workspaceNotifications: nil,
            restoreFocusHandler: { restoredPIDs.append($0.processIdentifier) },
            frontmostExternalAppProvider: { isExternal ? NSRunningApplication.current : nil },
            activeAppWindowProvider: { activeWin },
            isAppActiveProvider: { true },
            canRestoreFocusProvider: { true },
            activateSelfHandler: {},
            setActivationPolicyHandler: { _ in }
        )

        let settings = MockPersistentWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: true)
        settings.mockVisible = true
        let textTools = MockPersistentWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: true)
        textTools.mockVisible = true
        textTools.mockKey = true
        let popover = MockPopoverPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)

        coord.register(window: settings, role: .persistent, windowID: "SettingsWindow")
        coord.register(window: textTools, role: .persistent, windowID: "TextToolsWindow")
        coord.register(window: popover, role: .transientPopover, windowID: "Calendar")

        activeWin = textTools
        coord.beginPresentation(for: popover, role: .transientPopover, activateApp: true)

        XCTAssertTrue(settings.suppressAutomaticKeyOrdering)
        XCTAssertTrue(textTools.suppressAutomaticKeyOrdering)

        popover.orderOut(nil)
        coord.endPresentation(for: popover, restoreFocus: true)

        XCTAssertTrue(restoredPIDs.isEmpty)
        XCTAssertEqual(textTools.orderFrontCount, 1)
        XCTAssertTrue(textTools.mockKey)
        XCTAssertEqual(settings.orderFrontCount, 0)
        XCTAssertFalse(settings.suppressAutomaticKeyOrdering)
        isExternal = false
    }

    func testTransientPopoverMutualExclusionPreservesOriginalSnapshot() {
        let externalApp = NSRunningApplication.current
        var restoredPIDs: [pid_t] = []
        var popoverADismissed = false
        let center = NotificationCenter()

        let coord = WindowSessionCoordinator(
            notifications: center,
            workspaceNotifications: nil,
            restoreFocusHandler: { restoredPIDs.append($0.processIdentifier) },
            frontmostExternalAppProvider: { externalApp },
            activeAppWindowProvider: { nil },
            isAppActiveProvider: { true },
            canRestoreFocusProvider: { true },
            activateSelfHandler: {},
            setActivationPolicyHandler: { _ in }
        )

        let popoverA = MockPopoverPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        let popoverB = MockPopoverPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)

        coord.register(window: popoverA, role: .transientPopover, windowID: "Calendar") {
            popoverADismissed = true
            popoverA.orderOut(nil)
            coord.endPresentation(for: popoverA, restoreFocus: false)
        }
        coord.register(window: popoverB, role: .transientPopover, windowID: "Gateway") {
            popoverB.orderOut(nil)
            coord.endPresentation(for: popoverB, restoreFocus: false)
        }

        coord.beginPresentation(for: popoverA, role: .transientPopover, activateApp: true)
        XCTAssertTrue(popoverA.mockVisible)

        coord.beginPresentation(for: popoverB, role: .transientPopover, activateApp: true)
        XCTAssertTrue(popoverADismissed)
        XCTAssertFalse(popoverA.mockVisible)
        XCTAssertTrue(popoverB.mockVisible)
        XCTAssertTrue(restoredPIDs.isEmpty)

        popoverB.orderOut(nil)
        coord.endPresentation(for: popoverB, restoreFocus: true)
        XCTAssertEqual(restoredPIDs, [externalApp.processIdentifier])
    }

    func testPinnedReferenceWindowDoesNotBlockFocusRestore() {
        let externalApp = NSRunningApplication.current
        var restoredPIDs: [pid_t] = []
        let center = NotificationCenter()

        let coord = WindowSessionCoordinator(
            notifications: center,
            workspaceNotifications: nil,
            restoreFocusHandler: { restoredPIDs.append($0.processIdentifier) },
            frontmostExternalAppProvider: { externalApp },
            activeAppWindowProvider: { nil },
            isAppActiveProvider: { true },
            canRestoreFocusProvider: { true },
            activateSelfHandler: {},
            setActivationPolicyHandler: { _ in }
        )

        let pinnedCalendar = MockPopoverPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        let gateway = MockPopoverPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)

        coord.register(window: pinnedCalendar, role: .referenceFloating, windowID: "Calendar")
        coord.register(window: gateway, role: .transientPopover, windowID: "Gateway")

        pinnedCalendar.mockVisible = true
        coord.beginPresentation(for: gateway, role: .transientPopover, activateApp: true)
        XCTAssertTrue(pinnedCalendar.mockVisible)

        gateway.orderOut(nil)
        coord.endPresentation(for: gateway, restoreFocus: true)
        XCTAssertEqual(restoredPIDs, [externalApp.processIdentifier])
        XCTAssertTrue(pinnedCalendar.mockVisible)
    }

    func testExplicitClickOnShieldedPersistentWindowDismissesPopoverAndUnshields() throws {
        let externalApp = NSRunningApplication.current
        var popoverDismissed = false
        let center = NotificationCenter()

        let coord = WindowSessionCoordinator(
            notifications: center,
            workspaceNotifications: nil,
            restoreFocusHandler: { _ in },
            frontmostExternalAppProvider: { externalApp },
            activeAppWindowProvider: { nil },
            isAppActiveProvider: { true },
            canRestoreFocusProvider: { true },
            activateSelfHandler: {},
            setActivationPolicyHandler: { _ in }
        )

        let settings = MockPersistentWindow(contentRect: NSRect(x: 0, y: 0, width: 100, height: 100), styleMask: [.titled], backing: .buffered, defer: true)
        settings.mockVisible = true
        let popover = MockPopoverPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)

        coord.register(window: settings, role: .persistent, windowID: "SettingsWindow")
        coord.register(window: popover, role: .transientPopover, windowID: "Gateway") {
            popoverDismissed = true
            popover.orderOut(nil)
            coord.endPresentation(for: popover, restoreFocus: false)
        }

        coord.beginPresentation(for: popover, role: .transientPopover, activateApp: true)
        XCTAssertTrue(settings.suppressAutomaticKeyOrdering)

        let click = try XCTUnwrap(NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: NSPoint(x: 10, y: 10),
            modifierFlags: [],
            timestamp: 0,
            windowNumber: settings.windowNumber,
            context: nil,
            eventNumber: 1,
            clickCount: 1,
            pressure: 1
        ))
        settings.sendEvent(click)

        XCTAssertTrue(popoverDismissed)
        XCTAssertFalse(settings.suppressAutomaticKeyOrdering)
        XCTAssertTrue(settings.canBecomeKey)
    }

    func testDockActivationPolicyStaysRegularWhileAnySubwindowOpenOrMinimized() {
        var policies: [NSApplication.ActivationPolicy] = []
        let center = NotificationCenter()

        let coord = WindowSessionCoordinator(
            notifications: center,
            workspaceNotifications: nil,
            restoreFocusHandler: { _ in },
            frontmostExternalAppProvider: { nil },
            activeAppWindowProvider: { nil },
            isAppActiveProvider: { true },
            canRestoreFocusProvider: { true },
            activateSelfHandler: {},
            setActivationPolicyHandler: { policies.append($0) }
        )

        let settings = MockPersistentWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: true)
        let subwindow = MockPersistentWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: true)
        settings.mockVisible = true
        subwindow.mockMinimized = true

        coord.register(window: settings, role: .persistent, windowID: "SettingsWindow")
        coord.register(window: subwindow, role: .persistent, windowID: "NetworkCapture")
        XCTAssertEqual(policies.last, .regular)

        settings.orderOut(nil)
        coord.endPresentation(for: settings, restoreFocus: false)
        XCTAssertEqual(policies.last, .regular)

        subwindow.mockMinimized = false
        subwindow.mockVisible = false
        coord.syncDockActivationPolicy()
        XCTAssertEqual(policies.last, .accessory)
    }

    func testPermissionFlowRestoresOriginInsteadOfBackgroundSettings() {
        var isExternal = false
        var activeWin: NSWindow?
        var restoredPIDs: [pid_t] = []
        let center = NotificationCenter()

        let coord = WindowSessionCoordinator(
            notifications: center,
            workspaceNotifications: nil,
            restoreFocusHandler: { restoredPIDs.append($0.processIdentifier) },
            frontmostExternalAppProvider: { isExternal ? NSRunningApplication.current : nil },
            activeAppWindowProvider: { activeWin },
            isAppActiveProvider: { true },
            canRestoreFocusProvider: { true },
            activateSelfHandler: {},
            setActivationPolicyHandler: { _ in }
        )

        let settings = MockPersistentWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: true)
        settings.mockVisible = true
        let appManager = MockPersistentWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: true)
        appManager.mockVisible = true

        coord.register(window: settings, role: .persistent, windowID: "SettingsWindow")
        coord.register(window: appManager, role: .persistent, windowID: "ApplicationManagerWindow")

        // 1. Subwindow triggered permission flow -> returns ONLY to subwindow, Settings stays background.
        activeWin = appManager
        coord.beginPermissionFlow()
        XCTAssertTrue(settings.suppressAutomaticKeyOrdering)
        coord.completePermissionFlow(restoreOrigin: true)
        XCTAssertEqual(appManager.orderFrontCount, 1)
        XCTAssertEqual(settings.orderFrontCount, 0)
        XCTAssertTrue(restoredPIDs.isEmpty)

        // 2. External app triggered permission flow -> returns to external app, never wakes Settings/subwindow.
        isExternal = true
        activeWin = nil
        coord.beginPermissionFlow()
        coord.completePermissionFlow(restoreOrigin: true)
        XCTAssertEqual(restoredPIDs, [NSRunningApplication.current.processIdentifier])
        XCTAssertEqual(settings.orderFrontCount, 0)
        XCTAssertEqual(appManager.orderFrontCount, 1)
    }
}
