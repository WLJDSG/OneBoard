import AppKit
import XCTest
import OneBoardCore
@testable import OneBoardKit

final class FinderCustomMenuTests: XCTestCase {
    @MainActor func testDesktopOmitsViewSwitcherButKeepsViewOptionsAndSorting() {
        let owner = FinderAX(AXUIElementCreateApplication(getpid()))
        for focused in [true, false] {
            let entries = FinderNativeEntry.templates(.background, owner: owner, surface: .desktop(focused: focused))
            let menu = NSMenu()
            let controller = FinderMenuController()
            _ = controller.populate(menu, entries: entries, tools: nil, scene: .background, policy: .init())
            XCTAssertNil(menu.item(withTitle: L10n.tr("显示")))
            XCTAssertNotNil(menu.item(withTitle: L10n.tr("查看显示选项")))
            XCTAssertNotNil(menu.item(withTitle: L10n.tr("排序方式"))?.submenu)
        }
        let window = FinderNativeEntry.templates(.background, owner: owner)
        XCTAssertEqual(window.first { $0.descriptor.title == "显示" }?.children.count, 4)
    }

    @MainActor func testViewModeCheckmarkTracksFinderIndependentlyOfSort() throws {
        let owner = FinderAX(AXUIElementCreateApplication(getpid()))
        let controller = FinderMenuController()
        func marked(_ title: String) -> FinderAX.Descriptor {
            .init(title: title, identifier: "", enabled: true, checked: true, submenu: nil, role: "AXMenuItem")
        }
        XCTAssertNil(FinderViewMode.current(in: []))
        XCTAssertNil(FinderViewMode.current(in: [marked("列表视图"), marked("as Icons")]))
        for mode in FinderViewMode.allCases {
            for title in [mode.rawValue, try XCTUnwrap(L10n.english[mode.rawValue])] {
                let current = FinderViewMode.current(in: [marked(title), marked("使用群组")])
                XCTAssertEqual(current, mode)
                let entries = FinderNativeEntry.templates(.background, owner: owner, sort: .size, viewMode: current)
                let menu = NSMenu()
                _ = controller.populate(menu, entries: entries, tools: nil, scene: .background, policy: .init())
                let items = try XCTUnwrap(menu.item(withTitle: L10n.tr("显示"))?.submenu?.items)
                XCTAssertEqual(items.filter { $0.state == .on }.map(\.title), [L10n.tr(mode.rawValue)])
            }
        }
    }

    @MainActor func testViewCommandsRequireUniqueEnabledFinderItems() throws {
        let owner = FinderAX(AXUIElementCreateApplication(getpid()))
        func option(_ title: String, enabled: Bool = true) -> FinderNativeEntry {
            .init(descriptor: .init(title: title, identifier: "", enabled: enabled, checked: false,
                                    submenu: nil, role: "AXMenuItem"), element: owner)
        }
        let choices = FinderViewMode.allCases.map { option($0.rawValue) }
        for mode in FinderViewMode.allCases {
            let english = option(try XCTUnwrap(L10n.english[mode.rawValue]))
            XCTAssertEqual(mode.command(in: choices)?.descriptor.title, mode.rawValue)
            XCTAssertNotNil(mode.command(in: [english]))
            XCTAssertNil(mode.command(in: choices + [english]))
            XCTAssertNil(mode.command(in: [option(mode.rawValue, enabled: false)]))
            XCTAssertNil(mode.command(in: [option("排序方式")]))
        }
    }

    @MainActor func testSortMarksFollowFinderAndAreScopedToSortMenu() throws {
        let owner = FinderAX(AXUIElementCreateApplication(getpid()))
        func option(_ title: String, checked: Bool) -> FinderNativeEntry {
            .init(descriptor: .init(title: title, identifier: "", enabled: true, checked: checked,
                                    submenu: nil, role: "AXMenuItem"), element: owner)
        }
        let choices = [option("Name", checked: true), option("大小", checked: false)]
        XCTAssertEqual(FinderSort.current(in: choices, desktopArrangement: "grid"), .name)
        XCTAssertEqual(FinderSort.current(in: [], desktopArrangement: "grid"), .grid)
        XCTAssertEqual(FinderSort.current(in: [], desktopArrangement: "none"), FinderSort.none)
        XCTAssertNil(FinderSort.current(in: [], desktopArrangement: nil))
        XCTAssertEqual(FinderSort.size.command(in: choices)?.descriptor.title, "大小")
        XCTAssertNil(FinderSort.name.command(in: choices + [option("名称", checked: false)]))
        let controller = FinderMenuController()
        let desktop = FinderNativeEntry.templates(.background, owner: owner, surface: .desktop(focused: false))
        let sorting = try XCTUnwrap(desktop.first { $0.descriptor.title == "排序方式" })
        XCTAssertEqual(sorting.children.filter { !$0.descriptor.enabled }.map(\.descriptor.title), ["上次打开日期", "添加日期"])
        for sort in FinderSort.allCases {
            let menu = NSMenu()
            let entries = FinderNativeEntry.templates(.background, owner: owner, sort: sort)
            _ = controller.populate(menu, entries: entries, tools: nil, scene: .background, policy: .init())
            let items = try XCTUnwrap(menu.item(withTitle: L10n.tr("排序方式"))?.submenu?.items)
            XCTAssertEqual(items.indices.filter { items[$0].isSeparatorItem }, [1, 3])
            XCTAssertEqual(items.filter { !$0.isSeparatorItem }.map(\.title), FinderSort.allCases.map { L10n.tr($0.rawValue) })
            XCTAssertFalse(menu.item(withTitle: L10n.tr("整理方式"))?.submenu?.items.contains(where: \.isSeparatorItem) == true)
            XCTAssertEqual(items.filter { $0.state == .on }.map(\.title), [L10n.tr(sort.rawValue)])
            let cleanUp = try XCTUnwrap(entries.first { $0.descriptor.title == "整理方式" })
            XCTAssertFalse(cleanUp.children.contains { $0.descriptor.checked })
        }
    }

    @MainActor func testFinderSortBranchReadOnly() throws {
        guard AXIsProcessTrusted(),
              let finder = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first else {
            throw XCTSkip("Requires an existing Finder accessibility session")
        }
        let options = FinderAX(AXUIElementCreateApplication(finder.processIdentifier)).sortOptions()
        guard !options.isEmpty else { throw XCTSkip("Finder does not expose Sort By in this view") }
        XCTAssertNotNil(FinderSort.name.command(in: options))
        XCTAssertNotNil(FinderSort.size.command(in: options))
    }

    @MainActor func testDesktopBackgroundWithoutFocusedFinderWindow() async throws {
        guard AXIsProcessTrusted(),
              let finder = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first else {
            throw XCTSkip("Requires an existing Finder accessibility session")
        }
        let root = FinderAX(AXUIElementCreateApplication(finder.processIdentifier))
        guard let area = root.list().first(where: { $0.isDesktopArea }),
              let group = area.list().first(where: { $0.string("AXSubrole") == "AXDesktop" }) else {
            throw XCTSkip("Finder desktop unavailable")
        }
        let hit = try XCTUnwrap(root.contentHit(group))
        XCTAssertNil(hit.row)
        XCTAssertTrue(hit.window.matches(area))
        guard hit.row == nil else { return }
        let background = await root.contentTarget(hit)
        let target = try XCTUnwrap(background)
        XCTAssertEqual(target.context.directoryURL, OneBoardFolderAccess.desktop.expectedURL.standardizedFileURL)
        XCTAssertTrue(target.context.selectedItemURLs.isEmpty)
        XCTAssertNil(FinderAX(AXUIElementCreateApplication(getpid())).contentHit(group))
        // Only check hit classification. Resolving an icon target would change selection.
        for icon in group.list(limit: 32) where icon.role == "AXImage" &&
            (icon.file("AXURL") != nil || FinderAX.validFilename(icon.string("AXFilename"))) {
            XCTAssertTrue(root.contentHit(icon)?.row?.matches(icon) == true)
        }
    }

    func testVerifiedFinderFilenameRequiresAnExistingDirectChild() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: base) }
        let name = "项目 #1 (副本) 100%.docx"
        let file = base.appendingPathComponent(name, isDirectory: false)
        try Data().write(to: file)
        XCTAssertEqual(FinderAX.verifiedChild(name, in: base), file)
        try fm.createDirectory(at: base.appendingPathComponent("目录"), withIntermediateDirectories: true)
        XCTAssertEqual(FinderAX.verifiedChild("目录", in: base)?.hasDirectoryPath, true)
        for invalid in ["", ".", "..", "../file", "目录/文件", "截断…", "a\0b", "missing"] {
            XCTAssertNil(FinderAX.verifiedChild(invalid, in: base))
        }
    }

    func testTrashBackgroundHasNoDirectoryToolsInPreviewOrMenu() {
        let folder = URL(fileURLWithPath: "/iCloud", isDirectory: true)
        let sample = FinderMenuContext(targetedURL: folder, location: .background)
        XCTAssertTrue(FinderMenuBuilder.availableActions(context: sample.forMenu(trash: true), enabledPluginIDs: nil).isEmpty)
        XCTAssertTrue(FinderMenuBuilder.availableActions(context: sample.forMenu(trash: false), enabledPluginIDs: nil).contains(.newFile))
        let item = folder.appendingPathComponent("sample.txt")
        XCTAssertEqual(FinderMenuContext(targetedURL: nil, selectedItemURLs: [item]).forMenu(trash: true).selectedItemURLs, [item])
    }

    @MainActor func testTrashCommandsStayInCustomMenuAndReplaceMoveToTrash() {
        let owner = FinderAX(AXUIElementCreateApplication(getpid()))
        let controller = FinderMenuController()
        for scene in FinderScene.allCases {
            let entries = FinderNativeEntry.templates(scene, owner: owner)
            for trash in [false, true] {
                let menu = NSMenu()
                _ = controller.populate(menu, entries: entries, tools: nil, scene: scene, policy: .init(), trash: trash)
                let rows = menu.items + menu.items.compactMap(\.submenu).flatMap(\.items)
                let commands = rows.compactMap { $0.representedObject as? FinderMenuController.TrashCommand }
                XCTAssertEqual(commands, !trash ? [] : scene == .background ? [.empty] : [.putBack, .deleteImmediately])
                XCTAssertEqual(rows.contains { $0.title == L10n.tr("移到废纸篓") }, !trash && scene != .background)
                XCTAssertTrue(rows.contains { $0.title == L10n.tr("显示简介") })
                for row in rows where row.representedObject is FinderMenuController.TrashCommand {
                    XCTAssertEqual(row.action.map(NSStringFromSelector), "runTrashCommand:")
                    XCTAssertNotNil(row.image)
                }
            }
        }
    }

    @MainActor func testTrashCommandsRejectChangedTargetsAndSilentEmpty() {
        typealias Command = FinderMenuController.TrashCommand
        let item = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash/a", isDirectory: false)
        let other = URL(fileURLWithPath: "/tmp/Trash/a", isDirectory: false)
        XCTAssertTrue(FinderAX.inTrash(URL(fileURLWithPath: "/Volumes/Disk/.Trashes/\(getuid())/a", isDirectory: false)))
        XCTAssertFalse(FinderAX.inTrash(other))
        XCTAssertFalse(FinderAX.inTrash(URL(fileURLWithPath: "/tmp/.Trashes/\(getuid())/a", isDirectory: false)))
        XCTAssertTrue(Command.empty.accepts(files: [], current: [], trashWindow: true))
        XCTAssertFalse(Command.empty.accepts(files: [], current: [], trashWindow: false))
        XCTAssertFalse(Command.empty.accepts(files: [item], current: [item], trashWindow: true))
        XCTAssertEqual(Command.empty.flags, [.maskCommand, .maskShift])
        XCTAssertEqual(Command.putBack.flags, .maskCommand)
        XCTAssertEqual(Command.deleteImmediately.flags, [.maskCommand, .maskAlternate])
        for command in [Command.putBack, .deleteImmediately] {
            XCTAssertTrue(command.accepts(files: [item], current: [item], trashWindow: true))
            XCTAssertFalse(command.accepts(files: [item], current: [other], trashWindow: true))
            XCTAssertFalse(command.accepts(files: [other], current: [other], trashWindow: false))
            XCTAssertFalse(command.accepts(files: [item], current: [nil], trashWindow: true))
        }
    }

    @MainActor func testRecycleRequiresUnchangedNonTrashSelection() {
        let a = URL(fileURLWithPath: "/tmp/a.txt", isDirectory: false)
        let b = URL(fileURLWithPath: "/tmp/b.txt", isDirectory: false)
        let trash = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash/a.txt", isDirectory: false)
        XCTAssertTrue(FinderMenuController.canRecycle([a,b], current: [a,b]))
        XCTAssertFalse(FinderMenuController.canRecycle([a], current: [b]))
        XCTAssertFalse(FinderMenuController.canRecycle([a,b], current: [a,nil]))
        XCTAssertFalse(FinderMenuController.canRecycle([a,b], current: [a]))
        XCTAssertFalse(FinderMenuController.canRecycle([trash], current: [trash]))
        XCTAssertFalse(FinderMenuController.canRecycle([], current: []))
        XCTAssertNil(FinderMenuController.shortcut("cmdMoveToTrash:"))
        XCTAssertNil(FinderMenuController.shortcut("executePlugInCommand:"))
        XCTAssertNil(FinderMenuController.shortcut("paste:"))
        XCTAssertNil(FinderMenuController.shortcut("cmdRename:", background: true))
        XCTAssertEqual(FinderMenuController.shortcut("cmdToggleViewOptions:", background: true)?.key, 38)
        XCTAssertEqual(FinderMenuController.shortcut("cmdRename:")?.key, 36)
        XCTAssertEqual(FinderMenuController.shortcut("cmdCopyAsPathname:")?.flags, [.maskCommand, .maskAlternate])
    }

    func testDragPreviewMovesNeighboursBeforeCommittingFilteredOrder() {
        let ids = ["打开", "拷贝", "服务"]
        let preview = SettingsReorder.moving(ids[0], relativeTo: ids[2], after: true, in: ids)
        XCTAssertEqual(preview, ["拷贝", "服务", "打开"])
        XCTAssertEqual(SettingsReorder.moving(ids[0], relativeTo: ids[1], after: false, in: preview), ids)
        var policy = FinderMenuPolicy()
        let all = ["打开", "压缩", "拷贝", "服务"]
        policy.move(ids[0], to: ids[2], scene: .file, keys: all)
        XCTAssertEqual(policy.sorted(ids, scene: .file, id: { $0 }), preview)
        XCTAssertTrue(policy.nested(ids[0], in: .file))
    }

    @MainActor func testCutUsesPrivatePasteboardRevisionAndPreservesPasteKey() throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let item = try FinderMenuCut.Item(FileManager.default.temporaryDirectory)
        let cut = try XCTUnwrap(FinderMenuCut.write([item], to: board))
        XCTAssertTrue(cut.matches(board))
        board.clearContents()
        board.setString("other", forType: .string)
        XCTAssertFalse(cut.matches(board))
        XCTAssertEqual(FinderMenuChoice.localizedTitle("粘贴项目"), L10n.tr("粘贴"))
        XCTAssertEqual(FinderMenuChoice.localizedTitle("精确粘贴项目"), L10n.tr("精确粘贴"))
        XCTAssertFalse(FinderScene.background.defaults.contains("剪切"))
        for scene in [FinderScene.file, .folder, .archive] {
            XCTAssertTrue(scene.defaults.contains("剪切"))
        }
    }

    func testCutMovesOnlyOriginalsAndPreservesConflicts() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let folder = root.appendingPathComponent("dest", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let files = ["ok", "conflict", "changed"].map { root.appendingPathComponent($0) }
        for file in files { try Data([1]).write(to: file) }
        let dir = root.appendingPathComponent("nested", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: false)
        let items = try (files + [dir]).map(FinderMenuCut.Item.init)
        let conflict = folder.appendingPathComponent("conflict")
        try Data([2]).write(to: conflict)
        try fm.moveItem(at: files[2], to: root.appendingPathComponent("old"))
        try Data([3]).write(to: files[2])
        let cut = FinderMenuCut(items: items, revision: 1)
        XCTAssertTrue(fm.fileExists(atPath: files[0].path))
        XCTAssertEqual(cut.move(to: folder), [items[1], items[2]])
        XCTAssertFalse(fm.fileExists(atPath: files[0].path))
        XCTAssertTrue(fm.fileExists(atPath: folder.appendingPathComponent("nested").path))
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent("ok")), Data([1]))
        XCTAssertEqual(try Data(contentsOf: conflict), Data([2]))
        XCTAssertEqual(try Data(contentsOf: files[1]), Data([1]))
        XCTAssertEqual(try Data(contentsOf: files[2]), Data([3]))
    }

    @MainActor func testMenuSymbolsAndRenameKeepPreferenceKeys() throws {
        let app = FinderAX(AXUIElementCreateApplication(getpid()))
        let controller = FinderMenuController()
        for scene in FinderScene.allCases {
            let menu = NSMenu()
            let entries = FinderNativeEntry.templates(scene, owner: app)
            _ = controller.populate(menu, entries: entries, tools: nil, scene: scene, policy: .init())
            for key in scene.defaults {
                XCTAssertNotEqual(FinderMenuSymbols.symbol(key), "puzzlepiece.extension", key)
                XCTAssertNotNil(NSImage(systemSymbolName: FinderMenuSymbols.symbol(key), accessibilityDescription: nil), key)
            }
            let rows = menu.items + menu.items.compactMap(\.submenu).flatMap(\.items)
            if scene != .background {
                let rename = try XCTUnwrap(entries.first { $0.descriptor.identifier == "cmdRename:" })
                XCTAssertEqual(rename.choice.id, "重新命名")
                XCTAssertEqual(FinderMenuPolicy.category("重命名"), rename.choice.id)
                XCTAssertTrue(rows.contains { $0.title == rename.choice.displayTitle })
            }
            FinderMenuController.applyIcons(to: menu)
            XCTAssertTrue(rows.allSatisfy { $0.isSeparatorItem || $0.image != nil })
        }
    }

    func testMovingRightClickKeepsPressTargetUntilSustainedDrag() {
        let origin = CGPoint(x: -100, y: 50)
        var press = FinderMenuController.RightPress(origin: origin, timestamp: 1_000_000)
        for distance: CGFloat in [0, 1, 6, -26, 80, 120, 400] {
            press.drag(to: CGPoint(x: origin.x + distance, y: 50), at: 300_000_000)
            XCTAssertFalse(press.dragged)
            XCTAssertEqual(press.origin, origin)
        }
        press.drag(to: origin, at: 800_000_000)
        XCTAssertFalse(press.dragged)
        press.drag(to: CGPoint(x: -88, y: 50), at: 810_000_000)
        XCTAssertFalse(press.dragged)
        press.drag(to: CGPoint(x: -87, y: 50), at: 820_000_000)
        XCTAssertTrue(press.dragged)
        press.drag(to: origin, at: 850_000_000)
        XCTAssertTrue(press.dragged)
    }

    @MainActor func testBackgroundTrackingSwitchesCommandAndLabelTogether() {
        let base = NSMenuItem(title: "制作副本", action: nil, keyEquivalent: "")
        let original = FinderMenuSymbols.image("制作副本")
        base.image = original
        base.tag = 3
        let alternate = NSMenuItem(title: "精确复制", action: nil, keyEquivalent: "")
        alternate.keyEquivalentModifierMask = [.shift, .option]
        alternate.image = FinderMenuSymbols.image("精确复制")
        alternate.tag = 4
        let row = FinderMenuController.AlternateRow(base: base, alternate: alternate)
        row.update(.option)
        XCTAssertEqual(base.tag, 3)
        row.update([.shift, .option])
        XCTAssertEqual(base.tag, 4)
        XCTAssertEqual(base.title, "精确复制")
        XCTAssertTrue(base.image === alternate.image)
        row.update([])
        XCTAssertEqual(base.tag, 3)
        XCTAssertEqual(base.title, "制作副本")
        XCTAssertTrue(base.image === original)
    }

    @MainActor func testTemplateAlternatesShareRowsAndRespectHiddenPreferences() throws {
        let controller = FinderMenuController()
        let app = FinderAX(AXUIElementCreateApplication(getpid()))
        let entries = FinderNativeEntry.templates(.folder, owner: app)
        let menu = NSMenu()
        _ = controller.populate(menu, entries: entries, tools: nil, scene: .folder, policy: .init())
        let alternates = menu.items.filter(\.isAlternate)
        XCTAssertEqual(alternates.count, 7)
        let flat = NSMenu()
        for item in menu.items where !item.isAlternate {
            flat.addItem(item.isSeparatorItem ? .separator() : NSMenuItem(title: item.title, action: nil, keyEquivalent: ""))
        }
        XCTAssertEqual(FinderMenuController.trackingSize(menu).height, flat.size.height, accuracy: 1)
        XCTAssertEqual(alternates.filter { $0.keyEquivalentModifierMask == [.option, .shift] }.count, 2)
        XCTAssertEqual(alternates.filter { $0.keyEquivalentModifierMask == [.option] }.count, 5)
        XCTAssertEqual(menu.items.last?.submenu?.numberOfItems, 5)
        XCTAssertFalse(menu.items.first?.isSeparatorItem ?? true)
        var policy = FinderMenuPolicy()
        policy.set("制作副本", in: .folder, shown: false)
        policy.set("精确粘贴项目", in: .folder, shown: false)
        let filtered = NSMenu()
        _ = controller.populate(filtered, entries: entries, tools: nil, scene: .folder, policy: policy)
        XCTAssertFalse(filtered.items.contains { $0.isAlternate && $0.keyEquivalentModifierMask.contains(.shift) })
        let duplicate = try XCTUnwrap(entries.first { $0.descriptor.identifier == "cmdDuplicate:" }?.alternate)
        XCTAssertEqual(duplicate.eventFlags, [.maskAlternate, .maskShift])
        XCTAssertEqual(duplicate.descriptor.identifier, "cmdDuplicateExactly:")
    }

    @MainActor func testExtensionsExcludeSelfAmbiguityAndPersistOnlyOpaquePreferences() throws {
        let app = FinderAX(AXUIElementCreateApplication(getpid()))
        func entry(_ title: String, _ selector: String = "executePlugInCommand:") -> FinderNativeEntry {
            .init(descriptor: .init(title: title, identifier: selector, enabled: true, checked: false,
                                    submenu: nil, role: "AXMenuItem"), element: app)
        }
        var services = entry("服务", "")
        services.children = [entry("发送给工具", "_processRequest:"), entry("OneBoard 文件操作…", "_processRequest:")]
        let entries = [entry("工具"), entry("重复"), entry("重复"), entry("复制文件路径"), services]
        let choices = FinderMenuController.extensions(in: entries, excluding: ["复制文件路径"])
        XCTAssertEqual(choices.map(\.label), ["工具", "发送给工具"])
        XCTAssertTrue(choices.allSatisfy(\.isExtension))
        XCTAssertTrue(choices.last?.service == true)
        var expected = entry("重复").descriptor
        expected.role = "FinderExtensionTemplate"
        let command = FinderNativeEntry(descriptor: expected, element: app)
        XCTAssertNil(command.resolveCommand(in: entries, original: []))
        XCTAssertNil(command.resolveCommand(in: [entry("重复", "_processRequest:")], original: []))
        let suite = "FinderMenuTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let keys = choices.map(\.id)
        var policy = FinderMenuPolicy()
        policy.move(keys[1], to: keys[0], scene: .folder, keys: keys)
        policy.groupExtensions = false
        policy.set(keys[0], in: .folder, shown: false)
        policy.save(defaults)
        let loaded = FinderMenuPolicy.load(defaults)
        XCTAssertFalse(loaded.groupExtensions)
        XCTAssertEqual(loaded.sorted(keys, scene: .folder, id: { $0 }), Array(keys.reversed()))
        XCTAssertFalse(loaded.shows(keys[0], in: .folder))
        XCTAssertTrue(loaded.shows(keys[0], in: .file))
        XCTAssertFalse(String(describing: defaults.persistentDomain(forName: suite)).contains("工具"))
    }

    @MainActor func testPopupFitsAboveDockOnSecondaryScreen() {
        let frame = CGRect(x: -1440, y: 80, width: 1440, height: 790)
        let size = CGSize(width: 220, height: 520)
        let anchor = FinderMenuController.popupAnchor(.init(x: -10, y: 90), size: size, frame: frame)
        XCTAssertTrue(frame.contains(CGRect(x: anchor.x, y: anchor.y - size.height, width: size.width, height: size.height)))
        let point = CGPoint(x: -800, y: 780)
        XCTAssertEqual(FinderMenuController.popupAnchor(point, size: size, frame: frame), point)
    }

    func testTemplateCommandsRequireUniqueFinderSelectors() throws {
        let owner = FinderAX(AXUIElementCreateSystemWide())
        for scene in FinderScene.allCases {
            let entries = FinderNativeEntry.templates(scene, owner: owner)
            XCTAssertEqual(entries.map { $0.choice.id }, scene.defaults)
            let command = try XCTUnwrap(entries.first)
            var actual = command.descriptor
            actual.title = "Localized"
            let candidate = FinderNativeEntry(descriptor: actual, element: owner)
            XCTAssertNotNil(command.resolveCommand(in: [candidate], original: entries))
            XCTAssertNil(command.resolveCommand(in: [candidate, candidate], original: entries))
            actual.title = command.descriptor.title
            actual.identifier = "executePlugInCommand:"
            XCTAssertNil(command.resolveCommand(in: [.init(descriptor: actual, element: owner)], original: entries))
        }
    }

    @MainActor func testAlternateCommandsAndNormalDuplicates() {
        XCTAssertTrue(FinderMenuController.isAlternate(previous: "压缩“目录”", title: "压缩“目录”", identifier: "cmdArchiveWithOptions:"))
        XCTAssertFalse(FinderMenuController.isAlternate(previous: "操作", title: "操作", identifier: "executePlugInCommand:"))
    }

    @MainActor func testFinderAlternatesAndIndependentOpenActions() {
        XCTAssertEqual(FinderMenuPolicy.category("Open in New Tab"), "在新标签页中打开")
        XCTAssertNotEqual(FinderMenuPolicy.category("在新标签页中打开"), FinderMenuPolicy.category("在新窗口中打开"))
        XCTAssertEqual(FinderMenuPolicy.category("移除下载"), "移除下载项")
        XCTAssertTrue(FinderMenuController.isAlternate(previous: "拷贝", title: "将“样本”拷贝为路径名称", identifier: "cmdCopyAsPathname:"))
        XCTAssertTrue(FinderMenuController.isAlternate(previous: "快速查看", title: "幻灯片放映“样本”", identifier: "cmdSlideshow:"))
        XCTAssertFalse(FinderMenuController.isAlternate(previous: "服务", title: "其他", identifier: "cmdSlideshow:"))
    }

    func testDuplicateDeviceCommandsRequireSameSectionOrder() {
        func item(_ name: String, _ pid: pid_t) -> FinderNativeEntry {
            let info = FinderAX.Descriptor(title: name, identifier: "importFromDevice:", enabled: true,
                                           checked: false, submenu: nil, role: "AXMenuItem")
            return FinderNativeEntry(descriptor: info, element: FinderAX(AXUIElementCreateApplication(pid)))
        }
        let original = [item("A", 101), item("拍照", 102), item("B", 103), item("拍照", 104)]
        let current = [item("A", 201), item("拍照", 202), item("B", 203), item("拍照", 204)]
        let picked = original[3]
        XCTAssertTrue(picked.resolved(in: current, original: original)?.element.matches(current[3].element) == true)
        XCTAssertNil(picked.resolved(in: [current[2], current[3], current[0], current[1]], original: original))
        XCTAssertNil(picked.resolved(in: Array(current.prefix(2)), original: original))
        XCTAssertNil(picked.resolved(in: [], original: original))
    }

    @MainActor func testNativeMenusAndSubmenusKeepActionsAndFilterEveryScene() throws {
        let controller = FinderMenuController()
        let app = FinderAX(AXUIElementCreateApplication(getpid()))
        func entry(_ title: String, _ id: String = "", children: [FinderNativeEntry] = [],
                   enabled: Bool = true, checked: Bool = false) -> FinderNativeEntry {
            .init(descriptor: .init(title: title, identifier: id, enabled: enabled, checked: checked,
                                    submenu: nil, role: "AXMenuItem"), element: app, children: children)
        }
        let nested = [
            "标签": [entry("添加红色标签"), entry("自定义文件夹…")],
            "快速操作": [entry("自定义…")],
            "从 iPhone 或 iPad 导入": [entry("设备", enabled: false), entry("拍照"), entry("扫描文稿")],
            "服务": [entry("第三方操作"), entry("OneBoard 文件操作…")],
            "显示": [entry("图标", checked: true), entry("列表")],
            "排序方式": [entry("无"), entry("吸附到网格"), entry("名称"), entry("大小")],
            "整理方式": [entry("名称"), entry("种类"), entry("大小")],
            "打开方式": [entry("文本编辑"), entry("其他…")]
        ]
        for scene in FinderScene.allCases {
            let names = scene.defaults + ["现在下载", "移除下载项", "保留下载", "第三方扩展"]
            let entries = names.map { entry($0, children: nested[$0] ?? []) }
            let menu = NSMenu()
            menu.autoenablesItems = false
            let choices = controller.populate(menu, entries: entries, tools: nil, scene: scene, policy: .init())
            XCTAssertEqual(menu.items.map(\.title), names)
            XCTAssertEqual(choices.count, names.count)
            for (choice, item) in zip(choices, menu.items) {
                XCTAssertTrue(item.target === controller)
                if let children = nested[item.title] {
                    let submenu = try XCTUnwrap(item.submenu)
                    let commands = children.filter { !$0.isService }
                    XCTAssertEqual(submenu.items.map(\.title), commands.map(\.descriptor.title))
                    XCTAssertEqual(submenu.items.map(\.isEnabled), commands.map(\.descriptor.enabled))
                    XCTAssertEqual(submenu.items.map { $0.state == .on }, commands.map(\.descriptor.checked))
                } else { XCTAssertNotNil(item.action) }
                var policy = FinderMenuPolicy()
                policy.set(choice.id, in: scene, shown: false)
                let filtered = NSMenu()
                _ = controller.populate(filtered, entries: entries, tools: nil, scene: scene, policy: policy)
                XCTAssertEqual(filtered.items.map(\.title), names.filter { $0 != item.title })
            }
        }
    }

    func testVisibilityFlagRoundTripWithoutFollowingLinks() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let path = root.appendingPathComponent("sample.txt")
        let link = root.appendingPathComponent("shortcut")
        try Data("test".utf8).write(to: path)
        try fm.createSymbolicLink(at: link, withDestinationURL: path)
        XCTAssertThrowsError(try FinderFileVisibility.setHidden(true, at: link))
        XCTAssertThrowsError(try FinderFileVisibility.setHidden(true, at: root.appendingPathComponent(".dotfile")))
        for hidden in [true, false] {
            try FinderFileVisibility.setHidden(hidden, at: path)
            var attributes = stat()
            XCTAssertEqual(lstat(path.path, &attributes), 0)
            XCTAssertEqual(attributes.st_flags & UInt32(UF_HIDDEN) != 0, hidden)
            let freshURL = URL(fileURLWithPath: path.path, isDirectory: false)
            XCTAssertEqual(try freshURL.resourceValues(forKeys: [.isHiddenKey]).isHidden, hidden)
            XCTAssertEqual(try Data(contentsOf: path), Data("test".utf8))
        }
    }

    @MainActor func testNewFolderUsesFinderWindowWithoutGuessingCloudPath() {
        let command = "cmdNewFolderAtMouseLocation:"
        let shortcut = FinderMenuController.shortcut(command, background: true)
        XCTAssertEqual(shortcut?.key, 45)
        XCTAssertEqual(shortcut?.flags, [.maskCommand, .maskShift])
        XCTAssertNil(FinderMenuController.shortcut(command))
        XCTAssertNil(FinderMenuController.shortcut(command, background: true, desktop: true))
        let matches = FinderMenuController.sameFolderTarget
        let cloud = URL(fileURLWithPath: "/Users/sample/Library/Mobile Documents/com~apple~CloudDocs/", isDirectory: true)
        XCTAssertTrue(matches(cloud, cloud, nil, "iCloud云盘"))
        XCTAssertFalse(matches(cloud, cloud.appendingPathComponent("other"), nil, "iCloud云盘"))
        XCTAssertFalse(matches(cloud, nil, nil, "iCloud云盘"))
        XCTAssertTrue(matches(nil, nil, "iCloud云盘", "iCloud云盘"))
        XCTAssertFalse(matches(nil, nil, "iCloud云盘", "下载"))
        XCTAssertFalse(matches(nil, nil, "", ""))
        XCTAssertFalse(matches(nil, cloud, "iCloud云盘", "iCloud云盘"))
    }

    func testCloudContextUsesActualSelection() {
        let cloud = URL(fileURLWithPath: "/Users/sample/Library/Mobile Documents/com~apple~CloudDocs/", isDirectory: true)
        let folder = cloud.appendingPathComponent("目录.zip", isDirectory: true)
        let zip = cloud.appendingPathComponent("文档.ZIP", isDirectory: false)
        let text = cloud.appendingPathComponent("说明.md", isDirectory: false)
        XCTAssertEqual(FinderScene(.init(targetedURL: cloud, selectedItemURLs: [zip], location: .background)), .background)
        XCTAssertEqual(FinderScene(.init(targetedURL: nil, selectedItemURLs: [zip])), .archive)
        XCTAssertEqual(FinderScene(.init(targetedURL: cloud, selectedItemURLs: [folder])), .folder)
        XCTAssertEqual(FinderScene(.init(targetedURL: nil, selectedItemURLs: [text, zip])), .file)
    }

    func testOriginalCommandsDefaultVisibleAndHiddenPerScene() throws {
        let id = "FinderMenuTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: id))
        defer { defaults.removePersistentDomain(forName: id) }
        var policy = FinderMenuPolicy.load(defaults)
        XCTAssertFalse(policy.enabled)
        XCTAssertTrue(policy.visibilityCommand)
        for scene in FinderScene.allCases {
            for command in scene.defaults { XCTAssertTrue(policy.shows(command, in: scene)) }
        }
        policy.enabled = true
        policy.visibilityCommand = false
        policy.set("压缩", in: .archive, shown: false)
        policy.save(defaults)
        let saved = FinderMenuPolicy.load(defaults)
        XCTAssertTrue(saved.enabled)
        XCTAssertFalse(saved.visibilityCommand)
        XCTAssertTrue(saved.shows("压缩", in: .folder))
        XCTAssertFalse(saved.shows("压缩", in: .archive))
        XCTAssertTrue(saved.shows("thirdParty", in: .archive))
    }

    func testLegacyVisibilityCanBeRestoredPerCommandAndScene() throws {
        let id = "FinderMenuTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: id))
        defer { defaults.removePersistentDomain(forName: id) }
        defaults.set(false, forKey: FinderMenuPolicy.visibilityKey)
        var policy = FinderMenuPolicy.load(defaults)
        policy.set(FinderMenuPolicy.visibilityID, in: .file, shown: true)
        policy.save(defaults)
        let restored = FinderMenuPolicy.load(defaults)
        XCTAssertTrue(restored.shows(FinderMenuPolicy.visibilityID, in: .file))
        XCTAssertFalse(restored.shows(FinderMenuPolicy.selectionID, in: .file))
        XCTAssertFalse(restored.shows(FinderMenuPolicy.visibilityID, in: .background))
    }

    func testDynamicTitlesAndAlternateCommands() {
        XCTAssertEqual(FinderMenuPolicy.category("压缩“测试.zip”"), "压缩")
        XCTAssertEqual(FinderMenuPolicy.category("Compress 3 Items"), "压缩")
        XCTAssertEqual(FinderMenuPolicy.category("从iPhone或iPad导入"), "从 iPhone 或 iPad 导入")
        XCTAssertEqual(FinderMenuPolicy.category("显示检查器"), "显示简介")
        XCTAssertEqual(FinderMenuPolicy.category("制作替身"), "制作替身")
        XCTAssertNil(FinderMenuPolicy.category("压缩为「示例.zip」"))
        XCTAssertNil(FinderMenuPolicy.category("复制文件路径"))
    }

    func testMenuBarFallbackOnlyMatchesEquivalentNativeCommands() {
        func descriptor(_ label: String, _ id: String = "", _ enabled: Bool = true) -> FinderAX.Descriptor {
            .init(title: label, identifier: id, enabled: enabled, checked: false, submenu: nil, role: "AXMenuItem")
        }
        let tab = descriptor("在新标签页中打开", "cmdOpenInNewTab:")
        XCTAssertTrue(FinderAX.barTitleMatches(tab, candidate: descriptor("在新标签页中打开")))
        XCTAssertFalse(FinderAX.barTitleMatches(tab, candidate: descriptor("在新窗口中打开并关闭旧窗口")))
        XCTAssertFalse(FinderAX.barTitleMatches(tab, candidate: descriptor(tab.title, "", false)))
        XCTAssertFalse(FinderAX.barTitleMatches(tab, candidate: descriptor(tab.title, "other:")))
        XCTAssertFalse(FinderAX.barTitleMatches(descriptor(tab.title, "executePlugInCommand:"), candidate: descriptor(tab.title)))
        XCTAssertFalse(FinderAX.barTitleMatches(descriptor("移到废纸篓", "cmdMoveToTrash:"), candidate: descriptor("移到废纸篓")))
        XCTAssertTrue(FinderAX.barTitleMatches(descriptor("压缩“样本”", "cmdArchive:"), candidate: descriptor("压缩")))
    }

    func testCleanUpDoesNotChangeSortPreferences() {
        var policy = FinderMenuPolicy()
        let actions = ["Sort By", "Clean Up", "Clean Up By"].map { FinderMenuPolicy.identity(title: $0, identifier: "") }
        XCTAssertEqual(actions, ["排序方式", "整理", "整理方式"])
        for command in actions { XCTAssertTrue(FinderScene.background.defaults.contains(command)) }
        policy.set("整理", in: .background, shown: false)
        XCTAssertTrue(policy.shows("整理方式", in: .background))
        policy.set("整理方式", in: .background, shown: false)
        XCTAssertFalse(policy.shows("整理", in: .background))
        XCTAssertTrue(policy.shows("排序方式", in: .background))
    }

    func testUnknownExtensionsDoNotExposeNamesInKeys() {
        let a = FinderMenuPolicy.identity(title: "工具 A", identifier: "executePlugInCommand:")
        let b = FinderMenuPolicy.identity(title: "工具 B", identifier: "executePlugInCommand:")
        XCTAssertNotEqual(a, b)
        XCTAssertFalse(a.contains("工具"))
        XCTAssertEqual(FinderMenuPolicy.identity(title: "操作 A", identifier: "sameAction:"),
                       FinderMenuPolicy.identity(title: "操作 B", identifier: "sameAction:"))
    }

    func testMoveAcrossGroupsIncludesVisibilityAndKeepsAlternateWithParent() throws {
        let suite = "FinderOrderTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var policy = FinderMenuPolicy()
        let keys = ["制作副本", "精确复制", "服务", FinderMenuPolicy.visibilityID, "extension.a", "extension.b"]
        policy.move("服务", to: "制作副本", scene: .file, keys: keys)
        XCTAssertFalse(policy.nested("服务", in: .file))
        XCTAssertTrue(policy.nested("服务", in: .folder))
        policy.move("精确复制", to: FinderMenuPolicy.visibilityID, scene: .file, keys: keys)
        policy.move("extension.b", to: "extension.a", scene: .file, keys: keys)
        policy.save(defaults)
        var saved = FinderMenuPolicy.load(defaults)
        XCTAssertEqual(saved.sorted(["服务", "制作副本", FinderMenuPolicy.visibilityID], scene: .file, id: { $0 }),
                       ["服务", FinderMenuPolicy.visibilityID, "制作副本"])
        XCTAssertFalse(saved.nested("服务", in: .file))
        saved.reset(.file, extensions: false)
        XCTAssertTrue(saved.nested("服务", in: .file))
        XCTAssertEqual(saved.order["file"], ["extension.b", "extension.a"])
    }

    @MainActor func testRegistrationChangesInvalidateOnceAndKeepDynamicCommands() throws {
        let suite = "FinderRegistration." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let catalog = FinderMenuCatalog(defaults: defaults)
        let context = FinderMenuContext(targetedURL: nil, selectedItemURLs: [
            URL(fileURLWithPath: "/example/data.txt", isDirectory: false)
        ])
        let plugin = FinderMenuChoice(id: "extension.example", label: "Open in Editor")
        let first = "+    org.example.tool(1.0)"
        let second = "     org.example.sync(2.0)"
        let digest = FinderMenuCatalog.registrationDigest
        XCTAssertTrue(catalog.updateRegistrations(digest(first)))
        catalog.recordExtensions([plugin], context: context)
        XCTAssertFalse(catalog.updateRegistrations(digest("unexpected output")))
        XCTAssertFalse(catalog.needsDiscovery(.file))
        XCTAssertTrue(catalog.updateRegistrations(digest(first + "\n" + second)))
        XCTAssertTrue(catalog.needsDiscovery(.file))
        XCTAssertEqual(catalog.extensions[.file], [plugin])
        let restored = FinderMenuCatalog(defaults: defaults)
        XCTAssertFalse(restored.updateRegistrations(digest(second + "\n" + first)))
        XCTAssertTrue(restored.updateRegistrations(digest(first + "\n+    org.example.sync(2.0)")))
        XCTAssertTrue(restored.updateRegistrations(digest(first)))
        XCTAssertTrue(restored.updateRegistrations(digest("")))
        XCTAssertFalse(restored.updateRegistrations(nil))
    }

    @MainActor func testSilentServicesRefreshWithoutLosingFinderSyncCommands() throws {
        let suite = "FinderSilentTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let context = FinderMenuContext(targetedURL: nil, selectedItemURLs: [
            URL(fileURLWithPath: "/example/Document.txt", isDirectory: false)
        ])
        let owner = FinderAX(AXUIElementCreateSystemWide())
        func service(_ title: String, enabled: Bool = true) -> FinderNativeEntry {
            .init(descriptor: .init(title: title, identifier: "_processRequest:", enabled: enabled,
                  checked: false, submenu: nil, role: "AXMenuItem"), element: owner)
        }
        let services = FinderMenuController.serviceChoices([
            service("Global"), service("OneBoard 文件操作…"), service("Disabled", enabled: false),
            service("Duplicate"), service("Duplicate"), service("Open in Tool")
        ], excluding: ["Global"])
        XCTAssertEqual(services.map(\.label), ["Open in Tool"])
        let catalog = FinderMenuCatalog(defaults: defaults)
        catalog.recordServices(services, context: context)
        XCTAssertTrue(catalog.needsDiscovery(.file))
        XCTAssertEqual(catalog.extensions[.file], services)
        let plugin = FinderMenuChoice(id: "extension.plugin", label: "Plugin")
        catalog.recordExtensions([plugin], context: context)
        catalog.invalidateExtensions()
        catalog.recordServices(services, context: context)
        XCTAssertEqual(catalog.extensions[.file], [plugin] + services)
        XCTAssertTrue(catalog.needsDiscovery(.file))
        catalog.recordServices([], context: context)
        XCTAssertEqual(FinderMenuCatalog(defaults: defaults).extensions[.file], [plugin])
        XCTAssertNil(catalog.extensions[.background])
    }

    @MainActor func testExtensionRegistrySurvivesRestartAndUpdatesOnlyChangedScene() throws {
        let suite = "FinderRegistryTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let context = FinderMenuContext(targetedURL: nil, selectedItemURLs: [
            URL(fileURLWithPath: "/example/PrivateDocument.txt", isDirectory: false)
        ])
        let catalog = FinderMenuCatalog(defaults: defaults)
        XCTAssertTrue(catalog.needsDiscovery(.file))
        let action = FinderMenuChoice(id: "extension.test", label: "Open in Editor", service: true)
        catalog.recordExtensions([action, action, .init(id: "extension.name", label: "Share PrivateDocument"),
                                  .init(id: "extension.path", label: "Open /example/file")], context: context)
        catalog.clear()
        let restored = FinderMenuCatalog(defaults: defaults)
        XCTAssertEqual(restored.extensions[.file], [action])
        XCTAssertFalse(restored.needsDiscovery(.file))
        XCTAssertTrue(restored.needsDiscovery(.folder))
        restored.invalidateExtensions()
        let pending = FinderMenuCatalog(defaults: defaults)
        XCTAssertTrue(pending.needsDiscovery(.file))
        XCTAssertEqual(pending.extensions[.file], [action])
        pending.recordExtensions([], context: context)
        let empty = FinderMenuCatalog(defaults: defaults)
        XCTAssertFalse(empty.needsDiscovery(.file))
        XCTAssertEqual(empty.extensions[.file], [])
        let large = (0..<60).map { FinderMenuChoice(id: "extension.\($0)", label: "Item \($0)") }
        empty.recordExtensions(large, context: context)
        XCTAssertEqual(empty.extensions[.file]?.count, 48)
    }

    @MainActor func testCatalogDeduplicationLimitAndCleanup() {
        let model = FinderMenuCatalog()
        let commands = (0..<140).map { FinderMenuChoice(id: String($0), label: "test") }
        model.record(commands + commands, scene: .archive)
        XCTAssertEqual(model.samples[.archive]?.count, 128)
        model.record([commands[0], commands[0]], scene: .archive)
        XCTAssertEqual(model.samples[.archive]?.count, 1)
        model.clear()
        XCTAssertTrue(model.samples.isEmpty)
    }
}

extension FinderCustomMenuTests {
    func testTrashEditsAreIsolatedAndSurviveRelaunch() throws {
        let name = "com.oneboard.tests.trash." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        var regular = FinderMenuPolicy()
        regular.set("打开", in: .file, shown: false)
        var trash = regular.forTrash(.file)
        XCTAssertFalse(trash.shows("打开", in: .file))
        trash.set("打开", in: .file, shown: true)
        trash.set("显示简介", in: .file, shown: false)
        trash.setNested("拷贝", in: .file, nested: true)
        regular.updateTrash(.file, from: trash)
        regular.save(defaults)
        let saved = FinderMenuPolicy.load(defaults)
        XCTAssertFalse(saved.shows("打开", in: .file))
        XCTAssertTrue(saved.shows("显示简介", in: .file))
        XCTAssertFalse(saved.nested("拷贝", in: .file))
        XCTAssertTrue(saved.forTrash(.background).shows("显示简介", in: .background))
        XCTAssertTrue(saved.forTrash(.file).shows("打开", in: .file))
        XCTAssertFalse(saved.forTrash(.folder).shows("显示简介", in: .folder))
        XCTAssertTrue(saved.forTrash(.archive).nested("拷贝", in: .archive))
    }
}

extension FinderCustomMenuTests {
    @MainActor func testFinderRuntimeOnlyOneOwnerDuringUpgradeFailureAndDisable() {
        var local = true
        var external = false
        var events = 0
        func refresh(_ enabled: Bool, _ candidate: Bool, success: Bool = true) {
            let selected = FinderMenuRuntime.route(enabled: enabled, candidate: candidate, wasExternal: external,
                stopLocal: { local = false }, disconnect: { external = false },
                connect: { XCTAssertFalse(local); external = true; return success },
                startLocal: { XCTAssertFalse(external); local = true })
            XCTAssertEqual(selected, external)
            XCTAssertEqual((local ? 1 : 0) + (external ? 1 : 0), enabled ? 1 : 0)
            if local { events += 1 }
            if external { events += 1 }
        }
        refresh(true, false)
        refresh(true, true)
        refresh(true, true)
        refresh(true, true, success: false)
        refresh(false, true)
        refresh(true, true)
        refresh(true, false)
        XCTAssertEqual(events, 6)
    }

    @MainActor func testFinderLifecyclePreservesBuiltinPreferencesAndSingleDescriptor() throws {
        let suite = "finder.migration." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let id = OneBoardPluginID.finderEnhancements
        let descriptor = OneBoardPluginDescriptor(id: id, displayName: "Finder", isCore: false)
        let registry = FeaturePluginRegistry(userDefaults: defaults)
        registry.registerDescriptor(descriptor)
        var starts = 0, stops = 0
        registry.registerDescriptor(descriptor, onEnable: { starts += 1 }, onDisable: { stops += 1 })
        registry.startEnabledPlugins()
        registry.startEnabledPlugins()
        XCTAssertEqual(starts, 1)
        XCTAssertEqual(registry.registeredPluginIDs.filter { $0 == id }.count, 1)
        var menu = FinderMenuPolicy()
        menu.enabled = true
        menu.order["file"] = ["拷贝", "打开"]
        menu.setNested("拷贝", in: .file, nested: true)
        menu.set("显示简介", in: .file, shown: false)
        menu.save(defaults)
        var files = FinderContextMenuSettings()
        files.enabledFileTypes = ["md", "swift"]
        files.save(to: defaults)
        XCTAssertTrue(registry.disable(id))
        XCTAssertEqual(stops, 1)
        XCTAssertFalse(FeaturePluginRegistry(userDefaults: defaults).isEnabled(id))
        XCTAssertTrue(registry.enable(id))
        XCTAssertEqual(starts, 2)
        XCTAssertTrue(registry.uninstallBuiltin(id))
        let restarted = FeaturePluginRegistry(userDefaults: defaults)
        restarted.registerDescriptor(descriptor)
        XCTAssertFalse(restarted.isActive(id))
        XCTAssertEqual(FinderMenuPolicy.load(defaults).order, menu.order)
        XCTAssertTrue(FinderMenuPolicy.load(defaults).nested("拷贝", in: .file))
        XCTAssertFalse(FinderMenuPolicy.load(defaults).shows("显示简介", in: .file))
        XCTAssertEqual(FinderContextMenuSettings.load(from: defaults).enabledFileTypes, ["md", "swift"])
    }
}

extension FinderCustomMenuTests {
    @MainActor func testSignedFinderBundleEditorAndRestart() throws {
        guard let path = ProcessInfo.processInfo.environment["ONEBOARD_TEST_FINDER_PACKAGE"] else {
            throw XCTSkip("Provide a signed Finder package for integration testing")
        }
        let dir = URL(fileURLWithPath: path, isDirectory: true)
        XCTAssertThrowsError(try OneBoardPluginManifestValidator.loadAndValidate(from: dir, currentHostVersion: "1.0.32"))
        let manifest = try OneBoardPluginManifestValidator.loadAndValidate(from: dir, currentHostVersion: "1.0.33")
        XCTAssertEqual(manifest.id, OneBoardPluginID.finderEnhancements)
        let runtime = NativeBundlePluginRuntime(manifest: manifest, bundleURL: dir.appendingPathComponent(manifest.entry))
        try runtime.activate()
        defer { runtime.deactivate() }
        XCTAssertEqual(runtime.performAction("finder.protocol"), "1")
        XCTAssertNil(runtime.performAction("finder.connect.v1", payloadJSON: "[]"))
        for slot in ["finder.menu", "finder.menu.trash"] {
            let editor = try XCTUnwrap(runtime.makeSettingsViewController(forSlot: slot))
            editor.view.frame = NSRect(x: 0, y: 0, width: 760, height: 600)
            editor.view.layoutSubtreeIfNeeded()
            XCTAssertGreaterThan(editor.view.fittingSize.height, 0)
        }
        XCTAssertNil(runtime.makeSettingsViewController(forSlot: "unknown"))
        runtime.deactivate()
        XCTAssertNil(runtime.performAction("finder.protocol"))
        XCTAssertNil(runtime.makeSettingsViewController(forSlot: "finder.menu"))
        try runtime.activate()
        XCTAssertEqual(runtime.performAction("finder.protocol"), "1")
    }
}

extension FinderCustomMenuTests {
    @MainActor func testMissingOrInvalidFinderPackageLeavesCompatibilityProviderAvailable() throws {
        let name = "finder.fallback." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(name, isDirectory: true)
        defer {
            defaults.removePersistentDomain(forName: name)
            try? FileManager.default.removeItem(at: root)
        }
        let id = OneBoardPluginID.finderEnhancements
        let registry = FeaturePluginRegistry(userDefaults: defaults)
        registry.registerDescriptor(.init(id: id, displayName: "Finder", isCore: false))
        let store = InstalledPluginStore(pluginsRootURL: root, registry: registry, userDefaults: defaults)
        store.bootstrap()
        XCTAssertTrue(registry.isActive(id))
        XCTAssertNil(store.performAction(forPluginID: id, action: "finder.protocol"))
        let folder = root.appendingPathComponent(id, isDirectory: true)
        let manifest = OneBoardPluginManifest(id: id, name: "Finder", version: "1.0.0",
                                              kind: .nativeBundle, entry: "Invalid.bundle")
        try FileManager.default.createDirectory(at: folder.appendingPathComponent(manifest.entry),
                                                withIntermediateDirectories: true)
        try JSONEncoder().encode(manifest).write(to: folder.appendingPathComponent("manifest.json"))
        store.bootstrap()
        XCTAssertNotNil(store.installedPlugins.first?.lastError)
        XCTAssertNil(store.performAction(forPluginID: id, action: "finder.protocol"))
        XCTAssertTrue(registry.isActive(id))
        XCTAssertEqual(registry.registeredPluginIDs, [id])
    }

    @MainActor func testEjectCategorySymbolAndMenuPlacement() throws {
        for title in ["推出", "Eject", "推出“AstrBot”", "Eject \"AstrBot\"", "推出 2 个磁盘", "Eject 2 Disks"] {
            XCTAssertEqual(FinderMenuPolicy.category(title), "推出", title)
        }
        XCTAssertEqual(FinderMenuSymbols.symbol("推出"), "eject")
        XCTAssertNotNil(NSImage(systemSymbolName: "eject", accessibilityDescription: nil))

        let owner = FinderAX(AXUIElementCreateApplication(getpid()))
        let controller = FinderMenuController()
        let entries = FinderNativeEntry.templates(.folder, owner: owner)
        let single = [FinderAX.EjectableVolume(url: URL(fileURLWithPath: "/Volumes/AstrBot", isDirectory: true), name: "AstrBot")]

        let singleMenu = NSMenu()
        _ = controller.populate(singleMenu, entries: entries, tools: nil, scene: .folder, policy: .init(), ejectableVolumes: single)
        let expectedSingleTitle = L10n.format("推出“%@”", "AstrBot")
        let ejectIndex = try XCTUnwrap(singleMenu.items.firstIndex { $0.title == expectedSingleTitle })
        let ejectItem = singleMenu.items[ejectIndex]
        XCTAssertEqual(ejectItem.action.map(NSStringFromSelector), "ejectSelection:")
        XCTAssertNotNil(ejectItem.image)
        XCTAssertTrue(ejectIndex > 0 && singleMenu.items[ejectIndex - 1].isSeparatorItem)
        XCTAssertTrue(ejectIndex + 1 < singleMenu.items.count && singleMenu.items[ejectIndex + 1].isSeparatorItem)
        let openIndex = try XCTUnwrap(singleMenu.items.firstIndex { $0.title == L10n.tr("在新标签页中打开") })
        XCTAssertGreaterThan(ejectIndex, openIndex)
        XCTAssertNil(singleMenu.item(withTitle: L10n.tr("移到废纸篓")))
        XCTAssertNil(singleMenu.item(withTitle: L10n.tr("剪切")))

        let multiple = single + [FinderAX.EjectableVolume(url: URL(fileURLWithPath: "/Volumes/USB", isDirectory: true), name: "USB")]
        let multiMenu = NSMenu()
        _ = controller.populate(multiMenu, entries: entries, tools: nil, scene: .folder, policy: .init(), ejectableVolumes: multiple)
        XCTAssertNotNil(multiMenu.item(withTitle: L10n.format("推出 %@ 个磁盘", "2")))

        var hideOpenPolicy = FinderMenuPolicy()
        hideOpenPolicy.set("在新标签页中打开", in: .folder, shown: false)
        let topMenu = NSMenu()
        _ = controller.populate(topMenu, entries: entries, tools: nil, scene: .folder, policy: hideOpenPolicy, ejectableVolumes: single)
        XCTAssertEqual(topMenu.items.first?.title, expectedSingleTitle)

        let normalMenu = NSMenu()
        _ = controller.populate(normalMenu, entries: entries, tools: nil, scene: .folder, policy: .init(), ejectableVolumes: [])
        XCTAssertNil(normalMenu.item(withTitle: expectedSingleTitle))
        XCTAssertNotNil(normalMenu.item(withTitle: L10n.tr("移到废纸篓")))
        XCTAssertNotNil(normalMenu.item(withTitle: L10n.tr("剪切")))
    }

    @MainActor func testCanEjectAndVolumeDetectionRejectInvalidTargets() throws {
        let vol = URL(fileURLWithPath: "/Volumes/AstrBot", isDirectory: true)
        let other = URL(fileURLWithPath: "/Volumes/Other", isDirectory: true)
        let root = URL(fileURLWithPath: "/", isDirectory: true)
        let trash = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash/AstrBot", isDirectory: true)
        XCTAssertTrue(FinderMenuController.canEject([vol], current: [vol]))
        XCTAssertFalse(FinderMenuController.canEject([], current: []))
        XCTAssertFalse(FinderMenuController.canEject([vol], current: [other]))
        XCTAssertFalse(FinderMenuController.canEject([vol], current: [nil]))
        XCTAssertFalse(FinderMenuController.canEject([root], current: [root]))
        XCTAssertFalse(FinderMenuController.canEject([trash], current: [trash]))

        XCTAssertNil(FinderAX.ejectableVolume(at: root))
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }
        XCTAssertNil(FinderAX.ejectableVolume(at: tempDir))
        let link = tempDir.appendingPathComponent("link")
        try fm.createSymbolicLink(at: link, withDestinationURL: root)
        XCTAssertNil(FinderAX.ejectableVolume(at: link))
    }

    func testEjectPlanAndPhysicalStoreDetach() throws {
        XCTAssertEqual(FinderAX.wholeDiskIdentifier(from: "disk6s1"), "disk6")
        XCTAssertEqual(FinderAX.wholeDiskIdentifier(from: "/dev/disk12s3s1"), "disk12")
        XCTAssertEqual(FinderAX.wholeDiskIdentifier(from: "disk6"), "disk6")
        for invalid in ["", "sda1", "../disk6", "disk6;id", "disk", "disk6s", "/dev/disk6/extra"] {
            XCTAssertNil(FinderAX.wholeDiskIdentifier(from: invalid), invalid)
        }

        func makePlist(_ dict: [String: Any]) throws -> Data {
            try PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0)
        }

        let localVolume = FinderAX.EjectableVolume(
            url: URL(fileURLWithPath: "/Volumes/AstrBot", isDirectory: true),
            name: "AstrBot",
            isLocal: true
        )
        let networkVolume = FinderAX.EjectableVolume(
            url: URL(fileURLWithPath: "/Volumes/Share", isDirectory: true),
            name: "Share",
            isLocal: false
        )

        let apfsDMGData = try makePlist([
            "DeviceIdentifier": "disk7s1",
            "ParentWholeDisk": "disk7",
            "BusProtocol": "Disk Image",
            "APFSPhysicalStores": [["APFSPhysicalStore": "disk6s1"]],
            "OSInternalMedia": false
        ])
        let apfsDMGInfo = try XCTUnwrap(FinderAX.parseVolumeDiskInfo(plistData: apfsDMGData))
        XCTAssertEqual(
            FinderAX.ejectPlan(for: localVolume, diskInfo: apfsDMGInfo),
            .hdiutilDetach(devices: ["/dev/disk6"])
        )

        let hfsDMGData = try makePlist([
            "DeviceIdentifier": "disk6s1",
            "ParentWholeDisk": "disk6",
            "BusProtocol": "Disk Image",
            "OSInternalMedia": false
        ])
        let hfsDMGInfo = try XCTUnwrap(FinderAX.parseVolumeDiskInfo(plistData: hfsDMGData))
        XCTAssertEqual(
            FinderAX.ejectPlan(for: localVolume, diskInfo: hfsDMGInfo),
            .hdiutilDetach(devices: ["/dev/disk6"])
        )

        let usbAPFSData = try makePlist([
            "DeviceIdentifier": "disk5s1",
            "ParentWholeDisk": "disk5",
            "BusProtocol": "USB",
            "APFSPhysicalStores": [["APFSPhysicalStore": "disk4s2"]],
            "OSInternalMedia": false
        ])
        let usbAPFSInfo = try XCTUnwrap(FinderAX.parseVolumeDiskInfo(plistData: usbAPFSData))
        XCTAssertEqual(
            FinderAX.ejectPlan(for: localVolume, diskInfo: usbAPFSInfo),
            .diskutilEject(devices: ["/dev/disk4"])
        )

        let internalData = try makePlist([
            "DeviceIdentifier": "disk3s5",
            "ParentWholeDisk": "disk3",
            "BusProtocol": "Apple Fabric",
            "APFSPhysicalStores": [["APFSPhysicalStore": "disk0s2"]],
            "OSInternalMedia": true
        ])
        let internalInfo = try XCTUnwrap(FinderAX.parseVolumeDiskInfo(plistData: internalData))
        XCTAssertEqual(
            FinderAX.ejectPlan(for: localVolume, diskInfo: internalInfo),
            .workspace(localVolume.url)
        )
        XCTAssertEqual(
            FinderAX.ejectPlan(for: networkVolume, diskInfo: apfsDMGInfo),
            .workspace(networkVolume.url)
        )
        XCTAssertEqual(
            FinderAX.ejectPlan(for: localVolume, diskInfo: nil),
            .workspace(localVolume.url)
        )

        var commands: [(String, [String])] = []
        var workspaceURLs: [URL] = []
        let apfsErrors = FinderMenuController.ejectVolumes(
            [localVolume],
            inspectDisk: { _ in apfsDMGInfo },
            runCommand: { executable, arguments in
                commands.append((executable, arguments))
                return ProcessRunResult(exitCode: 0, stdoutData: Data(), stderrData: Data(), timedOut: false)
            },
            workspaceEject: { workspaceURLs.append($0) },
            volumeExists: { _ in true }
        )
        XCTAssertTrue(apfsErrors.isEmpty)
        XCTAssertEqual(commands.count, 1)
        XCTAssertEqual(commands[0].0, "/usr/bin/hdiutil")
        XCTAssertEqual(commands[0].1, ["detach", "/dev/disk6"])
        XCTAssertTrue(workspaceURLs.isEmpty)

        let siblingVolume = FinderAX.EjectableVolume(
            url: URL(fileURLWithPath: "/Volumes/AstrBotData", isDirectory: true),
            name: "AstrBotData",
            isLocal: true
        )
        var siblingCommands = 0
        var existingPaths: Set<String> = [localVolume.url.path, siblingVolume.url.path]
        let siblingErrors = FinderMenuController.ejectVolumes(
            [localVolume, siblingVolume],
            inspectDisk: { _ in apfsDMGInfo },
            runCommand: { _, _ in
                siblingCommands += 1
                existingPaths.removeAll()
                return ProcessRunResult(exitCode: 0, stdoutData: Data(), stderrData: Data(), timedOut: false)
            },
            workspaceEject: { _ in XCTFail("should not call workspaceEject") },
            volumeExists: { existingPaths.contains($0.path) }
        )
        XCTAssertTrue(siblingErrors.isEmpty)
        XCTAssertEqual(siblingCommands, 1)

        var busyCommands: [[String]] = []
        let busyMessage = "hdiutil: couldn't unmount - Resource busy"
        let busyErrors = FinderMenuController.ejectVolumes(
            [localVolume],
            inspectDisk: { _ in apfsDMGInfo },
            runCommand: { _, arguments in
                busyCommands.append(arguments)
                return ProcessRunResult(
                    exitCode: 16,
                    stdoutData: Data(),
                    stderrData: Data(busyMessage.utf8),
                    timedOut: false
                )
            },
            workspaceEject: { _ in XCTFail("should not call workspaceEject") },
            volumeExists: { _ in true }
        )
        XCTAssertEqual(busyErrors.count, 1)
        XCTAssertEqual(busyErrors[0].1.localizedDescription, busyMessage)
        XCTAssertEqual(busyCommands, [["detach", "/dev/disk6"]])
        XCTAssertFalse(busyCommands[0].contains("-force"))

        var inspectedNetwork = false
        var networkCommands = 0
        var networkWorkspace: [URL] = []
        let networkErrors = FinderMenuController.ejectVolumes(
            [networkVolume],
            inspectDisk: { _ in
                inspectedNetwork = true
                return nil
            },
            runCommand: { _, _ in
                networkCommands += 1
                return ProcessRunResult(exitCode: 0, stdoutData: Data(), stderrData: Data(), timedOut: false)
            },
            workspaceEject: { networkWorkspace.append($0) },
            volumeExists: { _ in true }
        )
        XCTAssertTrue(networkErrors.isEmpty)
        XCTAssertFalse(inspectedNetwork)
        XCTAssertEqual(networkCommands, 0)
        XCTAssertEqual(networkWorkspace, [networkVolume.url])
    }
}
