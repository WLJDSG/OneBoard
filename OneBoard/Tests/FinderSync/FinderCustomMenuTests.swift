import AppKit
import XCTest
import OneBoardCore
@testable import OneBoardKit

final class FinderCustomMenuTests: XCTestCase {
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
