import AppKit
import OneBoardDesignSystem
import XCTest
@testable import OneBoardKit

@MainActor
final class SettingsWindowManagerTests: XCTestCase {
    private final class SettingsPanel: NSPanel {
        var minimized = false
        var hideCount = 0
        var orderBackCount = 0
        override var isVisible: Bool { !minimized && hideCount == 0 }
        override var isMiniaturized: Bool { minimized }
        override var isKeyWindow: Bool { false }
        override func orderOut(_ sender: Any?) { hideCount += 1 }
        override func orderBack(_ sender: Any?) { orderBackCount += 1 }
    }

    func testAuxiliaryActivationOrdersBackgroundSettingsBackWithoutHiding() {
        let app = NSApplication.shared
        let policy = app.activationPolicy()
        let panel = SettingsPanel(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: true)
        let center = NotificationCenter()
        let manager = SettingsWindowManager(window: panel, notifications: center)

        center.post(name: Notification.Name("OneBoardWillActivateAuxiliaryWindow"), object: nil)
        XCTAssertEqual(panel.hideCount, 0)
        XCTAssertEqual(panel.orderBackCount, 1)
        XCTAssertTrue(manager.isWindowVisible)

        center.post(name: NSApplication.didBecomeActiveNotification, object: nil)
        XCTAssertEqual(panel.hideCount, 0)
        XCTAssertGreaterThanOrEqual(panel.orderBackCount, 2)
        XCTAssertTrue(manager.isWindowVisible)
        XCTAssertEqual(app.activationPolicy(), policy)

        center.post(name: Notification.Name("com.oneboard.willActivateAuxiliaryWindow"), object: nil)
        XCTAssertGreaterThanOrEqual(panel.orderBackCount, 3)
        XCTAssertEqual(panel.hideCount, 0)

        manager.bringToFrontIfVisible()
        let countAfterBringToFront = panel.orderBackCount
        center.post(name: NSApplication.didBecomeActiveNotification, object: nil)
        XCTAssertEqual(panel.orderBackCount, countAfterBringToFront)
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

    func testAuxiliaryCloseKeepsSettingsSuppressedAndRestoresExternalFocus() {
        let app = NSApplication.shared
        let policy = app.activationPolicy()
        let settings = SettingsWindow(
            contentRect: NSRect(x: 0, y: 0, width: 80, height: 60),
            styleMask: [.titled],
            backing: .buffered,
            defer: true
        )
        let center = NotificationCenter()
        let externalApp = NSRunningApplication.current
        var restoredPIDs: [pid_t] = []
        let manager = SettingsWindowManager(
            window: settings,
            notifications: center,
            restoreFocusHandler: { restoredPIDs.append($0.processIdentifier) },
            frontmostExternalAppProvider: { externalApp },
            hasVisibleAuxiliaryWindowProvider: { false },
            canRestoreFocusProvider: { true }
        )
        settings.orderBack(nil)
        XCTAssertTrue(manager.isWindowVisible)
        XCTAssertTrue(settings.canBecomeKey)
        XCTAssertTrue(settings.canBecomeMain)

        center.post(name: Notification.Name("OneBoardWillActivateAuxiliaryWindow"), object: nil)
        XCTAssertTrue(manager.preserveBackgroundForAuxiliarySession)
        XCTAssertFalse(settings.canBecomeKey)
        XCTAssertFalse(settings.canBecomeMain)

        // Closing with restoreFocus=false keeps Settings suppressed and does not call restoreFocus.
        center.post(
            name: Notification.Name("OneBoardDidCloseAuxiliaryWindow"),
            object: nil,
            userInfo: ["restoreFocus": false]
        )
        XCTAssertTrue(manager.preserveBackgroundForAuxiliarySession)
        XCTAssertFalse(settings.canBecomeKey)
        XCTAssertTrue(restoredPIDs.isEmpty)

        // Closing with restoreFocus=true invokes restoreFocusHandler while keeping Settings non-key.
        center.post(
            name: Notification.Name("OneBoardDidCloseAuxiliaryWindow"),
            object: nil,
            userInfo: ["restoreFocus": true]
        )
        XCTAssertFalse(settings.canBecomeKey)
        XCTAssertEqual(restoredPIDs, [externalApp.processIdentifier])

        // Explicit resign active clears the session hold and re-enables Settings key/main.
        center.post(name: NSApplication.didResignActiveNotification, object: nil)
        XCTAssertFalse(manager.preserveBackgroundForAuxiliarySession)
        XCTAssertTrue(settings.canBecomeKey)
        XCTAssertTrue(settings.canBecomeMain)

        // Re-entering and explicitly calling bringToFrontIfVisible also clears the hold.
        center.post(name: Notification.Name("OneBoardWillActivateAuxiliaryWindow"), object: nil)
        XCTAssertFalse(settings.canBecomeKey)
        manager.bringToFrontIfVisible()
        XCTAssertFalse(manager.preserveBackgroundForAuxiliarySession)
        XCTAssertTrue(settings.canBecomeKey)
        XCTAssertTrue(settings.canBecomeMain)
        XCTAssertEqual(app.activationPolicy(), policy)
    }

    func testSettingsWindowMouseDownClearsAuxiliarySuppressionBeforeDispatch() throws {
        let settings = SettingsWindow(
            contentRect: NSRect(x: 0, y: 0, width: 120, height: 80),
            styleMask: [.titled],
            backing: .buffered,
            defer: true
        )
        let center = NotificationCenter()
        let manager = SettingsWindowManager(window: settings, notifications: center)
        settings.orderBack(nil)
        center.post(name: Notification.Name("OneBoardWillActivateAuxiliaryWindow"), object: nil)
        XCTAssertFalse(settings.canBecomeKey)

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
        XCTAssertFalse(manager.preserveBackgroundForAuxiliarySession)
        XCTAssertTrue(settings.canBecomeKey)
        XCTAssertTrue(settings.canBecomeMain)
    }

    func testLiveCanvasSidebarAndPageHeaderDecoupling() {
        XCTAssertEqual(SettingsView.mappedCanvasNode(for: .pageHeaderBar), .typography)
        XCTAssertNotEqual(SettingsView.mappedCanvasNode(for: .pageHeaderBar), .sidebar)
        XCTAssertEqual(SettingsView.mappedCanvasNode(for: .sidebarSearch), .controls)
        XCTAssertEqual(SettingsView.mappedCanvasNode(for: .sidebarContainer), .sidebar)

        XCTAssertFalse(SettingsView.shouldShowSidebarOverlay(
            isCanvasActive: true,
            selectedStickerID: nil,
            selectedNode: .typography,
            selectedTargetKind: .pageHeaderBar
        ))
        XCTAssertFalse(SettingsView.shouldShowSidebarOverlay(
            isCanvasActive: true,
            selectedStickerID: nil,
            selectedNode: .sidebar,
            selectedTargetKind: .sidebarItem
        ))
        XCTAssertFalse(SettingsView.shouldShowSidebarOverlay(
            isCanvasActive: true,
            selectedStickerID: nil,
            selectedNode: .sidebar,
            selectedTargetKind: .brandHeader
        ))
        XCTAssertTrue(SettingsView.shouldShowSidebarOverlay(
            isCanvasActive: true,
            selectedStickerID: nil,
            selectedNode: .sidebar,
            selectedTargetKind: .sidebarContainer
        ))
        XCTAssertTrue(SettingsView.shouldShowSidebarOverlay(
            isCanvasActive: true,
            selectedStickerID: nil,
            selectedNode: .sidebar,
            selectedTargetKind: nil
        ))
        XCTAssertFalse(SettingsView.shouldShowSidebarOverlay(
            isCanvasActive: true,
            selectedStickerID: "stk-1",
            selectedNode: .sidebar,
            selectedTargetKind: nil
        ))
    }

    func testLiveCanvasSelectableStackKeepsPluginSlotOverWindowBackground() {
        let pluginSlot = LiveCanvasTargetFrame(
            id: "pluginSlot:com.oneboard.plugin.theme-studio:settings.themeStudio",
            kind: .pluginSlot,
            label: "插件容器",
            rect: CGRect(x: 240, y: 200, width: 552, height: 536)
        )
        let windowBg = LiveCanvasTargetFrame(
            id: "window:background",
            kind: .windowBackground,
            label: "窗口背景",
            rect: CGRect(x: 0, y: 0, width: 900, height: 740)
        )
        let card = LiveCanvasTargetFrame(
            id: "pluginCard:themeStudio:0",
            kind: .settingsCard,
            label: "设置卡片",
            rect: CGRect(x: 260, y: 220, width: 500, height: 120)
        )

        let slotAndBg = SettingsView.resolvedSelectableStack(from: [pluginSlot, windowBg])
        XCTAssertEqual(slotAndBg.first?.id, pluginSlot.id)
        XCTAssertEqual(slotAndBg.map(\.id), [pluginSlot.id, windowBg.id])

        let cardSlotBg = SettingsView.resolvedSelectableStack(from: [card, pluginSlot, windowBg])
        XCTAssertEqual(cardSlotBg.first?.id, card.id)
        XCTAssertEqual(cardSlotBg.map(\.id), [card.id, windowBg.id])
    }

    func testLiveCanvasNextSelectedTargetSelectsInnerChildAndCyclesOnlyAtSamePoint() {
        let child = LiveCanvasTargetFrame(
            id: "themeStudio:preset:default:title",
            kind: .cardTitle,
            label: "卡片标题",
            rect: CGRect(x: 280, y: 400, width: 100, height: 24)
        )
        let card = LiveCanvasTargetFrame(
            id: "themeStudio:preset:default",
            kind: .themeSwatchCard,
            label: "默认中性",
            rect: CGRect(x: 260, y: 340, width: 220, height: 120)
        )
        let windowBg = LiveCanvasTargetFrame(
            id: "window:background",
            kind: .windowBackground,
            label: "窗口背景",
            rect: CGRect(x: 0, y: 0, width: 900, height: 740)
        )
        let stack = [child, card, windowBg]

        // Clicking a child inside a currently selected ancestor at a new point selects the child.
        let pickedChild = SettingsView.nextSelectedTarget(
            in: stack,
            currentTargetID: card.id,
            clickPoint: CGPoint(x: 310, y: 412),
            lastClickPoint: CGPoint(x: 270, y: 350),
            isCommand: false
        )
        XCTAssertEqual(pickedChild?.id, child.id)

        // Repeated click at the same point (<= 4pt) cycles to the next outer layer.
        let cycledToCard = SettingsView.nextSelectedTarget(
            in: stack,
            currentTargetID: child.id,
            clickPoint: CGPoint(x: 311, y: 413),
            lastClickPoint: CGPoint(x: 310, y: 412),
            isCommand: false
        )
        XCTAssertEqual(cycledToCard?.id, card.id)

        // Command-click always selects the innermost target even at the same point.
        let cmdDeepest = SettingsView.nextSelectedTarget(
            in: stack,
            currentTargetID: child.id,
            clickPoint: CGPoint(x: 310, y: 412),
            lastClickPoint: CGPoint(x: 310, y: 412),
            isCommand: true
        )
        XCTAssertEqual(cmdDeepest?.id, child.id)
    }

    func testLiveCanvasRejectsUnclippedFullWindowPluginTargets() {
        let canvasSize = CGSize(width: 780, height: 720)
        let slotRect = CGRect(x: 240, y: 200, width: 552, height: 536)

        // Full-window unclipped visibleRect reported with negative top offset
        XCTAssertFalse(SettingsView.isPlausiblePluginTargetRect(
            CGRect(x: 0, y: -38, width: 1160, height: 760),
            kind: .icon,
            canvasSize: canvasSize,
            slotRects: [slotRect]
        ))
        XCTAssertFalse(SettingsView.isPlausiblePluginTargetRect(
            CGRect(x: 0, y: -38, width: 1160, height: 760),
            kind: .primaryButton,
            canvasSize: canvasSize,
            slotRects: [slotRect]
        ))

        // Nearly full canvas rect
        XCTAssertFalse(SettingsView.isPlausiblePluginTargetRect(
            CGRect(x: 4, y: 4, width: 774, height: 712),
            kind: .primaryButton,
            canvasSize: canvasSize,
            slotRects: []
        ))

        // Absurdly huge icon rect inside slot
        XCTAssertFalse(SettingsView.isPlausiblePluginTargetRect(
            CGRect(x: 240, y: 200, width: 300, height: 300),
            kind: .icon,
            canvasSize: canvasSize,
            slotRects: [slotRect]
        ))

        // Valid target leaking outside the plugin slot
        XCTAssertFalse(SettingsView.isPlausiblePluginTargetRect(
            CGRect(x: 40, y: 220, width: 18, height: 18),
            kind: .icon,
            canvasSize: canvasSize,
            slotRects: [slotRect]
        ))

        // Genuine in-slot icon and button
        XCTAssertTrue(SettingsView.isPlausiblePluginTargetRect(
            CGRect(x: 410, y: 420, width: 15, height: 15),
            kind: .icon,
            canvasSize: canvasSize,
            slotRects: [slotRect]
        ))
        XCTAssertTrue(SettingsView.isPlausiblePluginTargetRect(
            CGRect(x: 550, y: 270, width: 96, height: 30),
            kind: .primaryButton,
            canvasSize: canvasSize,
            slotRects: [slotRect]
        ))
    }

    func testClippedPluginTargetRectKeepsPartialOverlapAndRejectsOffscreen() {
        let canvasSize = CGSize(width: 780, height: 720)
        let slotRect = CGRect(x: 240, y: 200, width: 552, height: 400)

        // Partially visible card extending below slotRect should be clipped to visible intersection
        let partial = CGRect(x: 260, y: 540, width: 220, height: 120)
        let clipped = SettingsView.clippedPluginTargetRect(
            partial,
            kind: .themeSwatchCard,
            canvasSize: canvasSize,
            slotRects: [slotRect]
        )
        XCTAssertEqual(clipped, CGRect(x: 260, y: 540, width: 220, height: 60))

        // Completely offscreen below slotRect should be rejected
        XCTAssertNil(SettingsView.clippedPluginTargetRect(
            CGRect(x: 260, y: 650, width: 220, height: 120),
            kind: .themeSwatchCard,
            canvasSize: canvasSize,
            slotRects: [slotRect]
        ))

        // Full-canvas artifact should be rejected
        XCTAssertNil(SettingsView.clippedPluginTargetRect(
            CGRect(x: 0, y: 0, width: 780, height: 720),
            kind: .themeSwatchCard,
            canvasSize: canvasSize,
            slotRects: [slotRect]
        ))
    }

    func testResolvedLiveTargetTracksMovedRectAndHidesWhenScrolledOut() {
        let selected = LiveCanvasTargetFrame(
            id: "themeStudio:preset:graphite",
            kind: .themeSwatchCard,
            label: "石墨极客",
            rect: CGRect(x: 420, y: 340, width: 200, height: 110)
        )
        let moved = LiveCanvasTargetFrame(
            id: "themeStudio:preset:graphite",
            kind: .themeSwatchCard,
            label: "石墨极客",
            rect: CGRect(x: 420, y: 260, width: 200, height: 110)
        )
        let other = LiveCanvasTargetFrame(
            id: "themeStudio:preset:default",
            kind: .themeSwatchCard,
            label: "默认中性",
            rect: CGRect(x: 200, y: 260, width: 200, height: 110)
        )

        let tracked = SettingsView.resolvedLiveTarget(for: selected, in: [other, moved])
        XCTAssertEqual(tracked?.rect, moved.rect)

        let hidden = SettingsView.resolvedLiveTarget(for: selected, in: [other])
        XCTAssertNil(hidden)
    }

    func testLiveCanvasInspectorCapabilitiesMatchElementSemantics() {
        let textKinds: [LiveCanvasElementKind] = [
            .sectionHeader, .bodyText, .cardTitle, .cardSubtitle, .pageHeader, .sectionFooter
        ]
        for kind in textKinds {
            let caps = kind.inspectorCapabilities
            XCTAssertTrue(caps.contains(.textColor))
            XCTAssertTrue(caps.contains(.fontScale))
            XCTAssertTrue(caps.contains(.opacity))
            XCTAssertTrue(caps.contains(.hideable))
            XCTAssertFalse(caps.contains(.cornerRadius))
            XCTAssertFalse(caps.contains(.backgroundFill))
            XCTAssertFalse(caps.contains(.blur))
            XCTAssertFalse(caps.contains(.topAccent))
            XCTAssertFalse(caps.contains(.cornerBadge))
        }

        let dividerCaps = LiveCanvasElementKind.divider.inspectorCapabilities
        XCTAssertTrue(dividerCaps.contains(.borderColor))
        XCTAssertTrue(dividerCaps.contains(.borderWidth))
        XCTAssertTrue(dividerCaps.contains(.opacity))
        XCTAssertTrue(dividerCaps.contains(.hideable))
        XCTAssertFalse(dividerCaps.contains(.cornerRadius))
        XCTAssertFalse(dividerCaps.contains(.textColor))

        let toggleCaps = LiveCanvasElementKind.toggle.inspectorCapabilities
        XCTAssertTrue(toggleCaps.contains(.accentColor))
        XCTAssertTrue(toggleCaps.contains(.opacity))
        XCTAssertTrue(toggleCaps.contains(.hideable))
        XCTAssertFalse(toggleCaps.contains(.cornerRadius))
        XCTAssertFalse(toggleCaps.contains(.backgroundFill))

        for btnKind in [LiveCanvasElementKind.primaryButton, .secondaryButton] {
            XCTAssertTrue(btnKind.prefersTypographyFirst)
            let caps = btnKind.inspectorCapabilities
            XCTAssertTrue(caps.contains(.textColor))
            XCTAssertTrue(caps.contains(.fontScale))
            XCTAssertTrue(caps.contains(.backgroundFill))
            XCTAssertTrue(caps.contains(.cornerRadius))
            XCTAssertFalse(caps.contains(.blur))
            XCTAssertFalse(caps.contains(.topAccent))
            XCTAssertFalse(caps.contains(.cornerBadge))
        }

        let cardCaps = LiveCanvasElementKind.settingsCard.inspectorCapabilities
        XCTAssertTrue(cardCaps.contains(.backgroundFill))
        XCTAssertTrue(cardCaps.contains(.blur))
        XCTAssertTrue(cardCaps.contains(.cornerRadius))
        XCTAssertTrue(cardCaps.contains(.topAccent))
        XCTAssertTrue(cardCaps.contains(.cornerBadge))
        XCTAssertTrue(cardCaps.contains(.shadow))
    }

    func testMergedCanvasTargetsIsolatesInstanceSourceKeysAndPrefersLatestSequence() {
        let slot = LiveCanvasTargetFrame(
            id: "pluginSlot:theme:studio",
            kind: .pluginSlot,
            label: "插件容器",
            rect: CGRect(x: 200, y: 180, width: 560, height: 520)
        )
        let targetID = "themeStudio:preset:graphite"
        let oldSource = "\(targetID)#old"
        let newSource = "\(targetID)#new"

        var bySource: [String: [SettingsView.RawPluginCanvasTarget]] = [
            oldSource: [
                SettingsView.RawPluginCanvasTarget(
                    id: targetID,
                    kind: .themeSwatchCard,
                    label: "石墨极客",
                    windowRect: CGRect(x: 420, y: 340, width: 200, height: 110),
                    pageID: "themeStudio",
                    sequence: 1
                )
            ],
            newSource: [
                SettingsView.RawPluginCanvasTarget(
                    id: targetID,
                    kind: .themeSwatchCard,
                    label: "石墨极客",
                    windowRect: CGRect(x: 420, y: 300, width: 200, height: 110),
                    pageID: "themeStudio",
                    sequence: 2
                )
            ],
        ]

        // While both old and new instances overlap, the newer sequence wins.
        let both = SettingsView.mergedCanvasTargets(
            hostTargets: [slot],
            pluginTargetsBySource: bySource,
            rootOrigin: .zero,
            canvasSize: CGSize(width: 800, height: 760)
        )
        XCTAssertEqual(both.first(where: { $0.id == targetID })?.rect, CGRect(x: 420, y: 300, width: 200, height: 110))

        // When the old instance dismantles and clears its instance-scoped key, the new instance remains.
        bySource.removeValue(forKey: oldSource)
        let afterOldClear = SettingsView.mergedCanvasTargets(
            hostTargets: [slot],
            pluginTargetsBySource: bySource,
            rootOrigin: .zero,
            canvasSize: CGSize(width: 800, height: 760)
        )
        XCTAssertEqual(afterOldClear.first(where: { $0.id == targetID })?.rect, CGRect(x: 420, y: 300, width: 200, height: 110))
    }

    private final class MockRunningApp: NSRunningApplication {
        let mockPID: pid_t
        let mockBundleID: String?

        init(pid: pid_t, bundleID: String?) {
            self.mockPID = pid
            self.mockBundleID = bundleID
            super.init()
        }

        override var processIdentifier: pid_t { mockPID }
        override var bundleIdentifier: String? { mockBundleID }
        override var isTerminated: Bool { false }
    }

    func testDidResignActiveKeepsSuppressionWhileAuxiliaryWindowRemainsVisible() {
        let settings = SettingsWindow(
            contentRect: NSRect(x: 0, y: 0, width: 80, height: 60),
            styleMask: [.titled],
            backing: .buffered,
            defer: true
        )
        let center = NotificationCenter()
        let workspaceCenter = NotificationCenter()
        let externalApp = MockRunningApp(pid: 99991, bundleID: "com.example.external")
        var hasAux = true
        var restoredPIDs: [pid_t] = []
        let manager = SettingsWindowManager(
            window: settings,
            notifications: center,
            workspaceNotifications: workspaceCenter,
            restoreFocusHandler: { restoredPIDs.append($0.processIdentifier) },
            frontmostExternalAppProvider: { externalApp },
            hasVisibleAuxiliaryWindowProvider: { hasAux },
            canRestoreFocusProvider: { true },
            activationMouseTargetProvider: { .auxiliaryWindow }
        )
        settings.orderBack(nil)
        center.post(name: Notification.Name("OneBoardWillActivateAuxiliaryWindow"), object: nil)
        XCTAssertTrue(manager.preserveBackgroundForAuxiliarySession)
        XCTAssertFalse(settings.canBecomeKey)

        // Switching to another app while the floating panel remains visible keeps suppression active.
        center.post(name: NSApplication.didResignActiveNotification, object: nil)
        XCTAssertTrue(manager.preserveBackgroundForAuxiliarySession)
        XCTAssertFalse(settings.canBecomeKey)

        // Clicking back on the auxiliary window keeps suppression active.
        center.post(name: NSApplication.willBecomeActiveNotification, object: nil)
        XCTAssertTrue(manager.preserveBackgroundForAuxiliarySession)
        XCTAssertFalse(settings.canBecomeKey)

        // Closing the last auxiliary window restores focus to the external app.
        hasAux = false
        center.post(
            name: Notification.Name("OneBoardDidCloseAuxiliaryWindow"),
            object: nil,
            userInfo: ["restoreFocus": true]
        )
        XCTAssertFalse(settings.canBecomeKey)
        XCTAssertEqual(restoredPIDs, [externalApp.mockPID])
    }

    func testClickingAuxiliaryWindowWithoutPriorHoldSuppressesBackgroundSettings() {
        let settings = SettingsWindow(
            contentRect: NSRect(x: 0, y: 0, width: 80, height: 60),
            styleMask: [.titled],
            backing: .buffered,
            defer: true
        )
        let center = NotificationCenter()
        let workspaceCenter = NotificationCenter()
        let externalApp = MockRunningApp(pid: 99992, bundleID: "com.example.browser")
        var restoredPIDs: [pid_t] = []
        let manager = SettingsWindowManager(
            window: settings,
            notifications: center,
            workspaceNotifications: workspaceCenter,
            restoreFocusHandler: { restoredPIDs.append($0.processIdentifier) },
            frontmostExternalAppProvider: { externalApp },
            hasVisibleAuxiliaryWindowProvider: { false },
            canRestoreFocusProvider: { true },
            activationMouseTargetProvider: { .auxiliaryWindow }
        )
        settings.orderBack(nil)
        XCTAssertFalse(manager.preserveBackgroundForAuxiliarySession)
        XCTAssertTrue(settings.canBecomeKey)

        center.post(name: NSApplication.willBecomeActiveNotification, object: nil)
        XCTAssertTrue(manager.preserveBackgroundForAuxiliarySession)
        XCTAssertFalse(settings.canBecomeKey)

        center.post(
            name: Notification.Name("OneBoardDidCloseAuxiliaryWindow"),
            object: nil,
            userInfo: ["restoreFocus": true]
        )
        XCTAssertEqual(restoredPIDs, [externalApp.mockPID])
    }

    func testClickingSettingsWindowOnWillBecomeActiveClearsHold() {
        let settings = SettingsWindow(
            contentRect: NSRect(x: 0, y: 0, width: 80, height: 60),
            styleMask: [.titled],
            backing: .buffered,
            defer: true
        )
        let center = NotificationCenter()
        let workspaceCenter = NotificationCenter()
        let manager = SettingsWindowManager(
            window: settings,
            notifications: center,
            workspaceNotifications: workspaceCenter,
            activationMouseTargetProvider: { .settingsWindow }
        )
        settings.orderBack(nil)
        center.post(name: Notification.Name("OneBoardWillActivateAuxiliaryWindow"), object: nil)
        XCTAssertTrue(manager.preserveBackgroundForAuxiliarySession)
        XCTAssertFalse(settings.canBecomeKey)

        center.post(name: NSApplication.willBecomeActiveNotification, object: nil)
        XCTAssertFalse(manager.preserveBackgroundForAuxiliarySession)
        XCTAssertTrue(settings.canBecomeKey)
        XCTAssertTrue(settings.canBecomeMain)
    }

    func testExplicitRestoreFocusFalseCancelsDeferredCloseFromPreviousPanel() {
        let settings = SettingsWindow(
            contentRect: NSRect(x: 0, y: 0, width: 80, height: 60),
            styleMask: [.titled],
            backing: .buffered,
            defer: true
        )
        let center = NotificationCenter()
        let workspaceCenter = NotificationCenter()
        let externalApp = MockRunningApp(pid: 99993, bundleID: "com.example.editor")
        var restoredPIDs: [pid_t] = []
        let manager = SettingsWindowManager(
            window: settings,
            notifications: center,
            workspaceNotifications: workspaceCenter,
            restoreFocusHandler: { restoredPIDs.append($0.processIdentifier) },
            frontmostExternalAppProvider: { externalApp },
            hasVisibleAuxiliaryWindowProvider: { false },
            canRestoreFocusProvider: { true }
        )
        settings.orderBack(nil)
        center.post(name: Notification.Name("OneBoardWillActivateAuxiliaryWindow"), object: nil)

        let auxPanel = NSPanel(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: true)
        center.post(name: NSWindow.didResignKeyNotification, object: auxPanel)
        center.post(
            name: Notification.Name("OneBoardDidCloseAuxiliaryWindow"),
            object: nil,
            userInfo: ["restoreFocus": false]
        )

        let drained = expectation(description: "main queue drained")
        DispatchQueue.main.async { drained.fulfill() }
        wait(for: [drained], timeout: 1.0)
        XCTAssertTrue(restoredPIDs.isEmpty)
        XCTAssertTrue(manager.preserveBackgroundForAuxiliarySession)

        center.post(
            name: Notification.Name("OneBoardDidCloseAuxiliaryWindow"),
            object: nil,
            userInfo: ["restoreFocus": true]
        )
        XCTAssertEqual(restoredPIDs, [externalApp.mockPID])
    }

    func testWorkspaceTrackedExternalAppFallbackAcrossMultiStepTransitions() {
        let settings = SettingsWindow(
            contentRect: NSRect(x: 0, y: 0, width: 80, height: 60),
            styleMask: [.titled],
            backing: .buffered,
            defer: true
        )
        let center = NotificationCenter()
        let workspaceCenter = NotificationCenter()
        let externalApp = MockRunningApp(pid: 99994, bundleID: "com.apple.TextEdit")
        var restoredPIDs: [pid_t] = []
        let manager = SettingsWindowManager(
            window: settings,
            notifications: center,
            workspaceNotifications: workspaceCenter,
            restoreFocusHandler: { restoredPIDs.append($0.processIdentifier) },
            frontmostExternalAppProvider: { nil },
            hasVisibleAuxiliaryWindowProvider: { false },
            canRestoreFocusProvider: { true }
        )
        settings.orderBack(nil)
        workspaceCenter.post(
            name: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            userInfo: [NSWorkspace.applicationUserInfoKey: externalApp]
        )
        center.post(name: Notification.Name("OneBoardWillActivateAuxiliaryWindow"), object: nil)
        center.post(
            name: Notification.Name("OneBoardDidCloseAuxiliaryWindow"),
            object: nil,
            userInfo: ["restoreFocus": true]
        )
        XCTAssertTrue(manager.preserveBackgroundForAuxiliarySession)
        XCTAssertEqual(restoredPIDs, [externalApp.mockPID])
    }

    func testSettingsWindowSuppressesOrderFrontAndAboveWhileHeld() {
        final class SpySettingsWindow: NSWindow {
            var orderCalls: [(NSWindow.OrderingMode, Int)] = []
            override func order(_ place: NSWindow.OrderingMode, relativeTo otherWin: Int) {
                orderCalls.append((place, otherWin))
            }
        }
        let settings = SettingsWindow(
            contentRect: NSRect(x: 0, y: 0, width: 80, height: 60),
            styleMask: [.titled],
            backing: .buffered,
            defer: true
        )
        settings.suppressAutomaticKeyOrdering = true
        settings.makeKeyAndOrderFront(nil)
        settings.orderFront(nil)
        settings.orderFrontRegardless()
        settings.order(.above, relativeTo: 0)
        XCTAssertFalse(settings.isKeyWindow)
        XCTAssertFalse(settings.isVisible)
        settings.orderBack(nil)
        settings.orderOut(nil)
        XCTAssertFalse(settings.isVisible)
    }
}
