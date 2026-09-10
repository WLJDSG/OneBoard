import AppKit

import XCTest
@testable import OneBoardKit

final class MenuBarOrganizerTests: XCTestCase {
    @MainActor
    func testSyntheticPositionAndModifierNotificationsDoNotCancelClick() throws {
        let moved = try XCTUnwrap(CGEvent(mouseEventSource: nil, mouseType: .mouseMoved,
            mouseCursorPosition: CGPoint(x: 500, y: 12), mouseButton: .left))
        XCTAssertFalse(MenuBarOrganizerSystem.isExternalPointerInput(moved, type: .mouseMoved,
            initialModifiers: [], physicalModifiers: []))
        moved.setIntegerValueField(.mouseEventDeltaX, value: 2)
        XCTAssertTrue(MenuBarOrganizerSystem.isExternalPointerInput(moved, type: .mouseMoved,
            initialModifiers: [], physicalModifiers: []))
        let flags = try XCTUnwrap(CGEvent(source: nil))
        flags.flags = .maskCommand
        XCTAssertFalse(MenuBarOrganizerSystem.isExternalPointerInput(flags, type: .flagsChanged,
            initialModifiers: [], physicalModifiers: []))
        XCTAssertTrue(MenuBarOrganizerSystem.isExternalPointerInput(flags, type: .flagsChanged,
            initialModifiers: [], physicalModifiers: .maskCommand))
    }

    func testEmptyAccessibilityLabelFallsBackToRealApplicationName() {
        for label in ["", "  ", "\n\t"] {
            var value = item(99, bundle: "net.tunnelblick.tunnelblick", title: "")
            value = OrganizedMenuItem(id: value.id, pid: value.pid, bundleID: value.bundleID, title: "",
                applicationName: "Tunnelblick", frame: value.frame, displayLabel: label)
            XCTAssertEqual(value.name, "Tunnelblick")
        }
    }

    func testRecordingStopButtonIsNotATemporaryMoveAnchor() throws {
        let target = item(1, bundle: "fixture", title: "Hidden")
        let divider = OrganizedMenuItem(id: 2, pid: 1, bundleID: "fixture", title: "Divider", applicationName: "Fixture",
            frame: CGRect(x: -9500, y: 0, width: 10000, height: 24))
        let recording = OrganizedMenuItem(id: 3, pid: 1, bundleID: "com.apple.screencaptureui", title: "Stop", applicationName: "Screenshot",
            frame: CGRect(x: 520, y: 0, width: 24, height: 24))
        let regular = OrganizedMenuItem(id: 4, pid: 1, bundleID: "fixture", title: "Visible", applicationName: "Fixture",
            frame: CGRect(x: 560, y: 0, width: 24, height: 24))
        let destination = try XCTUnwrap(OrganizerLayout.temporaryShowDestination(item: target, boundary: divider,
            candidates: [recording, regular], screen: CGRect(x: 0, y: 0, width: 1440, height: 900)))
        XCTAssertEqual(destination.id, regular.id)
    }

    func testTemporaryClickRejectsItemStillBehindDivider() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let boundary = CGRect(x: -9500, y: 0, width: 10000, height: 24)
        let anchor = CGRect(x: 550, y: 0, width: 24, height: 24)
        XCTAssertFalse(OrganizerLayout.temporaryFrameIsVisible(CGRect(x: -24, y: 0, width: 24, height: 24),
            boundary: boundary, anchor: anchor, screen: screen))
        XCTAssertFalse(OrganizerLayout.temporaryFrameIsVisible(CGRect(x: 400, y: 0, width: 24, height: 24),
            boundary: boundary, anchor: anchor, screen: screen))
        XCTAssertTrue(OrganizerLayout.temporaryFrameIsVisible(CGRect(x: 520, y: 0, width: 24, height: 24),
            boundary: boundary, anchor: anchor, screen: screen))
    }
    @MainActor
    func testTemporaryClickUsesFirstVisibleIconInsteadOfExpandedDivider() throws {
        func icon(_ id: UInt32, _ x: CGFloat, _ width: CGFloat = 24, _ y: CGFloat = 0) -> OrganizedMenuItem {
            OrganizedMenuItem(id: id, pid: 1, bundleID: "fixture", title: "Icon", applicationName: "Fixture",
                              frame: CGRect(x: x, y: y, width: width, height: 24))
        }
        let target = icon(1, -10500)
        let boundary = icon(2, -9500, 10000)
        let destination = try XCTUnwrap(OrganizerLayout.temporaryShowDestination(item: target, boundary: boundary,
            candidates: [icon(3, 700), icon(4, 580), icon(5, -100), icon(6, 100, 24, 900)],
            screen: CGRect(x: 0, y: 0, width: 1440, height: 900)))
        XCTAssertEqual(destination.id, 4)
        XCTAssertTrue(destination.left)
    }
    @MainActor
    func testOrdinaryClickDoesNotReuseMoveWindowRouting() throws {
        let target = item(42, bundle: "fixture", title: "Menu")
        let click = try XCTUnwrap(MenuBarOrganizerSystem.event(.leftMouseDown, item: target,
            point: CGPoint(x: 600, y: 12), command: false))
        XCTAssertEqual(click.getIntegerValueField(.eventTargetUnixProcessID), 0)
        XCTAssertEqual(click.getIntegerValueField(.mouseEventWindowUnderMousePointer), 0)
        XCTAssertEqual(click.getIntegerValueField(CGEventField(rawValue: 0x33)!), 0)
        XCTAssertEqual(click.getIntegerValueField(.mouseEventClickState), 1)
        let move = try XCTUnwrap(MenuBarOrganizerSystem.event(.leftMouseDown, item: target,
            point: .zero, command: true))
        XCTAssertEqual(move.getIntegerValueField(.mouseEventWindowUnderMousePointer), 42)
    }

    @MainActor
    func testPanelWidthTracksHiddenMembershipAndKeepsEmptyMinimum() {
        let icons = (1...5).map { item(UInt32($0), bundle: "fixture", title: "Icon\($0)") }
        let defaults = UserDefaults(suiteName: "PanelSize." + UUID().uuidString)!
        let model = MenuBarOrganizer(defaults: defaults, initialItems: icons)
        model.preferences.hiddenKeys = Set(icons.compactMap(\.stableKey))
        let before = model.panelContentSize
        model.preferences.hiddenKeys.remove(icons[0].stableKey!)
        let after = model.panelContentSize
        XCTAssertEqual(before.width - after.width, icons[0].displayWidth + 4)
        XCTAssertEqual(before.height, after.height)
        model.preferences.hiddenKeys.removeAll()
        XCTAssertEqual(model.panelContentSize.width, 120)
    }

    @MainActor
    func testSystemIconRejectsStaleNeighborIdentity() {
        let neighbor = OrganizerItemCatalog.Identity(pid: 1, bundle: "com.oneboard.mac", name: "OneBoard", identifier: "OneBoard.MacStatus", label: "Mac 状态", frame: .zero)
        XCTAssertNil(OrganizerItemCatalog.verifiedIdentity(neighbor, ownerBundle: "com.apple.controlcenter", windowTitle: "WiFi"))
        let wifi = OrganizerItemCatalog.Identity(pid: 2, bundle: "com.apple.controlcenter", name: "Control Center", identifier: "com.apple.menuextra.wifi", label: "Wi-Fi", frame: .zero)
        XCTAssertNil(OrganizerItemCatalog.verifiedIdentity(wifi, ownerBundle: "com.apple.controlcenter", windowTitle: "Item-0"))
        XCTAssertEqual(OrganizerItemCatalog.verifiedIdentity(wifi, ownerBundle: "com.apple.controlcenter", windowTitle: "WiFi")?.identifier, wifi.identifier)
    }
    @MainActor
    func testRecordingIndicatorCannotInheritAnOldHiddenRule() {
        let indicator = item(88, bundle: "com.apple.controlcenter", title: "com.apple.menuextra.audiovideo")
        let model = MenuBarOrganizer(initialItems: [indicator])
        model.preferences.hiddenKeys.insert(indicator.stableKey!)
        XCTAssertTrue(indicator.isProtected)
        XCTAssertFalse(model.isHidden(indicator))
        XCTAssertFalse(model.canConfigure(indicator))
        XCTAssertTrue(item(89, bundle: "com.apple.controlcenter", title: "AudioVideoModule").isProtected)
    }
    func testPreferencesRoundTripAndDefaultNewItemsVisible() throws {
        let name = "MenuBarOrganizerTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let initial = OrganizerPreferences.load(from: defaults)
        XCTAssertFalse(initial.enabled)
        XCTAssertTrue(initial.hiddenKeys.isEmpty)
        var preferences = initial
        preferences.enabled = true
        preferences.hiddenKeys = ["app\u{1f}WiFi", "app\u{1f}Battery"]
        preferences.style = OrganizerStyle.capsule.rawValue
        preferences.save(to: defaults)
        XCTAssertEqual(OrganizerPreferences.load(from: defaults), preferences)
        XCTAssertFalse(OrganizerPreferences.load(from: defaults).hiddenKeys.contains("app\u{1f}New item"))
        defaults.set(Data("broken".utf8), forKey: OrganizerPreferences.defaultsKey)
        XCTAssertEqual(OrganizerPreferences.load(from: defaults), initial)
    }

    func testDuplicateAndAnonymousItemsCannotSharePersistentRule() {
        let first = item(1, bundle: "app", title: "Status")
        let duplicate = item(2, bundle: "app", title: "Status")
        let otherApp = item(3, bundle: "other", title: "Status")
        let anonymous = item(4, bundle: "app", title: "")
        let noBundle = item(5, bundle: "", title: "Status")
        XCTAssertNil(anonymous.stableKey)
        XCTAssertNil(noBundle.stableKey)
        XCTAssertEqual(OrganizerLayout.uniqueKeys(in: [first, duplicate, otherApp, anonymous, noBundle]), [otherApp.stableKey!])
    }

    func testDifferentIconsInSameApplicationHaveIndependentRules() {
        let a = item(1, bundle: "app", title: "Network")
        let b = item(2, bundle: "app", title: "Battery")
        XCTAssertNotEqual(a.stableKey, b.stableKey)
        XCTAssertEqual(OrganizerLayout.uniqueKeys(in: [a, b]).count, 2)
    }

    func testPanelAvoidsNotchAndClampsAtBothEdgesOnOffsetDisplay() {
        let screen = CGRect(x: -1920, y: 1080, width: 1920, height: 1080)
        for anchor: CGFloat in [-4000, -960, 500] {
            let rect = OrganizerLayout.panelFrame(screen: screen, top: 2128, anchorX: anchor, size: CGSize(width: 500, height: 116))
            XCTAssertGreaterThanOrEqual(rect.minX, screen.minX + 8)
            XCTAssertLessThanOrEqual(rect.maxX, screen.maxX - 8)
            XCTAssertLessThan(rect.maxY, 2128)
            XCTAssertTrue(screen.contains(rect))
        }
    }

    func testOverflowPanelWidthNeverExceedsDisplay() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let rect = OrganizerLayout.panelFrame(screen: screen, top: 868, anchorX: 1400, size: CGSize(width: 8000, height: 116))
        XCTAssertEqual(rect.width, 1424)
        XCTAssertEqual(rect.minX, 8)
        XCTAssertEqual(rect.maxY, 862)
    }

    private func item(_ id: UInt32, bundle: String, title: String) -> OrganizedMenuItem {
        OrganizedMenuItem(id: id, pid: 100, bundleID: bundle, title: title, applicationName: "Test",
                          frame: CGRect(x: 0, y: 0, width: 24, height: 24))
    }
}

extension MenuBarOrganizerTests {
    @MainActor
    func testHostedIconsAreReadWithRealApplicationIdentityWhenRequested() async throws {
        guard ProcessInfo.processInfo.environment["ONEBOARD_MENU_RUNTIME_CHECK"] == "1" else {
            throw XCTSkip("显式开启只读菜单栏系统验收")
        }
        guard CGPreflightScreenCaptureAccess(), AXIsProcessTrusted(), !NSScreen.screens.isEmpty else {
            throw XCTSkip("需要已授权的 WindowServer 会话")
        }
        await OrganizerItemCatalog.refreshIdentities()
        let items = OrganizerItemCatalog.items(excluding: [])
        XCTAssertFalse(items.isEmpty)
        XCTAssertTrue(items.contains { $0.stableKey != nil })
        for item in items { print("Organizer runtime: \(item.id) \(item.bundleID) \(item.title)") }
    }
}

extension MenuBarOrganizerTests {
    @MainActor
    func testNativeFixtureCanMoveAcrossDividerAndReturnWhenRequested() async throws {
        guard ProcessInfo.processInfo.environment["ONEBOARD_MENU_MOVE_CHECK"] == "1" else {
            throw XCTSkip("显式开启临时测试图标的系统移动验收")
        }
        guard CGPreflightScreenCaptureAccess(), AXIsProcessTrusted(), !NSScreen.screens.isEmpty else {
            throw XCTSkip("需要已授权的 WindowServer 会话")
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        let divider = NSStatusBar.system.statusItem(withLength: 18)
        let fixture = NSStatusBar.system.statusItem(withLength: 24)
        divider.button?.title = "│"
        fixture.button?.title = "T"
        defer {
            divider.length = 18
            NSStatusBar.system.removeStatusItem(fixture)
            NSStatusBar.system.removeStatusItem(divider)
        }
        try await Task.sleep(nanoseconds: 400_000_000)
        guard let boundaryID = OrganizerItemCatalog.statusWindowID(divider),
              let fixtureID = OrganizerItemCatalog.statusWindowID(fixture) else {
            throw XCTSkip("XCTest 宿主未显示状态项；请运行 script/check_menu_bar_movement.py 独立入口验收")
        }
        XCTAssertNotEqual(boundaryID, fixtureID)
        let item = try XCTUnwrap(OrganizerItemCatalog.items(excluding: []).first { $0.id == fixtureID })
        try await MenuBarOrganizerSystem.move(item, beside: boundaryID, hidden: false)
        var frame = try XCTUnwrap(OrganizerItemCatalog.currentFrame(fixtureID))
        var boundary = try XCTUnwrap(OrganizerItemCatalog.currentFrame(boundaryID))
        XCTAssertGreaterThanOrEqual(frame.minX, boundary.maxX - 1)
        try await MenuBarOrganizerSystem.move(item, beside: boundaryID, hidden: true)
        frame = try XCTUnwrap(OrganizerItemCatalog.currentFrame(fixtureID))
        boundary = try XCTUnwrap(OrganizerItemCatalog.currentFrame(boundaryID))
        XCTAssertLessThanOrEqual(frame.maxX, boundary.minX + 1)
    }
}

extension MenuBarOrganizerTests {
    @MainActor
    func testSelectingOneIconDoesNotChangeOtherIconOrPersistAmbiguousRule() throws {
        let name = "OrganizerSelection." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let first = OrganizedMenuItem(id: 1, pid: 10, bundleID: "test.app", title: "First", applicationName: "Test", frame: .zero)
        let second = OrganizedMenuItem(id: 2, pid: 10, bundleID: "test.app", title: "Second", applicationName: "Test", frame: .zero)
        let unknown = OrganizedMenuItem(id: 3, pid: 10, bundleID: "com.apple.controlcenter", title: "Item-0", applicationName: "Control Center", frame: .zero)
        let model = MenuBarOrganizer(defaults: defaults, initialItems: [first, second, unknown])
        model.setHidden(first, true)
        XCTAssertTrue(model.isHidden(first))
        XCTAssertFalse(model.isHidden(second))
        XCTAssertFalse(model.canConfigure(unknown))
        model.setHidden(unknown, true)
        XCTAssertEqual(OrganizerPreferences.load(from: defaults).hiddenKeys, [first.stableKey!])
        model.setHidden(first, false)
        XCTAssertTrue(OrganizerPreferences.load(from: defaults).hiddenKeys.isEmpty)
    }
}


extension MenuBarOrganizerTests {
    func testFirstLaunchPlacesEntryOnRightWithoutOverwritingUserPosition() throws {
        let name = "OrganizerPosition." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let key = OrganizerStatusPersistence.positionKey(OrganizerStatusPersistence.toggleName)
        OrganizerStatusPersistence.seedTogglePosition(in: defaults)
        XCTAssertEqual(defaults.integer(forKey: key), 0)
        defaults.set(5, forKey: key)
        OrganizerStatusPersistence.seedTogglePosition(in: defaults)
        XCTAssertEqual(defaults.integer(forKey: key), 5)
    }
}

extension MenuBarOrganizerTests {
    func testNewIconsAreCollectedOnceAndExplicitVisibilitySurvivesRefresh() {
        let calendar = item(1, bundle: Bundle.main.bundleIdentifier ?? "", title: "OneBoard.Calendar")
        let main = item(2, bundle: Bundle.main.bundleIdentifier ?? "", title: "OneBoard.Main")
        let thirdParty = item(3, bundle: "example.app", title: "Status")
        let clock = item(4, bundle: "com.apple.controlcenter", title: "Clock")
        var preferences = OrganizerPreferences()
        preferences.collectNewItems([calendar, main, thirdParty, clock])
        XCTAssertTrue(preferences.hiddenKeys.contains(calendar.stableKey!))
        XCTAssertTrue(preferences.hiddenKeys.contains(thirdParty.stableKey!))
        XCTAssertFalse(preferences.hiddenKeys.contains(main.stableKey!))
        XCTAssertFalse(preferences.hiddenKeys.contains(clock.stableKey!))
        preferences.hiddenKeys.remove(thirdParty.stableKey!)
        preferences.collectNewItems([calendar, main, thirdParty, clock])
        XCTAssertFalse(preferences.hiddenKeys.contains(thirdParty.stableKey!))
    }

    func testOlderPreferencesRemainDecodable() throws {
        let data = Data(#"{"enabled":true,"icon":"chevron","style":"rounded","position":"icon","hiddenKeys":[]}"#.utf8)
        let preferences = try JSONDecoder().decode(OrganizerPreferences.self, from: data)
        XCTAssertTrue(preferences.enabled)
        XCTAssertNil(preferences.knownKeys)
    }

    @MainActor
    func testDragRejectsExternalAndProtectedItemsWithoutChangingPreferences() throws {
        let name = "OrganizerDrop." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let target = item(1, bundle: "example.app", title: "status")
        let clock = item(2, bundle: "com.apple.controlcenter", title: "Clock")
        let model = MenuBarOrganizer(defaults: defaults, initialItems: [target, clock])
        model.preferences.enabled = true
        let before = model.preferences
        XCTAssertFalse(model.receiveDrop(["external:1"], hidden: true))
        XCTAssertFalse(model.receiveDrop([model.dragPayload(clock)], hidden: true))
        XCTAssertFalse(model.receiveDrop([model.dragPayload(target)], hidden: true, before: target.id))
        XCTAssertEqual(model.preferences, before)
    }
}

extension MenuBarOrganizerTests {
    @MainActor
    func testActualMenuImageIsPreservedInsteadOfGuessedSymbol() {
        let actual = NSImage(size: NSSize(width: 54, height: 24))
        var status = item(900, bundle: "com.apple.controlcenter", title: "WiFi")
        status.image = actual
        XCTAssertTrue(status.previewImage === actual)
        status.image = nil
        XCTAssertNil(status.previewImage)
    }

    @MainActor
    func testOnlyTransparentMonochromeGlyphsAreTinted() throws {
        func image(_ color: NSColor, opaque: Bool = false) throws -> CGImage {
            let context = try XCTUnwrap(CGContext(data: nil, width: 20, height: 20, bitsPerComponent: 8,
                bytesPerRow: 80, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            if opaque { context.setFillColor(NSColor.white.cgColor); context.fill(CGRect(x: 0, y: 0, width: 20, height: 20)) }
            context.setFillColor(color.cgColor)
            context.fill(CGRect(x: 5, y: 5, width: 10, height: 10))
            return try XCTUnwrap(context.makeImage())
        }
        XCTAssertTrue(OrganizerImageCapture.isMonochromeGlyph(try image(.white)))
        XCTAssertTrue(OrganizerImageCapture.isMonochromeGlyph(try image(.black)))
        XCTAssertFalse(OrganizerImageCapture.isMonochromeGlyph(try image(.green)))
        XCTAssertFalse(OrganizerImageCapture.isMonochromeGlyph(try image(.black, opaque: true)))
    }
}

extension MenuBarOrganizerTests {
    func testSystemIdentifierMigrationKeepsExplicitVisibleChoice() {
        let old = "com.apple.controlcenter\u{1f}WiFi"
        let current = "com.apple.controlcenter\u{1f}com.apple.menuextra.wifi"
        var preferences = OrganizerPreferences()
        preferences.hiddenKeys = [old]
        preferences.knownKeys = [old, current]
        preferences.migrateSystemIdentifiers()
        XCTAssertFalse(preferences.hiddenKeys.contains(current))
        XCTAssertFalse(preferences.hiddenKeys.contains(old))
        XCTAssertEqual(preferences.knownKeys, [current])
    }

    func testSystemIdentifierMigrationRetainsLegacyHiddenChoice() {
        let old = "com.apple.controlcenter\u{1f}WiFi"
        let current = "com.apple.controlcenter\u{1f}com.apple.menuextra.wifi"
        var preferences = OrganizerPreferences()
        preferences.hiddenKeys = [old]
        preferences.knownKeys = [old]
        preferences.migrateSystemIdentifiers()
        XCTAssertEqual(preferences.hiddenKeys, [current])
    }
}


extension MenuBarOrganizerTests {
    func testReorderPreviewMovesNeighborsAroundVacantSlot() {
        // C -> B：保留 A，B 让到右侧，虚线落点占据 B 原位置。
        let backward = OrganizerReorderPreview.frames(widths: [30, 30], insertion: 1, draggedWidth: 30)
        XCTAssertEqual(backward.items.map(\.minX), [0, 68])
        XCTAssertEqual(backward.placeholder.minX, 34)
        // A -> B：B 向前补位，A 的落点仍在第二个槽位。
        let forward = OrganizerReorderPreview.frames(widths: [30, 30], insertion: 1, draggedWidth: 30)
        XCTAssertEqual(forward.items[0].minX, 0)
        XCTAssertEqual(forward.placeholder.minX, 34)
        let wide = OrganizerReorderPreview.frames(widths: [48, 30], insertion: 0, draggedWidth: 40)
        XCTAssertEqual(wide.items.map(\.minX), [44, 96])
        XCTAssertEqual(wide.placeholder.width, 40)
    }

    @MainActor
    func testBlankCaptureCannotReplacePreviewAndWhiteGlyphAdapts() throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: 32, height: 32, bitsPerComponent: 8,
                                            bytesPerRow: 128, space: CGColorSpaceCreateDeviceRGB(),
                                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(NSColor.white.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: 32, height: 32))
        XCTAssertNil(OrganizerImageCapture.previewImage(try XCTUnwrap(context.makeImage()), size: CGSize(width: 16, height: 16)))
        context.clear(CGRect(x: 0, y: 0, width: 32, height: 32))
        context.fill(CGRect(x: 8, y: 8, width: 16, height: 16))
        let glyph = try XCTUnwrap(OrganizerImageCapture.previewImage(try XCTUnwrap(context.makeImage()), size: CGSize(width: 16, height: 16)))
        XCTAssertTrue(glyph.isTemplate)
    }
}


extension MenuBarOrganizerTests {
    @MainActor
    func testDragPreviewMakesRoomAndCancellationRestoresIcons() async throws {
        let defaults = UserDefaults(suiteName: "DragPreview." + UUID().uuidString)!
        let icons = (1...3).map { item(UInt32($0), bundle: "fixture", title: "Icon\($0)") }
        let model = MenuBarOrganizer(defaults: defaults, initialItems: icons)
        let row = OrganizerDragRow(frame: CGRect(x: 0, y: 0, width: 110, height: 30))
        row.update(model: model, hidden: false)
        row.layout()
        let buttons = row.subviews.compactMap { $0 as? OrganizerDragIcon }
        let source = try XCTUnwrap(buttons.last)
        row.preview(source, at: CGPoint(x: 45, y: 15))
        try await Task.sleep(for: .milliseconds(350))
        XCTAssertTrue(source.isHidden)
        XCTAssertEqual(buttons[1].frame.minX, 68, accuracy: 0.5)
        row.update(model: model, hidden: false)
        row.layout()
        XCTAssertFalse(source.isHidden)
        XCTAssertEqual(buttons.map { $0.frame.minX }, [0, 34, 68])
    }
}

extension MenuBarOrganizerTests {
    @MainActor
    func testSmallHiddenRowDoesNotReservePhantomScrollWidth() throws {
        let model = MenuBarOrganizer(defaults: UserDefaults(suiteName: "CompactRow." + UUID().uuidString)!,
                                     initialItems: [item(1, bundle: "fixture", title: "One")])
        let row = OrganizerDragRow()
        row.update(model: model, hidden: false)
        XCTAssertEqual(row.intrinsicContentSize.width, 34)
    }

    @MainActor
    func testPlainMouseDragDoesNotStartSessionOrActivateOnRelease() throws {
        let model = MenuBarOrganizer(defaults: UserDefaults(suiteName: "CommandDrag." + UUID().uuidString)!,
                                     initialItems: [item(1, bundle: "fixture", title: "One")])
        let row = OrganizerDragRow(frame: CGRect(x: 0, y: 0, width: 34, height: 30))
        row.update(model: model, hidden: false)
        row.layout()
        let icon = try XCTUnwrap(row.subviews.first as? OrganizerDragIcon)
        func event(_ type: NSEvent.EventType, _ x: CGFloat) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(with: type, location: CGPoint(x: x, y: 15), modifierFlags: [],
                timestamp: 0, windowNumber: 0, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        }
        icon.mouseDown(with: try event(.leftMouseDown, 5))
        icon.mouseDragged(with: try event(.leftMouseDragged, 20))
        icon.mouseUp(with: try event(.leftMouseUp, 20))
        XCTAssertFalse(model.dragging)
        XCTAssertFalse(model.busy, "被拒绝的拖动松手不能误开原应用菜单")
    }
}

extension MenuBarOrganizerTests {
    func testCollectionTargetLeavesBothReorderEdgesAvailable() {
        let anchor = CGRect(x: 500, y: 800, width: 30, height: 24)
        let target = OrganizerDragHitRegion.collectionTarget(anchor: anchor)
        XCTAssertTrue(target.contains(CGPoint(x: 515, y: 812)))
        XCTAssertFalse(target.contains(CGPoint(x: 501, y: 812)))
        XCTAssertFalse(target.contains(CGPoint(x: 529, y: 812)))
        let shifted = OrganizerDragHitRegion.collectionTarget(anchor: anchor.offsetBy(dx: -50, dy: 0))
        XCTAssertFalse(shifted.contains(CGPoint(x: 490, y: 812)))
        XCTAssertFalse(shifted.contains(CGPoint(x: 515, y: 812)))
        XCTAssertEqual(OrganizerDragHitRegion.collectionTarget(anchor: .zero), .zero)
    }
}

extension MenuBarOrganizerTests {
    @MainActor
    func testPanelDragDepartureShrinksBeforeDropAndCancellationRestoresMembership() throws {
        let icons = (1...4).map { item(UInt32($0), bundle: "fixture", title: "Live\($0)") }
        let defaults = UserDefaults(suiteName: "LiveDeparture." + UUID().uuidString)!
        let model = MenuBarOrganizer(defaults: defaults, initialItems: icons)
        model.preferences.hiddenKeys = Set(icons.compactMap(\.stableKey))
        let saved = model.preferences
        let row = OrganizerDragRow()
        row.update(model: model, hidden: true)
        let initialSize = model.panelContentSize
        let source = try XCTUnwrap(row.subviews.first as? OrganizerDragIcon)
        model.beginPanelDrag()
        model.previewPanelDeparture(icons[0].id)
        row.update(model: model, hidden: true)
        XCTAssertEqual(model.panelContentSize.width, initialSize.width - icons[0].displayWidth - 4)
        XCTAssertTrue(source.isHidden)
        XCTAssertTrue(source.superview === row, "拖放源必须存活到会话结束")
        XCTAssertEqual(row.intrinsicContentSize.width, 3 * 34)
        XCTAssertEqual(model.preferences, saved, "预览不能提前持久化分组")
        model.previewPanelDeparture(nil)
        row.update(model: model, hidden: true)
        XCTAssertFalse(source.isHidden)
        XCTAssertEqual(model.panelContentSize, initialSize)
        model.endPanelDrag()
        XCTAssertEqual(model.preferences, saved)
    }


}


extension MenuBarOrganizerTests {


    @MainActor
    func testRowSourceMovementRecoversAfterDepartureWithoutDestinationCallback() throws {
        let icons = (1...3).map { item(UInt32($0), bundle: "fixture", title: "Source\($0)") }
        let model = MenuBarOrganizer(defaults: UserDefaults(suiteName: "SourcePosition." + UUID().uuidString)!, initialItems: icons)
        let row = OrganizerDragRow(frame: CGRect(x: 0, y: 0, width: 110, height: 30))
        let window = NSPanel(contentRect: row.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = row
        defer { window.close() }
        row.update(model: model, hidden: false)
        row.layout()
        let buttons = row.subviews.compactMap { $0 as? OrganizerDragIcon }
        let source = try XCTUnwrap(buttons.last)
        for _ in 0..<20 {
            row.updateSourcePosition(source, at: CGPoint(x: 45, y: 15))
            row.draggingExited(nil)
            XCTAssertTrue(source.isHidden)
            XCTAssertEqual(buttons[1].frame.minX, 68)
            row.updateSourcePosition(source, at: CGPoint(x: 45, y: -20))
            XCTAssertFalse(source.isHidden)
            XCTAssertEqual(buttons[1].frame.minX, 34)
        }
    }
}


extension MenuBarOrganizerTests {
    @MainActor
    func testDraggingImageUsesVisibleImageRectInsteadOfHitArea() throws {
        for size in [CGSize(width: 18, height: 18), CGSize(width: 24, height: 38), CGSize(width: 80, height: 24)] {
            let icon = OrganizerDragIcon(frame: CGRect(x: 0, y: 0, width: 48, height: 30))
            icon.image = NSImage(size: size)
            let dragging = icon.makeDraggingItem(payload: NSPasteboardItem())
            let scale = min(1, min(icon.bounds.width / size.width, icon.bounds.height / size.height))
            let expected = CGRect(x: (48 - size.width * scale) / 2, y: (30 - size.height * scale) / 2,
                                  width: size.width * scale, height: size.height * scale)
            XCTAssertEqual(dragging.draggingFrame, expected, "拖拽图片不能填满点击区域而改变宽高比")
        }
    }

    @MainActor
    func testRelayoutDoesNotCancelDepartureAnimation() throws {
        let icons = (1...4).map { item(UInt32($0), bundle: "fixture", title: "Smooth\($0)") }
        let model = MenuBarOrganizer(defaults: UserDefaults(suiteName: "SmoothRow." + UUID().uuidString)!, initialItems: icons)
        model.preferences.hiddenKeys = Set(icons.compactMap(\.stableKey))
        let row = OrganizerDragRow(frame: CGRect(x: 0, y: 0, width: 136, height: 30))
        row.update(model: model, hidden: true)
        row.layout()
        model.beginPanelDrag()
        defer { model.endPanelDrag() }
        model.previewPanelDeparture(icons[0].id)
        row.update(model: model, hidden: true)
        let moving = try XCTUnwrap(row.subviews.compactMap { $0 as? OrganizerDragIcon }.last)
        let marker = CABasicAnimation(keyPath: "position")
        marker.duration = 1
        moving.layer?.add(marker, forKey: "reorder")
        row.setFrameSize(row.intrinsicContentSize)
        row.layout()
        XCTAssertNotNil(moving.layer?.animation(forKey: "reorder"), "窗口收紧触发布局不能截断仍在进行的让位")
    }
}


extension MenuBarOrganizerTests {
    @MainActor
    func testFeishuActivationRequiresTheVerifiedOwningBundle() {
        let main = URL(fileURLWithPath: "/Applications/Lark.app")
        let helper = main.appendingPathComponent("Contents/Frameworks/Lark Framework.framework/Helpers/Lark Helper.app")
        XCTAssertTrue(MenuBarOrganizerSystem.isFeishuMainApplication(helperBundle: "com.electron.lark.helper", helperURL: helper,
                                                                    mainBundle: "com.electron.lark", mainURL: main))
        XCTAssertFalse(MenuBarOrganizerSystem.isFeishuMainApplication(helperBundle: "net.tunnelblick.tunnelblick", helperURL: helper,
                                                                     mainBundle: "com.electron.lark", mainURL: main))
        XCTAssertFalse(MenuBarOrganizerSystem.isFeishuMainApplication(helperBundle: "com.electron.lark.helper", helperURL: helper,
                                                                     mainBundle: "com.electron.lark", mainURL: URL(fileURLWithPath: "/Applications/Other.app")))
        XCTAssertFalse(MenuBarOrganizerSystem.isFeishuMainApplication(helperBundle: "com.electron.lark.helper", helperURL: main.appendingPathComponent("Contents-other/Helper.app"),
                                                                     mainBundle: "com.electron.lark", mainURL: main))
    }

    @MainActor
    func testAccessibilityClickUsesVerifiedApplicationInsteadOfWindowHost() {
        let element = AXUIElementCreateApplication(getpid())
        let icon = OrganizedMenuItem(id: 10, pid: 100, bundleID: "fixture.helper", title: "Item-0",
                                    applicationName: "Fixture", frame: .zero, applicationPID: getpid())
        var identity = OrganizerItemCatalog.Identity(pid: getpid(), bundle: "fixture.helper", name: "Fixture",
                                                      identifier: "", label: nil, frame: .zero, element: element)
        XCTAssertNotNil(MenuBarOrganizerSystem.accessibilityClickTarget(for: icon, identity: identity))
        identity = OrganizerItemCatalog.Identity(pid: 100, bundle: "fixture.helper", name: "Host",
                                                  identifier: "", label: nil, frame: .zero, element: element)
        XCTAssertNil(MenuBarOrganizerSystem.accessibilityClickTarget(for: icon, identity: identity))
        identity = OrganizerItemCatalog.Identity(pid: getpid(), bundle: "other", name: "Other",
                                                  identifier: "", label: nil, frame: .zero, element: element)
        XCTAssertNil(MenuBarOrganizerSystem.accessibilityClickTarget(for: icon, identity: identity))
        identity = OrganizerItemCatalog.Identity(pid: getpid(), bundle: "fixture.helper", name: "Other Item",
                                                  identifier: "different", label: nil, frame: .zero, element: element)
        XCTAssertNil(MenuBarOrganizerSystem.accessibilityClickTarget(for: icon, identity: identity))
    }
}
