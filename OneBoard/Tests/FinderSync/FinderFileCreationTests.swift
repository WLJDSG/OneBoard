import Foundation
import AppKit
@testable import OneBoardKit
import XCTest

final class FinderFileCreationTests: XCTestCase {
    @MainActor
    func testTodoServicePayload() throws {
        let text = "检查 \"任务\"\n第二行"
        for id in ["org.example.editor", nil] {
            let json = try FinderServices.todoServicePayload(text: text, sourceAppBundleId: id)
            let fields = try JSONDecoder().decode([String: String].self, from: Data(json.utf8))
            XCTAssertEqual(fields["text"], text)
            XCTAssertEqual(fields["sourceAppBundleId"], id)
            XCTAssertEqual(fields["sourceApp"], id)
        }
    }

    func testArchiveMenuContexts() {
        let base = URL(fileURLWithPath: "/tmp", isDirectory: true)
        let ids = ["finder-enhancements", "file-processing", "ocr", "local-intelligence"].map { "com.oneboard.plugin." + $0 }
        func actions(_ files: String...) -> Set<FinderActionKind> {
            let urls = files.map { base.appendingPathComponent($0, isDirectory: $0.hasSuffix("/")) }
            return FinderMenuBuilder.availableActions(context: FinderMenuContext(targetedURL: base, selectedItemURLs: urls), enabledPluginIDs: ids)
        }
        let special: Set<FinderActionKind> = [.pack, .extract, .archivePreview, .ocr, .knowledgeBase, .newFile]
        XCTAssertEqual(actions().intersection(special), [.newFile])
        XCTAssertEqual(actions("a.ZIP").intersection(special), [.extract, .archivePreview])
        XCTAssertEqual(actions("a.7z", "b.rar").intersection(special), [.extract])
        XCTAssertEqual(actions("a.zip", "b.jpg").intersection(special), [.pack])
        XCTAssertEqual(actions("a.zip/").intersection(special), [.pack, .newFile, .knowledgeBase])
        XCTAssertEqual(actions("a.xlsx").intersection(special), [.pack, .knowledgeBase])
        XCTAssertEqual(actions("a.PNG").intersection(special), [.pack, .ocr])
        XCTAssertEqual(actions("a.mp4").intersection(special), [.pack])
        XCTAssertFalse(FinderScene.archive.defaults.contains("压缩"))
        XCTAssertFalse(FinderMenuPolicy().shows("压缩", in: .archive))
    }

    func testProcessingMenuUsesSelectionAndSingleUseTicket() throws {
        let video = URL(fileURLWithPath: "/tmp/演示.mp4", isDirectory: false)
        let folder = URL(fileURLWithPath: "/tmp/files.Zip", isDirectory: true)
        let archive = URL(fileURLWithPath: "/tmp/素材.TAR.XZ", isDirectory: false)
        XCTAssertEqual(ArchiveSelection.actions(for: []), [])
        XCTAssertEqual(ArchiveSelection.actions(for: [video, folder]), [.zip, .pack])
        XCTAssertEqual(ArchiveSelection.actions(for: [archive]), [.extract, .preview])
        XCTAssertEqual(ArchiveSelection.actions(for: [folder, archive]), [.zip, .pack])
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        let request = FinderProcessingRequest(operation: .extract, urls: [archive])
        let ticket = try XCTUnwrap(request.issue(in: defaults))
        XCTAssertFalse(ticket.absoluteString.contains("素材"))
        XCTAssertNil(FinderProcessingRequest.consume(URL(string: "oneboard://finder-processing/fake")!, in: defaults))
        XCTAssertEqual(FinderProcessingRequest.consume(ticket, in: defaults), request)
        XCTAssertNil(FinderProcessingRequest.consume(ticket, in: defaults))
    }

    func testArchiveMenuSwitchesPersistAndFilterMixedSelectionsIndependently() throws {
        let suite = "FinderArchiveMenuTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        // Existing installations have only the original menu keys.
        defaults.set(false, forKey: FinderContextMenuSettings.Keys.terminalEnabled)
        var settings = FinderContextMenuSettings.load(from: defaults)
        XCTAssertFalse(settings.terminalEnabled)
        XCTAssertTrue(settings.packEnabled && settings.extractEnabled && settings.archivePreviewEnabled)
        let file = URL(fileURLWithPath: "/tmp/movie.mp4", isDirectory: false)
        let archive = URL(fileURLWithPath: "/tmp/sample.7z", isDirectory: false)
        for mask in 0..<8 {
            settings.packEnabled = mask & 1 != 0
            settings.extractEnabled = mask & 2 != 0
            settings.archivePreviewEnabled = mask & 4 != 0
            settings.save(to: defaults)
            let saved = FinderContextMenuSettings.load(from: defaults)
            XCTAssertEqual(saved, settings)
            let pack: [ArchiveSelection.Operation] = settings.packEnabled ? [.zip, .pack] : []
            var unpack: [ArchiveSelection.Operation] = []
            if settings.extractEnabled { unpack.append(.extract) }
            if settings.archivePreviewEnabled { unpack.append(.preview) }
            XCTAssertEqual(ArchiveSelection.actions(for: [file]).filter(saved.allowsArchiveAction), pack)
            XCTAssertEqual(ArchiveSelection.actions(for: [archive]).filter(saved.allowsArchiveAction), unpack)
            XCTAssertEqual(ArchiveSelection.actions(for: [file, archive]).filter(saved.allowsArchiveAction), pack)
            let counts = saved.actionCounts(ocr: true, knowledgeBase: true, fileProcessing: true)
            XCTAssertEqual(counts.total, 8)
            XCTAssertEqual(counts.enabled, 4 + mask.nonzeroBitCount)
            let hidden = saved.actionCounts(ocr: false, knowledgeBase: false, fileProcessing: false)
            XCTAssertEqual(hidden.total, 3)
            XCTAssertEqual(hidden.enabled, 2)
        }
        settings.masterEnabled = false
        XCTAssertTrue(ArchiveSelection.actions(for: [file, archive]).filter(settings.allowsArchiveAction).isEmpty)
        XCTAssertEqual(settings.actionCounts(ocr: true, knowledgeBase: true, fileProcessing: true).enabled, 0)
    }

    func testFinderProxyMenuRetainsCommandThroughTagOnly() throws {
        let commands = FinderMenuCommands()
        let first = try XCTUnwrap(FinderFileCreationRequest(directoryURL: URL(fileURLWithPath: "/tmp/first"), kind: .txt).commandURL)
        let second = try XCTUnwrap(FinderFileCreationRequest(directoryURL: URL(fileURLWithPath: "/tmp/second"), kind: .txt).commandURL)
        let firstTag = commands.insert(first)
        _ = commands.insert(second)
        let proxyItem = NSMenuItem(title: "文本文档", action: nil, keyEquivalent: "")
        proxyItem.tag = firstTag
        XCTAssertNil(proxyItem.representedObject)
        XCTAssertEqual(commands.command(for: proxyItem.tag), first)
        XCTAssertNil(commands.command(for: 0))
    }

    func testMenuDirectoryDoesNotRequireExtensionFileAccess() throws {
        // Finder 可以提供 URL，但扩展对该目录没有 stat 权限；不能将它当作文件取父目录。
        let target = URL(fileURLWithPath: "/Users/example/private-folder/项目 & #1", isDirectory: false)
        let context = FinderMenuContext(targetedURL: target)
        XCTAssertEqual(context.directoryURL?.path, target.path)
        let request = FinderFileCreationRequest(directoryURL: try XCTUnwrap(context.directoryURL), kind: .txt)
        XCTAssertEqual(FinderFileCreationRequest(commandURL: try XCTUnwrap(request.commandURL))?.directoryURL.path, target.path)
    }

    @MainActor func testIconBackgroundCreatesFilesInCapturedDirectoryWithoutExtensionReplay() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Finder home & \(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let children = ["Pictures", "Downloads"].map { folder.appendingPathComponent($0, isDirectory: true) }
        let context = try XCTUnwrap(FinderAX.iconBackground(title: folder.lastPathComponent, children: children))
        XCTAssertTrue(context.selectedItemURLs.isEmpty)
        var settings = FinderContextMenuSettings()
        settings.enabledFileTypes = ["txt", "docx", "xlsx", "md"]
        let commands = FinderMenuCommands()
        let menu = try XCTUnwrap(FinderMenuBuilder.make(context: context, settings: settings,
            enabledPluginIDs: ["com.oneboard.plugin.finder-enhancements"], commands: commands,
            target: self, action: #selector(NSResponder.cancelOperation(_:))))
        let files = try XCTUnwrap(menu.item(withTitle: "新建文件")?.submenu)
        XCTAssertEqual(files.numberOfItems, 4)
        for item in files.items {
            let command = try XCTUnwrap(commands.command(for: item.tag))
            let request = try XCTUnwrap(FinderFileCreationRequest(commandURL: command))
            XCTAssertEqual(request.kind.title, item.title)
            let file = try FinderFileCreator.create(kind: request.kind, in: request.creationDirectory())
            XCTAssertEqual(file.deletingLastPathComponent().path, folder.path)
            XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        }
    }

    func testIconBackgroundRejectsAmbiguousOrVirtualLocations() {
        let a = URL(fileURLWithPath: "/Users/sample/a", isDirectory: false)
        let b = URL(fileURLWithPath: "/tmp/sample/b", isDirectory: false)
        XCTAssertNil(FinderAX.iconBackground(title: "sample", children: []))
        XCTAssertNil(FinderAX.iconBackground(title: "sample", children: [a, b]))
        XCTAssertNil(FinderAX.iconBackground(title: "Recents", children: [a]))
        XCTAssertNil(FinderAX.iconBackground(title: "sample", children: [URL(string: "https://example.org/sample/a")!]))
    }

    func testMissingMenuContextNeverFallsBackToDesktop() {
        XCTAssertNil(FinderMenuContext(targetedURL: nil).directoryURL)
        XCTAssertNil(FinderMenuContext(targetedURL: URL(string: "https://example.com")).directoryURL)
    }

    func testExtensionTargetsItsOwnHostDespiteDuplicateBundleIDs() {
        let extensionURL = URL(fileURLWithPath: "/Applications/OneBoard.app/Contents/PlugIns/OneBoardFinderSync.appex")
        XCTAssertEqual(FinderMenuContext.hostApplication(for: extensionURL)?.path, "/Applications/OneBoard.app")
        XCTAssertNil(FinderMenuContext.hostApplication(for: URL(fileURLWithPath: "/tmp/invalid.appex")))
    }

    func testCustomExtensionsValidateAndRoundTrip() throws {
        let kind = try XCTUnwrap(FinderFileKind(rawValue: "vue"))
        let request = FinderFileCreationRequest(directoryURL: URL(fileURLWithPath: "/tmp"), kind: kind)
        XCTAssertEqual(FinderFileCreationRequest(commandURL: try XCTUnwrap(request.commandURL))?.kind, kind)
        for invalid in ["", "../txt", "a/b", "a\\b", "..", "txt\n"] {
            XCTAssertNil(FinderFileKind(rawValue: invalid))
        }
        XCTAssertNotNil(FinderFileKind(rawValue: "md"))
    }
    func testNewFileRevealsOnlyOutsideDesktopRoots() throws {
        let fm = FileManager.default
        let home = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let desktop = home.appendingPathComponent("Desktop", isDirectory: true)
        let cloud = home.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs/Desktop", isDirectory: true)
        let child = desktop.appendingPathComponent("Desktop", isDirectory: true)
        try fm.createDirectory(at: child, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: home) }
        try fm.createDirectory(at: cloud, withIntermediateDirectories: true)
        let link = home.appendingPathComponent("alias", isDirectory: true)
        try fm.createSymbolicLink(at: link, withDestinationURL: desktop)
        let kind = try XCTUnwrap(FinderFileKind(rawValue: "txt"))
        for folder in [desktop, cloud, link] {
            let request = FinderFileCreationRequest(directoryURL: folder, kind: kind)
            XCTAssertNil(try request.createFileForReveal(home: home, desktop: desktop))
        }
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: desktop.path).filter { $0.hasSuffix(".txt") }.count, 2)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: cloud.path).count, 1)
        let request = FinderFileCreationRequest(directoryURL: desktop, kind: kind, selectedChild: "Desktop")
        let file = try XCTUnwrap(request.createFileForReveal(home: home, desktop: desktop))
        XCTAssertEqual(file.deletingLastPathComponent().path, child.path)
        XCTAssertTrue(fm.fileExists(atPath: file.path))
    }

    func testCreatingThroughDesktopSymlinkWritesToCloudDirectory() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let cloudDesktop = root.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs/Desktop")
        try FileManager.default.createDirectory(at: cloudDesktop, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let desktop = root.appendingPathComponent("Desktop")
        try FileManager.default.createSymbolicLink(at: desktop, withDestinationURL: cloudDesktop)
        for kind in FinderFileKind.allCases {
            let file = try FinderFileCreator.create(kind: kind, in: desktop.resolvingSymlinksInPath())
            XCTAssertEqual(file.deletingLastPathComponent(), cloudDesktop.standardizedFileURL)
            XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        }
    }

    func testFinderCommandRoundTripsProtectedDirectoryWithoutWritingInExtension() throws {
        let directory = URL(fileURLWithPath: "/Users/example/Desktop/办公", isDirectory: true)
        let request = FinderFileCreationRequest(directoryURL: directory, kind: .txt)

        let commandURL = try XCTUnwrap(request.commandURL)
        let decoded = try XCTUnwrap(FinderFileCreationRequest(commandURL: commandURL))

        XCTAssertEqual(decoded.directoryURL, directory)
        XCTAssertEqual(decoded.kind, .txt)
    }

    func testFinderTerminalCommandRoundTripsCurrentDirectory() throws {
        let directory = URL(fileURLWithPath: "/Users/example/办公/项目", isDirectory: true)
        let commandURL = try XCTUnwrap(FinderTerminalRequest(directoryURL: directory).commandURL)
        let decoded = try XCTUnwrap(FinderTerminalRequest(commandURL: commandURL))
        XCTAssertEqual(decoded.directoryURL, directory)
        XCTAssertEqual(commandURL.host, "open-terminal")
    }

    func testCloudMenuContextDistinguishesSelectedDirectoryFromBackgroundAndSidebar() throws {
        let home = URL(fileURLWithPath: "/Users/example", isDirectory: true)
        let locations = FinderFileCreationRequest.managedDirectories(homeURL: home)
        for path in ["Library/Mobile Documents", "Library/CloudStorage", "Library/Mobile Documents/com~apple~CloudDocs/Documents"] {
            XCTAssertTrue(locations.contains(home.appendingPathComponent(path, isDirectory: true)))
        }
        let item = home.appendingPathComponent("Library/Mobile Documents/iCloud~app/Documents/Folder", isDirectory: true)
        let archive = item.appendingPathComponent("file.zip", isDirectory: false)
        let context = FinderMenuContext(targetedURL: nil, selectedItemURLs: [item])
        XCTAssertEqual(context.directoryURL, item)
        XCTAssertEqual(FinderMenuContext(targetedURL: home, selectedItemURLs: [item]).directoryURL, item)
        XCTAssertEqual(FinderMenuContext(targetedURL: nil, selectedItemURLs: [archive]).directoryURL, item)
        let sidebar = FinderMenuContext(targetedURL: item, selectedItemURLs: [archive], location: .sidebar)
        XCTAssertEqual(sidebar.selectedItemURLs, [item])
        let background = FinderMenuContext(targetedURL: home, selectedItemURLs: [item], location: .background)
        XCTAssertEqual(background.directoryURL, home)
        XCTAssertEqual(background.selectedItemURLs, [])
    }

    @MainActor
    func testFinderServicesAndExtensionShareCommandsAndLayoutPreferences() throws {
        let suite = "FinderMenuTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let clip = NSPasteboard.withUniqueName()
        defer { clip.releaseGlobally() }
        let archive = URL(fileURLWithPath: "/tmp/sample.rar", isDirectory: false)
        clip.writeObjects([archive as NSURL])
        let files = FinderServices.selectedFiles(clip)
        XCTAssertEqual(files.map(\.path), [archive.path])
        let context = FinderMenuContext(targetedURL: nil, selectedItemURLs: files)
        let commands = FinderMenuCommands()
        var settings = FinderContextMenuSettings.load(from: defaults)
        XCTAssertTrue(settings.nestedActions.isEmpty)
        func make(group: Bool = true) -> NSMenu? {
            FinderMenuBuilder.make(context: context, settings: settings,
                enabledPluginIDs: ["com.oneboard.plugin.finder-enhancements", "com.oneboard.plugin.file-processing"],
                commands: commands, target: self, action: #selector(NSResponder.cancelOperation(_:)), allowGrouping: group)
        }
        let original = try XCTUnwrap(make())
        XCTAssertNotNil(original.item(withTitle: "解压到同名文件夹")?.image)
        XCTAssertNotNil(original.item(withTitle: "查看压缩包内容…")?.image)
        settings.actionOrder = FinderActionKind.normalized(["archivePreview", "unknown", "archivePreview", "copyPath"])
        XCTAssertEqual(settings.actionOrder.count, FinderActionKind.allCases.count)
        XCTAssertEqual(try XCTUnwrap(make()).items.first?.title, "查看压缩包内容…")
        settings.nestedActions = Set(FinderActionKind.allCases)
        settings.extractEnabled = false
        settings.save(to: defaults)
        XCTAssertEqual(FinderContextMenuSettings.load(from: defaults), settings)
        let grouped = try XCTUnwrap(make())
        XCTAssertEqual(grouped.items.map(\.title), ["OneBoard"])
        let nested = try XCTUnwrap(grouped.items.first?.submenu)
        XCTAssertEqual(nested.items.first?.title, "查看压缩包内容…")
        XCTAssertTrue(nested.items.allSatisfy { $0.image != nil })
        XCTAssertNil(nested.item(withTitle: "解压到同名文件夹"))
        XCTAssertEqual(nested.items.map(\.title), make(group: false)?.items.map(\.title))
        let preview = try XCTUnwrap(nested.item(withTitle: "查看压缩包内容…"))
        guard case .process(let request) = commands.action(for: preview.tag) else { return XCTFail() }
        XCTAssertEqual(request.operation, .preview)
        XCTAssertEqual(request.paths, [archive.path])
        settings.masterEnabled = false
        XCTAssertNil(make())
    }

    func testNewFileResolvesFolderWithoutTrailingSlashAfterDispatch() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let child = root.appendingPathComponent("cloud & folder", isDirectory: true)
        try FileManager.default.createDirectory(at: child, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let request = FinderFileCreationRequest(directoryURL: root, kind: .txt, selectedChild: child.lastPathComponent)
        let copy = try XCTUnwrap(FinderFileCreationRequest(commandURL: XCTUnwrap(request.commandURL)))
        XCTAssertEqual(try copy.creationDirectory().path, child.path)
        let url = try FinderFileCreator.create(kind: .txt, in: copy.creationDirectory())
        XCTAssertEqual(url.deletingLastPathComponent().path, child.path)
        XCTAssertNil(FinderFileCreationRequest(directoryURL: root, kind: .txt, selectedChild: "../escape").selectedChild)
    }

    func testFinderManagedDirectoriesCoverRootAndDesktop() {
        let home = URL(fileURLWithPath: "/Users/example", isDirectory: true)
        let directories = FinderFileCreationRequest.managedDirectories(homeURL: home)
        let iCloudRoot = home
            .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
        let iCloudDesktop = home
            .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs/Desktop", isDirectory: true)

        XCTAssertTrue(directories.contains(URL(fileURLWithPath: "/", isDirectory: true)))
        XCTAssertTrue(directories.contains(home.appendingPathComponent("Desktop", isDirectory: true)))
        XCTAssertTrue(directories.contains(iCloudRoot))
        XCTAssertTrue(directories.contains(iCloudDesktop))
    }

    func testFinderExtensionSharesFileTypePreferencesWithMainApp() throws {
        let testsDirectory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        let entitlementsURL = testsDirectory
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("FinderSync/OneBoardFinderSync.entitlements")
        let data = try Data(contentsOf: entitlementsURL)
        let plist = try XCTUnwrap(
            PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        )
        let groups = try XCTUnwrap(plist["com.apple.security.application-groups"] as? [String])
        let homeExceptions = try XCTUnwrap(
            plist["com.apple.security.temporary-exception.files.home-relative-path.read-write"] as? [String]
        )

        XCTAssertTrue(groups.contains("group.com.oneboard.mac"))
        XCTAssertTrue(homeExceptions.contains("/Desktop/"))
        XCTAssertTrue(homeExceptions.contains("/Library/Mobile Documents/com~apple~CloudDocs/"))
        XCTAssertTrue(homeExceptions.contains("/Library/Mobile Documents/com~apple~CloudDocs/Desktop/"))
        XCTAssertNil(plist["com.apple.security.temporary-exception.files.home-relative-path.read-only"])
    }

    func testCreatorWritesUniqueTextFiles() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("oneboard-finder-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let first = try FinderFileCreator.create(kind: .txt, in: root)
        let second = try FinderFileCreator.create(kind: .txt, in: root)

        XCTAssertEqual(first.lastPathComponent, "未命名.txt")
        XCTAssertEqual(second.lastPathComponent, "未命名 1.txt")
        XCTAssertTrue(FileManager.default.fileExists(atPath: first.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: second.path))
    }

    func testCopyPathFormatRawAndShellEscaped() {
        let simple = URL(fileURLWithPath: "/Users/dev/project/main.swift")
        let spaced = URL(fileURLWithPath: "/Users/dev/My Project/it's a file.txt")

        XCTAssertEqual(
            FinderCopyPathFormat.raw.format(urls: [simple, spaced]),
            "/Users/dev/project/main.swift\n/Users/dev/My Project/it's a file.txt"
        )
        XCTAssertEqual(
            FinderCopyPathFormat.shellEscaped.format(urls: [simple, spaced]),
            "/Users/dev/project/main.swift\n'/Users/dev/My Project/it'\\''s a file.txt'"
        )
    }

    func testMenuContextSelectsCopyTargetsAndImages() {
        let folder = URL(fileURLWithPath: "/Users/dev/Desktop", isDirectory: true)
        let doc = URL(fileURLWithPath: "/Users/dev/Desktop/report.pdf")
        let img = URL(fileURLWithPath: "/Users/dev/Desktop/shot.PNG")

        let blankContext = FinderMenuContext(targetedURL: folder, selectedItemURLs: nil)
        XCTAssertEqual(blankContext.copyTargetURLs.map(\.path), [folder.path])
        XCTAssertTrue(blankContext.selectedImageURLs.isEmpty)

        let itemContext = FinderMenuContext(targetedURL: folder, selectedItemURLs: [doc, img])
        XCTAssertEqual(itemContext.copyTargetURLs.map(\.path), [doc.path, img.path])
        XCTAssertEqual(itemContext.selectedImageURLs.map(\.path), [img.path])
    }

    func testContextMenuSettingsRoundTrip() throws {
        let suiteName = "com.oneboard.test.finder-menu.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        var settings = FinderContextMenuSettings.load(from: defaults)
        XCTAssertTrue(settings.masterEnabled)
        XCTAssertEqual(settings.actionCounts(ocr: true, knowledgeBase: true, fileProcessing: false).enabled, 5)

        settings.preferredTerminal = .warp
        settings.copyPathFormat = .shellEscaped
        settings.ocrMode = .translate
        settings.knowledgeBaseAutoIndex = false
        settings.newFileEnabled = false
        settings.enabledFileTypes = ["md", "json"]
        settings.save(to: defaults)

        let reloaded = FinderContextMenuSettings.load(from: defaults)
        XCTAssertEqual(reloaded, settings)
        XCTAssertEqual(reloaded.actionCounts(ocr: true, knowledgeBase: true, fileProcessing: false).enabled, 4)

        settings.masterEnabled = false
        XCTAssertEqual(settings.actionCounts(ocr: true, knowledgeBase: true, fileProcessing: false).enabled, 0)
    }

    @MainActor func testSharedActionsFilterOrderPlacementAndLegacyMigration() throws {
        let suite = "FinderPlacement." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: FinderContextMenuSettings.Keys.grouped)
        defaults.set(false, forKey: "finder_menu_show_icons")
        var settings = FinderContextMenuSettings.load(from: defaults)
        XCTAssertEqual(settings.nestedActions, Set(FinderActionKind.allCases))
        settings.nestedActions = [.copyPath, .pack]
        settings.reorder([.newFile, .copyPath, .terminal], visible: [.terminal, .copyPath, .newFile])
        settings.save(to: defaults)
        XCTAssertEqual(FinderContextMenuSettings.load(from: defaults), settings)
        XCTAssertEqual(settings.actionOrder, [.newFile, .copyPath, .terminal, .ocr, .pack, .extract, .archivePreview, .knowledgeBase])
        let ids = ["finder-enhancements", "file-processing", "local-intelligence", "ocr"].map { "com.oneboard.plugin." + $0 }
        let base = URL(fileURLWithPath: "/tmp", isDirectory: true)
        func context(_ name: String?) -> FinderMenuContext {
            FinderMenuContext(targetedURL: base, selectedItemURLs: name.map { [base.appendingPathComponent($0, isDirectory: $0 == "folder")] } ?? [])
        }
        func available(_ name: String?) -> Set<FinderActionKind> {
            FinderMenuBuilder.availableActions(context: context(name), enabledPluginIDs: ids)
        }
        XCTAssertEqual(available(nil), [.terminal, .copyPath, .newFile])
        XCTAssertEqual(available("sample.png"), [.terminal, .copyPath, .ocr, .pack])
        XCTAssertEqual(available("sample.pdf"), [.terminal, .copyPath, .knowledgeBase, .pack])
        XCTAssertEqual(available("folder"), [.terminal, .copyPath, .knowledgeBase, .pack, .newFile])
        XCTAssertEqual(available("file.zip"), [.terminal, .copyPath, .extract, .archivePreview])
        XCTAssertEqual(FinderMenuBuilder.availableActions(context: context("file.zip"), enabledPluginIDs: [ids[0]]), [.terminal, .copyPath])
        settings.ocrEnabled = false
        let menu = try XCTUnwrap(FinderMenuBuilder.make(context: context("sample.png"), settings: settings,
            enabledPluginIDs: ids, commands: FinderMenuCommands(), target: self, action: #selector(NSResponder.cancelOperation(_:))))
        XCTAssertEqual(menu.items.map(\.title), ["在当前路径打开终端", "OneBoard"])
        XCTAssertEqual(menu.items.last?.submenu?.items.map(\.title), ["复制文件路径", "压缩为「sample.zip」", "其他压缩格式…"])
        XCTAssertTrue(menu.items.allSatisfy { $0.image != nil })
        settings.nestedActions = []
        settings.save(to: defaults)
        XCTAssertTrue(FinderContextMenuSettings.load(from: defaults).nestedActions.isEmpty)
    }

    func testTerminalOCRAndKnowledgeBaseRequestsRoundTrip() throws {
        let terminalReq = FinderTerminalRequest(directoryURL: URL(fileURLWithPath: "/tmp/work"), terminal: .iterm2)
        XCTAssertEqual(FinderTerminalRequest(commandURL: try XCTUnwrap(terminalReq.commandURL)), terminalReq)

        let ocrReq = FinderOCRRequest(fileURL: URL(fileURLWithPath: "/tmp/pic.png"), mode: .translate)
        XCTAssertEqual(FinderOCRRequest(commandURL: try XCTUnwrap(ocrReq.commandURL)), ocrReq)

        let kbReq = FinderKnowledgeBaseRequest(
            urls: [URL(fileURLWithPath: "/tmp/a.md"), URL(fileURLWithPath: "/tmp/docs")],
            autoIndex: false
        )
        XCTAssertEqual(FinderKnowledgeBaseRequest(commandURL: try XCTUnwrap(kbReq.commandURL)), kbReq)

        let commands = FinderMenuCommands()
        let copyURLs = [URL(fileURLWithPath: "/tmp/a.txt")]
        let tag = commands.insert(action: .copyPaths(copyURLs, .shellEscaped))
        XCTAssertEqual(commands.action(for: tag), .copyPaths(copyURLs, .shellEscaped))
        XCTAssertNil(commands.command(for: tag))
    }
}
