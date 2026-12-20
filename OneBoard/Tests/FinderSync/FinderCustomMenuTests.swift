import AppKit
import XCTest
@testable import OneBoardKit

final class FinderCustomMenuTests: XCTestCase {
    func testTemplateCommandsRequireUniqueFinderSelectors() throws {
        #if ONEBOARD_MAC_APP_STORE
        throw XCTSkip("仅官网渠道编译 Finder AX 菜单")
        #else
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
        #endif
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

    func testDuplicateDeviceCommandsRequireSameSectionOrder() throws {
        #if ONEBOARD_MAC_APP_STORE
        throw XCTSkip("仅官网渠道编译 Finder AX 菜单")
        #else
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
        #endif
    }

    @MainActor func testNativeMenusAndSubmenusKeepActionsAndFilterEveryScene() throws {
        #if ONEBOARD_MAC_APP_STORE
        throw XCTSkip("仅官网渠道编译 Finder AX 菜单")
        #else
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
        #endif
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

    func testMenuBarFallbackOnlyMatchesEquivalentNativeCommands() throws {
        #if ONEBOARD_MAC_APP_STORE
        throw XCTSkip("仅官网渠道编译 Finder AX 菜单")
        #else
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
        #endif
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
