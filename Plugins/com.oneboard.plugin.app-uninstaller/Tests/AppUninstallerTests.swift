import AppKit
import SQLite3
import XCTest
@testable import OneBoardAppUninstaller

final class AppUninstallerTests: XCTestCase {
    final class FixtureFiles: FileManager, @unchecked Sendable {
        let root: URL
        override var homeDirectoryForCurrentUser: URL { root }
        init(root: URL) { self.root = root; super.init() }
        override func trashItem(at url: URL, resultingItemURL: AutoreleasingUnsafeMutablePointer<NSURL?>?) throws {
            guard url.resolvingSymlinksInPath().path.hasPrefix(root.resolvingSymlinksInPath().path + "/Library/") else { throw CocoaError(.fileWriteNoPermission) }
            try moveItem(at: url, to: root.appendingPathComponent(UUID().uuidString))
        }
    }

    func testUninstallResetsAndVerifiesBeforeMovingApp() async throws {
        final class AppFiles: FileManager, @unchecked Sendable {
            let home: URL
            init(_ home: URL) { self.home = home; super.init() }
            override var homeDirectoryForCurrentUser: URL { home }
            override func trashItem(at url: URL, resultingItemURL: AutoreleasingUnsafeMutablePointer<NSURL?>?) throws {
                guard url.path == home.appendingPathComponent("Applications/Sample.app").path else {
                    throw CocoaError(.fileWriteNoPermission)
                }
                let destination = home.appendingPathComponent("Trash.app")
                try moveItem(at: url, to: destination)
                resultingItemURL?.pointee = destination as NSURL
            }
        }
        let home = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        let files = AppFiles(home)
        defer { try? files.removeItem(at: home) }
        let id = "org.fixture.uninstall" + UUID().uuidString
        let url = home.appendingPathComponent("Applications/Sample.app", isDirectory: true)
        let dbURL = home.appendingPathComponent("Library/Application Support/com.apple.TCC/TCC.db")
        let data = home.appendingPathComponent("Library/Preferences/\(id).plist")
        for folder in [url.appendingPathComponent("Contents"), dbURL.deletingLastPathComponent(), data.deletingLastPathComponent()] {
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": id], format: .xml, options: 0)
            .write(to: url.appendingPathComponent("Contents/Info.plist"))
        try Data([1]).write(to: data)
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(dbURL.path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        let sql = """
        CREATE TABLE access (service TEXT, client TEXT, client_type INTEGER, auth_value INTEGER);
        INSERT INTO access VALUES ('kTCCServiceAccessibility', '\(id)', 0, 2);
        INSERT INTO access VALUES ('kTCCServiceScreenCapture', '\(id)', 0, 2);
        INSERT INTO access VALUES ('kTCCServiceCamera', '\(id)', 0, 0);
        """
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
        let row = try XCTUnwrap(ApplicationCatalog.app(at: url, files: files))
        XCTAssertTrue(row.removable)
        let catalog = ApplicationCatalog(home: home, files: files, isRegistered: { $0 == id })
        let (snapshot, _) = await catalog.scan(row, includeSystem: false)
        var confirmed = try XCTUnwrap(snapshot)
        XCTAssertEqual(confirmed.permissions.count, 2)
        XCTAssertFalse(confirmed.leftovers.isEmpty)
        for i in confirmed.leftovers.indices { confirmed.leftovers[i].isSelected = true }
        for fails in [true, false] {
            do {
                _ = try await catalog.uninstall(row, confirmed: confirmed) { _ in
                    AppCleanupReport(trashedCount: 0, freedBytes: 0, resetPermissionsCount: fails ? 0 : 2,
                                     failedPaths: fails ? ["Accessibility"] : [])
                }
                XCTFail("重置失败或复查仍有授权时不得移走应用")
            } catch is ApplicationCatalog.UninstallIssue {}
            XCTAssertTrue(files.fileExists(atPath: url.path))
        }
        let dest = try await catalog.uninstall(row, confirmed: confirmed) { batch in
            XCTAssertTrue(files.fileExists(atPath: url.path))
            XCTAssertTrue(batch.leftovers.isEmpty)
            XCTAssertTrue(batch.permissions.allSatisfy(\.isSelected))
            XCTAssertEqual(Set(batch.permissions.map(\.serviceKey)), ["kTCCServiceAccessibility", "kTCCServiceScreenCapture"])
            var fixture: OpaquePointer?
            XCTAssertEqual(sqlite3_open(dbURL.path, &fixture), SQLITE_OK)
            defer { sqlite3_close(fixture) }
            XCTAssertEqual(sqlite3_exec(fixture, "UPDATE access SET auth_value=0", nil, nil, nil), SQLITE_OK)
            return AppCleanupReport(trashedCount: 0, freedBytes: 0, resetPermissionsCount: 2, failedPaths: [])
        }
        XCTAssertEqual(dest?.lastPathComponent, "Trash.app")
        XCTAssertFalse(files.fileExists(atPath: url.path))
        XCTAssertTrue(files.fileExists(atPath: data.path))
        XCTAssertNotNil(ApplicationIdentityCache(home: home).read(id))
    }

    func testUninstallStopsForManualNewOrUnreadableGrants() throws {
        let app = TrashedAppInfo(bundleURL: URL(fileURLWithPath: "/tmp/Test.app"), bundleID: "org.fixture.test",
            appName: "Test", displayName: "Test", embeddedBundleIDs: [], appGroupIDs: [])
        let manual = AppPermissionItem(id: "sys:test", serviceKey: "kTCCServicePhotos", displayName: "Photos",
            symbolName: "", canAutoReset: false, systemSettingsURLString: "", isSelected: false)
        let confirmed = AppUninstallScanResult(app: app, leftovers: [], permissions: [manual])
        let empty = AppUninstallScanResult(app: app, leftovers: [], permissions: [])
        func reset(_ batch: AppUninstallScanResult) -> AppCleanupReport {
            XCTFail("不应请求权限重置")
            return AppCleanupReport(trashedCount: 0, freedBytes: 0, resetPermissionsCount: 0, failedPaths: [])
        }
        let review = AppLeftoverScanner.PermissionReview(items: [manual])
        for snapshot in [confirmed, empty] {
            XCTAssertThrowsError(try ApplicationCatalog.resetBeforeUninstall(confirmed: snapshot, review: { review }, reset: reset))
        }
        XCTAssertThrowsError(try ApplicationCatalog.resetBeforeUninstall(confirmed: empty, review: {
            .init(items: [], unreadable: [URL(fileURLWithPath: "/tmp/TCC.db")])
        }, reset: reset))
        XCTAssertNoThrow(try ApplicationCatalog.resetBeforeUninstall(confirmed: empty, review: { .init(items: []) }, reset: reset))
    }

    func testSharedContainersAreNotRemovedApplications() async throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let files = FixtureFiles(root: home)
        defer { try? files.removeItem(at: home) }
        let library = home.appendingPathComponent("Library")
        let ids = ["group.com.apple.mail", "GROUP.com.Apple.notes", "group.com.example.chat",
                   "ABC1234567.com.example.chat", "org.fixture.shared", "org.fixture.deleted"]
        for id in ids {
            for folder in ["Application Scripts", "Preferences", "Group Containers"] {
                if folder == "Group Containers", id != "org.fixture.shared", id != "group.com.apple.mail" { continue }
                let url = library.appendingPathComponent(folder).appendingPathComponent(id + (folder == "Preferences" ? ".plist" : ""))
                try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data([1]).write(to: url)
            }
        }
        let catalog = ApplicationCatalog(home: home, files: files, isRegistered: { _ in false })
        let rows = await catalog.removedCandidates(installed: ["com.apple.mail", "com.example.chat"])
        XCTAssertEqual(rows.map(\.bundleID), ["org.fixture.deleted"])
        let stale = ManagedApplication(url: library.appendingPathComponent("Preferences/group.com.apple.mail.plist"),
            bundleID: ids[0], title: "Mail", version: "", removable: false, removed: true)
        let (scan, _) = await catalog.scan(stale, includeSystem: false)
        XCTAssertNil(scan)
        let items = ["Group Containers/group.com.apple.mail", "Preferences/group.com.apple.mail.plist",
                     "Application Scripts/group.com.apple.mail"].map { path in
            AppLeftoverItem(id: path, url: library.appendingPathComponent(path), title: path, displayPath: path,
                            category: .appData, sizeBytes: 1, isSystemLevel: false, isSelected: true)
        }
        let app = TrashedAppInfo(bundleURL: stale.url, bundleID: ids[0], appName: "Mail", displayName: "",
                                 embeddedBundleIDs: [], appGroupIDs: [ids[0]])
        let report = AppLeftoverCleaner.clean(result: .init(app: app, leftovers: items, permissions: []), fileManager: files)
        XCTAssertEqual(report.trashedCount, 0)
        XCTAssertEqual(report.failedPaths.count, 3)
        XCTAssertTrue(items.allSatisfy { files.fileExists(atPath: $0.url.path) })
        let chat = TrashedAppInfo(bundleURL: home.appendingPathComponent("Chat.app"), bundleID: "com.example.chat",
                                  appName: "Chat", displayName: "", embeddedBundleIDs: [], appGroupIDs: [ids[2]])
        let result = AppLeftoverScanner.scan(app: chat, homeDirectory: home, darwinCacheDir: nil, darwinTempDir: nil,
                                             fileManager: files, isRegistered: { _ in false })
        XCTAssertEqual(Set(result.leftovers.map(\.title)), [ids[2], ids[2] + ".plist"])
        XCTAssertTrue(result.leftovers.allSatisfy { !$0.isSelected })
    }

    func testHostOwnsNestedDataUntilAnotherAppUsesIt() async throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let files = FixtureFiles(root: home)
        defer { try? files.removeItem(at: home) }
        let catalog = ApplicationCatalog(home: home, files: files, isRegistered: { _ in false })
        func bundle(_ path: String, _ id: String) throws {
            let folder = home.appendingPathComponent(path + "/Contents")
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
            try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": id], format: .xml, options: 0)
                .write(to: folder.appendingPathComponent("Info.plist"))
        }
        let host = "Applications/Product.app"
        try bundle(host, "com.vendor.product")
        try bundle(host + "/Contents/Frameworks/Legacy.app", "org.legacy.Helper")
        try bundle(host + "/Contents/Helpers/Worker.app/Contents/PlugIns/Widget.appex", "net.widget.extension")
        try bundle(host + "/Contents/XPCServices/Common.xpc", "org.shared.service")
        try bundle("Applications/Other.app", "com.vendor.other")
        try bundle("Applications/Other.app/Contents/XPCServices/Common.xpc", "org.shared.service")
        let prefs = home.appendingPathComponent("Library/Preferences")
        try files.createDirectory(at: prefs, withIntermediateDirectories: true)
        for id in ["org.legacy.helper", "net.widget.extension", "org.shared.service", "org.legacy.helper.sibling"] {
            try Data([1]).write(to: prefs.appendingPathComponent(id + ".plist"))
        }
        for id in ["org.legacy.helper", "org.legacy.helper.sibling"] {
            try files.createDirectory(at: home.appendingPathComponent("Library/Caches/" + id), withIntermediateDirectories: true)
        }
        let row = try XCTUnwrap(ApplicationCatalog.app(at: home.appendingPathComponent(host), files: files))
        let (before, _) = await catalog.scan(row, includeSystem: false)
        let preview = try XCTUnwrap(before)
        let expected: Set<String> = ["org.legacy.helper.plist", "org.legacy.helper", "net.widget.extension.plist"]
        XCTAssertEqual(Set(preview.leftovers.map(\.title)), expected)
        XCTAssertFalse(preview.leftovers.contains(where: \.isSelected))
        let trash = home.appendingPathComponent(".Trash")
        try files.createDirectory(at: trash, withIntermediateDirectories: true)
        try files.moveItem(at: row.url, to: trash.appendingPathComponent("Product.app"))
        let rows = await catalog.removedCandidates(installed: ["com.vendor.other"])
        XCTAssertEqual(Set(rows.map(\.bundleID)), ["com.vendor.product", "org.legacy.helper.sibling"])
        let removed = try XCTUnwrap(rows.first { $0.bundleID == row.bundleID })
        let (after, _) = await catalog.scan(removed, includeSystem: false)
        var result = try XCTUnwrap(after)
        XCTAssertEqual(Set(result.leftovers.map(\.title)), expected)
        for index in result.leftovers.indices { result.leftovers[index].isSelected = true }
        try bundle("Applications/Other.app/Contents/PlugIns/Widget.appex", "NET.WIDGET.EXTENSION")
        let report = try await catalog.clean(result, row: removed)
        XCTAssertEqual(report.trashedCount, 2)
        XCTAssertEqual(report.failedPaths.count, 1)
        XCTAssertFalse(files.fileExists(atPath: prefs.appendingPathComponent("org.legacy.helper.plist").path))
        for name in ["net.widget.extension", "org.shared.service", "org.legacy.helper.sibling"] {
            XCTAssertTrue(files.fileExists(atPath: prefs.appendingPathComponent(name + ".plist").path))
        }
    }

    func testInstalledComponentsAndInputMethodAreNotRemnants() async throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let files = FixtureFiles(root: home)
        defer { try? files.removeItem(at: home) }
        let catalog = ApplicationCatalog(home: home, files: files, isRegistered: { _ in false })
        func bundle(_ path: String, _ id: String) throws {
            let folder = home.appendingPathComponent(path + "/Contents")
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
            try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": id], format: .xml, options: 0)
                .write(to: folder.appendingPathComponent("Info.plist"))
        }
        let host = "Applications/Product.app"
        let input = "Library/Input Methods/Shape.app"
        let nested = [
            "Frameworks/Legacy.app": "org.legacy.cleanup",
            "PlugIns/Share.appex": "net.example.share",
            "XPCServices/Agent.xpc": "org.vendor.agent",
            "Library/LoginItems/Launch.app": "net.another.launch",
            "Helpers/Worker.app/Contents/PlugIns/Widget.appex": "com.other.widget",
            "Library/SystemExtensions/Filter.systemextension": "org.example.filter",
            "Resources/Tools.bundle": "org.vendor.tools"
        ]
        let independent = "com.vendor.other"
        let ids = Array(nested.values) + ["com.vendor.preference", "com.vendor.shapeinstaller", "net.agent.helper", independent]
        for id in ids {
            for name in ["Preferences/\(id).plist", "HTTPStorages/\(id)"] {
                let path = home.appendingPathComponent("Library/" + name)
                try files.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data([1]).write(to: path)
            }
        }
        let before = await catalog.removedCandidates(installed: [])
        let old = try XCTUnwrap(before.first { $0.bundleID == "org.legacy.cleanup" })
        let (snapshot, _) = await catalog.scan(old, includeSystem: false)
        var stale = try XCTUnwrap(snapshot)
        for i in stale.leftovers.indices { stale.leftovers[i].isSelected = true }
        try bundle(host, "com.vendor.product")
        for (path, id) in nested { try bundle(host + "/Contents/" + path, id.uppercased()) }
        try bundle(input, "com.vendor.input.shape")
        try bundle(input + "/Contents/Preference.app", "com.vendor.preference")
        let selector = home.appendingPathComponent(input + "/Contents/ShapeInstallerSelector")
        try Data().write(to: selector)
        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: selector.path)
        let agent = home.appendingPathComponent("Library/LaunchAgents/net.agent.helper.plist")
        try files.createDirectory(at: agent.deletingLastPathComponent(), withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: ["Label": "net.agent.helper", "ProgramArguments": [selector.path]],
            format: .xml, options: 0).write(to: agent)
        try bundle(".Trash/Legacy.app", old.bundleID)
        let rows = await catalog.removedCandidates(installed: ["com.vendor.product"])
        XCTAssertEqual(rows.map(\.bundleID), [independent])
        let (fresh, _) = await catalog.scan(old, includeSystem: false)
        XCTAssertNil(fresh)
        let report = try await catalog.clean(stale, row: old)
        XCTAssertEqual(report.trashedCount, 0)
        XCTAssertFalse(report.failedPaths.isEmpty)
        XCTAssertTrue(stale.leftovers.allSatisfy { files.fileExists(atPath: $0.url.path) })
    }

    func testIdentitySurvivesEmptyTrashAndPartialCleanup() async throws {
        let fm = FileManager.default
        let home = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: home) }
        let id = "dev.oneboardfixture.RandomID"
        let app = home.appendingPathComponent("Applications/Original Name.app")
        let contents = app.appendingPathComponent("Contents")
        try fm.createDirectory(at: contents, withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": id], format: .xml, options: 0)
            .write(to: contents.appendingPathComponent("Info.plist"))
        let cache = ApplicationIdentityCache(home: home)
        await ApplicationCatalog(home: home).rememberInstalled([app])
        let record = try XCTUnwrap(cache.read(id))
        XCTAssertEqual(record.title, "Original Name")
        XCTAssertNotNil(record.icon)
        try fm.removeItem(at: app)
        let catalog = ApplicationCatalog(home: home, files: FixtureFiles(root: home))
        let empty = await catalog.removedCandidates(installed: [])
        XCTAssertTrue(empty.isEmpty)
        for path in ["Preferences/\(id).plist", "Caches/\(id)"] {
            let url = home.appendingPathComponent("Library/\(path)")
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data([1]).write(to: url)
        }
        for count in [2, 1] {
            let rows = await catalog.removedCandidates(installed: [])
            let row = try XCTUnwrap(rows.first)
            XCTAssertEqual(row.title, record.title)
            let icon = await catalog.icon(for: row)
            XCTAssertNotNil(icon)
            let (scan, _) = await catalog.scan(row, includeSystem: false)
            var snapshot = try XCTUnwrap(scan)
            XCTAssertEqual(snapshot.leftovers.count, count)
            guard !snapshot.leftovers.isEmpty else { return }
            snapshot.leftovers[0].isSelected = true
            let report = try await catalog.clean(snapshot, row: row)
            XCTAssertEqual(report.trashedCount, 1)
            XCTAssertEqual(cache.read(id) != nil, count == 2)
        }
        XCTAssertTrue(cache.prune().isEmpty)
    }

    func testIdentityExpiryAndCapacity() throws {
        let fm = FileManager.default
        let home = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: home) }
        let directory = home.appendingPathComponent("Library/Caches/com.oneboard.mac/AppUninstallerIdentities")
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        for i in 0...ApplicationIdentityCache.limit {
            try Data().write(to: directory.appendingPathComponent("dev.fixture.\(i).identity"))
        }
        let expired = directory.appendingPathComponent("dev.fixture.expired.identity")
        try Data().write(to: expired)
        try fm.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -91 * 86400)], ofItemAtPath: expired.path)
        XCTAssertEqual(ApplicationIdentityCache(home: home).prune().count, ApplicationIdentityCache.limit)
        XCTAssertFalse(fm.fileExists(atPath: expired.path))
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: directory.path).count, ApplicationIdentityCache.limit)
    }

    func testStandaloneIntegrationsAndRemovedDiscovery() async throws {
        let fm = FileManager.default
        let home = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: home) }
        let library = home.appendingPathComponent("Library")
        let id = "dev.zcode.app"
        func make(_ path: String, _ bundle: String) throws {
            let contents = library.appendingPathComponent(path + "/Contents")
            try fm.createDirectory(at: contents, withIntermediateDirectories: true)
            let data = try PropertyListSerialization.data(fromPropertyList: [
                "CFBundleIdentifier": bundle, "NSServices": [["NSMessage": "runWorkflowAsService"]]
            ], format: .binary, options: 0)
            try data.write(to: contents.appendingPathComponent("Info.plist"))
        }
        try make("Services/Open in ZCode.workflow", id + ".finder-open-workflow")
        try make("Services/ZCode.workflow", "com.apple.Automator.example")
        try make("Services/Custom.workflow", "org.example.custom")
        try make("Services/Other.service", "org.example.other.service")
        try fm.createSymbolicLink(at: library.appendingPathComponent("Services/Alias.workflow"),
                                  withDestinationURL: library.appendingPathComponent("Services/Open in ZCode.workflow"))
        let catalog = ApplicationCatalog(home: home)
        let rows = await catalog.removedCandidates(installed: ["org.example.other"])
        XCTAssertEqual(rows.map(\.bundleID), [id])
        let installed = await catalog.removedCandidates(installed: [id.uppercased(), "org.example.other"])
        XCTAssertTrue(installed.isEmpty)
        try make("QuickLook/Preview.qlgenerator", id + ".quicklook")
        try make("Spotlight/Index.mdimporter", id + ".mdimporter")
        try make("PreferencePanes/Settings.prefPane", id + ".prefpane")
        try make("Contextual Menu Items/Menu.plugin", id + ".contextmenu")
        let app = TrashedAppInfo(bundleURL: home.appendingPathComponent("ZCode.app"), bundleID: id,
            appName: "ZCode", displayName: "", embeddedBundleIDs: [], appGroupIDs: [])
        let result = AppLeftoverScanner.scan(app: app, homeDirectory: home, darwinCacheDir: nil, darwinTempDir: nil)
        XCTAssertEqual(Set(result.leftovers.map(\.title)), ["Open in ZCode.workflow", "Preview.qlgenerator",
            "Index.mdimporter", "Settings.prefPane", "Menu.plugin"])
        XCTAssertTrue(result.leftovers.allSatisfy { !$0.isSelected && AppLeftoverScanner.exactResidue($0.url, id: id) })
    }

    func testSecondaryEvidenceAndExactRemovedFiles() async throws {
        let fm = FileManager.default
        let home = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: home) }
        let library = home.appendingPathComponent("Library")
        let id = "org.example.cleanupfixture"
        let catalog = ApplicationCatalog(home: home)
        func file(_ relative: String) throws -> URL {
            let url = library.appendingPathComponent(relative)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data().write(to: url)
            return url
        }
        _ = try file("Preferences/\(id).plist")
        _ = try file("Cookies/\(id).sibling.binarycookies")
        let unrelated = await catalog.removedCandidates(installed: [])
        XCTAssertTrue(unrelated.isEmpty)
        let cookie = try file("Cookies/\(id).binarycookies")
        let candidates = await catalog.removedCandidates(installed: [])
        XCTAssertEqual(candidates.map(\.bundleID), [id])
        XCTAssertTrue(AppLeftoverScanner.exactResidue(cookie, id: id))
        for path in ["Preferences/ByHost/\(id).\(UUID().uuidString).plist", "Saved Application State/\(id).savedState",
                     "LaunchAgents/\(id).plist", "Logs/\(id).log", "WebKit/\(id)", "Application Scripts/\(id)"] {
            XCTAssertTrue(AppLeftoverScanner.exactResidue(try file(path), id: id))
        }
        XCTAssertFalse(AppLeftoverScanner.exactResidue(try file("Preferences/ByHost/\(id).sibling.plist"), id: id))
    }

    @MainActor
    func testAutomaticDiscoveryAndCleanupRefresh() async throws {
        let fm = FileManager.default
        let home = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: home) }
        let id = "org.fixture.uninstaller"
        let prefs = home.appendingPathComponent("Library/Preferences/\(id).plist")
        let cache = home.appendingPathComponent("Library/Caches/\(id)")
        for url in [prefs, cache] {
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data([1]).write(to: url)
        }
        let model = ApplicationManager(catalog: ApplicationCatalog(home: home, files: FixtureFiles(root: home)))
        func waitUntil(_ condition: () -> Bool) async throws {
            for _ in 0..<500 {
                if condition() { return }
                try await Task.sleep(nanoseconds: 20_000_000)
            }
            throw CocoaError(.fileReadUnknown)
        }
        model.reload()
        try await waitUntil { !model.loading && model.removed.count == 1 }
        model.changeScope(.removed)
        model.query = "fixture"
        try await waitUntil { !model.scanning }
        let row = try XCTUnwrap(model.selection)
        XCTAssertEqual(row.title, "Uninstaller")
        XCTAssertEqual(row.subtitle, id)
        XCTAssertEqual(model.result?.leftovers.count, 2)
        let index = try XCTUnwrap(model.result?.leftovers.firstIndex { $0.url.resolvingSymlinksInPath().path == prefs.resolvingSymlinksInPath().path })
        model.result?.leftovers[index].isSelected = true
        model.perform(uninstall: false)
        try await waitUntil { !model.working && !model.scanning }
        XCTAssertFalse(fm.fileExists(atPath: prefs.path))
        XCTAssertEqual(model.visible.count, 1)
        XCTAssertEqual(model.result?.leftovers.map(\.url.lastPathComponent), [id])
        let last = try XCTUnwrap(model.result?.leftovers.firstIndex { $0.url.resolvingSymlinksInPath().path == cache.resolvingSymlinksInPath().path })
        model.result?.leftovers[last].isSelected = true
        model.perform(uninstall: false)
        try await waitUntil { !model.working && !model.scanning }
        XCTAssertFalse(fm.fileExists(atPath: cache.path))
        XCTAssertTrue(model.visible.isEmpty)
        XCTAssertTrue(model.removed.isEmpty)
        XCTAssertNil(model.selection)
        XCTAssertNil(model.result)
        XCTAssertFalse(model.message.isEmpty)
        XCTAssertEqual(model.query, "fixture")
    }

    func testRemovedAppPresentationKeepsIdentitySeparate() async throws {
        let id = "com.navicat.NavicatPremiumLite"
        let fm = FileManager.default
        let home = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: home) }
        for name in ["Preferences/\(id).plist", "Caches/\(id)", "Caches/Navicat Premium Lite"] {
            let url = home.appendingPathComponent("Library/\(name)")
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data([1]).write(to: url)
        }
        let catalog = ApplicationCatalog(home: home)
        let candidates = await catalog.removedCandidates(installed: [])
        let item = try XCTUnwrap(candidates.first)
        XCTAssertEqual(item.title, "Navicat Premium Lite")
        XCTAssertEqual(item.subtitle, id)
        let icon = await catalog.icon(for: item)
        XCTAssertNil(icon)
        let (scan, _) = await catalog.scan(item, includeSystem: false)
        XCTAssertEqual(scan?.leftovers.count, 2)
        let remembered = await catalog.removedCandidates(installed: [], knownNames: [id.lowercased(): "原应用名称"])
        XCTAssertEqual(remembered.first?.title, "原应用名称")
        let package = home.appendingPathComponent(".Trash/Original.app/Contents")
        try fm.createDirectory(at: package, withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": id], format: .xml, options: 0)
            .write(to: package.appendingPathComponent("Info.plist"))
        let trashed = await catalog.removedCandidates(installed: [])
        let original = try XCTUnwrap(trashed.first)
        XCTAssertEqual(original.title, "Original")
        let originalIcon = await catalog.icon(for: original)
        XCTAssertNotNil(originalIcon)
        XCTAssertEqual(ManagedApplication.residualTitle(for: "dev.example.mac"), "Example")
    }

    func testIndividualServicesAndProtectedApplications() {
        XCTAssertEqual(AppLeftoverScanner.resetService("kTCCServiceCamera"), "Camera")
        XCTAssertEqual(AppLeftoverScanner.resetService("kTCCServiceMicrophone"), "Microphone")
        XCTAssertEqual(AppLeftoverScanner.resetService("kTCCServiceAccessibility"), "Accessibility")
        XCTAssertEqual(AppLeftoverScanner.resetService("kTCCServiceScreenCapture"), "ScreenCapture")
        XCTAssertEqual(AppLeftoverScanner.resetService("kTCCServiceSystemPolicyAllFiles"), "SystemPolicyAllFiles")
        XCTAssertTrue(AppLeftoverScanner.requiresAdminReset("kTCCServiceAccessibility"))
        XCTAssertTrue(AppLeftoverScanner.requiresAdminReset("kTCCServiceScreenCapture"))
        XCTAssertTrue(AppLeftoverScanner.requiresAdminReset("kTCCServiceSystemPolicyAllFiles"))
        XCTAssertFalse(AppLeftoverScanner.requiresAdminReset("kTCCServiceCamera"))
        XCTAssertNil(AppLeftoverScanner.resetService("kTCCServiceAll"))
        XCTAssertTrue(PluginApplicationPolicy.protectedID("com.apple.Safari"))
        XCTAssertTrue(PluginApplicationPolicy.protectedID("com.oneboard.mac"))
        XCTAssertFalse(PluginApplicationPolicy.canTrash(URL(fileURLWithPath: "/System/Applications/Example.app"), id: "sample.app"))
    }

    func testOnlySelectedServiceIsReset() {
        let app = TrashedAppInfo(bundleURL: URL(fileURLWithPath: "/tmp/Sample.app"), bundleID: "test.example.app",
            appName: "Sample", displayName: "Sample", embeddedBundleIDs: [], appGroupIDs: [])
        let permissions = ["Camera","Microphone","UnknownCustom"].map {
            AppPermissionItem(id: $0, serviceKey: "kTCCService" + $0, displayName: $0, symbolName: "",
                canAutoReset: $0 != "UnknownCustom", systemSettingsURLString: "", isSelected: $0 != "Microphone")
        }
        let result = AppUninstallScanResult(app: app, leftovers: [], permissions: permissions)
        var calls: [String] = []
        let report = AppLeftoverCleaner.clean(result: result, isRegistered: { _ in true }, reset: { service, id in
            calls.append(service + ":" + id)
            return true
        }, resetAdmin: { _, _ in
            XCTFail("不应触发管理员重置")
            return []
        }, remainingGrants: { _ in [] })
        XCTAssertEqual(calls, ["Camera:test.example.app"])
        XCTAssertEqual(report.resetPermissionsCount, 1)
        XCTAssertEqual(report.trashedCount, 0)
    }

    func testUnregisteredClientSkipsBothResetsAndKeepsFileResidues() async throws {
        let fm = FileManager.default
        let home = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: home) }
        let id = "org.fixture.missing" + UUID().uuidString
        XCTAssertFalse(AppLeftoverScanner.registeredClient(id))
        let dbURL = home.appendingPathComponent("Library/Application Support/com.apple.TCC/TCC.db")
        try fm.createDirectory(at: dbURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(dbURL.path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        let sql = """
        CREATE TABLE access (service TEXT, client TEXT, client_type INTEGER, auth_value INTEGER);
        INSERT INTO access VALUES ('kTCCServiceAccessibility', '\(id)', 0, 2);
        INSERT INTO access VALUES ('kTCCServiceScreenCapture', '\(id)', 0, 2);
        """
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
        let catalog = ApplicationCatalog(home: home, files: FixtureFiles(root: home))
        let hidden = await catalog.removedCandidates(installed: [])
        XCTAssertTrue(hidden.isEmpty)
        for name in ["Preferences/\(id).plist", "Caches/\(id)"] {
            let file = home.appendingPathComponent("Library/\(name)")
            try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data([1]).write(to: file)
        }
        let rows = await catalog.removedCandidates(installed: [])
        let row = try XCTUnwrap(rows.first)
        let (scan, _) = await catalog.scan(row, includeSystem: false)
        var snapshot = try XCTUnwrap(scan)
        XCTAssertEqual(snapshot.leftovers.count, 2)
        XCTAssertTrue(snapshot.permissions.isEmpty)
        snapshot.permissions = AppLeftoverScanner.scanTCCPermissions(for: id, homeDirectory: home, isRegistered: { _ in true })
        for i in snapshot.permissions.indices { snapshot.permissions[i].isSelected = true }
        for i in snapshot.leftovers.indices { snapshot.leftovers[i].isSelected = true }
        let report = AppLeftoverCleaner.clean(result: snapshot, fileManager: FixtureFiles(root: home),
            reset: { _, _ in XCTFail("不应请求重置"); return false },
            resetAdmin: { _, _ in XCTFail("不应请求管理员权限"); return [] })
        XCTAssertEqual(report.failedPaths.count, 2)
        XCTAssertEqual(report.resetPermissionsCount, 0)
        XCTAssertEqual(report.trashedCount, 2)
    }

    func testFullDiskResetStillGrantedIsFailure() {
        let app = TrashedAppInfo(bundleURL: URL(fileURLWithPath: "/tmp/Removed.app"), bundleID: "org.fixture.removed",
            appName: "Removed", displayName: "Removed", embeddedBundleIDs: [], appGroupIDs: [])
        let grant = AppPermissionItem(id: "sys:disk", serviceKey: "kTCCServiceSystemPolicyAllFiles",
            displayName: "完全磁盘访问", symbolName: "", canAutoReset: true, requiresAdmin: true,
            systemSettingsURLString: "", isSelected: true)
        let snapshot = AppUninstallScanResult(app: app, leftovers: [], permissions: [grant])
        let report = AppLeftoverCleaner.clean(result: snapshot, isRegistered: { _ in true }, resetAdmin: { services, id in
            XCTAssertEqual(services, ["SystemPolicyAllFiles"])
            XCTAssertEqual(id, app.bundleID)
            return Set(services)
        }, remainingGrants: { _ in [grant] })
        XCTAssertEqual(report.resetPermissionsCount, 0)
        XCTAssertEqual(report.failedPaths, [grant.displayName])
    }

    func testAdminPermissionBatchReset() {
        let app = TrashedAppInfo(bundleURL: URL(fileURLWithPath: "/tmp/Ice.app"), bundleID: "com.jordanbaird.Ice",
            appName: "Ice", displayName: "Ice", embeddedBundleIDs: [], appGroupIDs: [])
        let permissions = [
            AppPermissionItem(id: "sys:acc", serviceKey: "kTCCServiceAccessibility", displayName: "辅助功能",
                symbolName: "accessibility", canAutoReset: true, requiresAdmin: true, systemSettingsURLString: "", isSelected: true),
            AppPermissionItem(id: "sys:sc", serviceKey: "kTCCServiceScreenCapture", displayName: "屏幕录制",
                symbolName: "record.circle", canAutoReset: true, requiresAdmin: true, systemSettingsURLString: "", isSelected: true),
            AppPermissionItem(id: "user:cam", serviceKey: "kTCCServiceCamera", displayName: "摄像头",
                symbolName: "camera.fill", canAutoReset: true, requiresAdmin: false, systemSettingsURLString: "", isSelected: false),
        ]
        let result = AppUninstallScanResult(app: app, leftovers: [], permissions: permissions)
        var adminCalls: [([String], String)] = []
        let report = AppLeftoverCleaner.clean(result: result, isRegistered: { _ in true }, reset: { _, _ in
            XCTFail("未勾选用户级权限")
            return false
        }, resetAdmin: { services, bundleID in
            adminCalls.append((services, bundleID))
            return Set(["Accessibility"])
        }, remainingGrants: { _ in [] })
        XCTAssertEqual(adminCalls.count, 1)
        XCTAssertEqual(Set(adminCalls[0].0), Set(["Accessibility", "ScreenCapture"]))
        XCTAssertEqual(adminCalls[0].1, "com.jordanbaird.Ice")
        XCTAssertEqual(report.resetPermissionsCount, 1)
        XCTAssertEqual(report.failedPaths, ["屏幕录制"])
    }

    @MainActor
    func testSequentialCleanupRefreshesBothRemovedApps() async throws {
        let fm = FileManager.default
        let home = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: home) }
        let ids = ["org.fixture.firstapp", "org.fixture.secondapp"]
        for id in ids {
            let prefs = home.appendingPathComponent("Library/Preferences/\(id).plist")
            let cache = home.appendingPathComponent("Library/Caches/\(id)")
            for url in [prefs, cache] {
                try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data([1]).write(to: url)
            }
        }
        let model = ApplicationManager(catalog: ApplicationCatalog(home: home, files: FixtureFiles(root: home)))
        func waitUntil(_ condition: () -> Bool) async throws {
            for _ in 0..<500 {
                if condition() { return }
                try await Task.sleep(nanoseconds: 20_000_000)
            }
            throw CocoaError(.fileReadUnknown)
        }
        model.reload()
        try await waitUntil { !model.loading && model.removed.count == 2 }
        model.changeScope(.removed)
        try await waitUntil { !model.scanning }
        XCTAssertEqual(model.removed.count, 2)

        // 清理第一个应用
        for i in model.result?.leftovers.indices ?? 0..<0 { model.result?.leftovers[i].isSelected = true }
        model.perform(uninstall: false)
        try await waitUntil { !model.working && !model.scanning && model.removed.count == 1 }
        XCTAssertEqual(model.removed.count, 1)

        // 清理第二个应用
        for i in model.result?.leftovers.indices ?? 0..<0 { model.result?.leftovers[i].isSelected = true }
        model.perform(uninstall: false)
        try await waitUntil { !model.working && !model.scanning && model.removed.isEmpty }
        XCTAssertTrue(model.removed.isEmpty)
        XCTAssertNil(model.selection)
        XCTAssertNil(model.result)
    }

    func testRemovedCandidatesIncludeSystemTCCWithoutFiles() async throws {
        let fm = FileManager.default
        let home = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: home) }
        let sysTCC = home.appendingPathComponent("system-TCC.db")
        try fm.createDirectory(at: home, withIntermediateDirectories: true)

        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(sysTCC.path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        let sql = """
        CREATE TABLE access (service TEXT, client TEXT, client_type INTEGER, auth_value INTEGER);
        INSERT INTO access VALUES ('kTCCServiceAccessibility', 'com.example.allowed', 0, 2);
        INSERT INTO access VALUES ('kTCCServiceSystemPolicyAllFiles', 'com.example.denied', 0, 0);
        INSERT INTO access VALUES ('kTCCServiceSystemPolicyAllFiles', 'com.example.allowed', 0, 2);
        INSERT INTO access VALUES ('kTCCServiceCamera', 'com.example.allowed', 0, 0);
        INSERT INTO access VALUES ('kTCCServiceCamera', 'com.example.unknown', 0, 1);
        INSERT INTO access VALUES ('kTCCServicePhotos', 'com.example.limited', 0, 3);
        INSERT INTO access VALUES ('kTCCServiceUnknown', 'com.example.unhandled', 0, 2);
        INSERT INTO access VALUES ('kTCCServiceCamera', 'com.example.path', 1, 2);
        """
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)

        let unregistered = ApplicationCatalog(home: home, isRegistered: { _ in false })
        let hidden = await unregistered.removedCandidates(installed: [], systemTCC: sysTCC)
        XCTAssertTrue(hidden.isEmpty)
        let catalog = ApplicationCatalog(home: home, files: FixtureFiles(root: home), isRegistered: { _ in true })
        let rows = await catalog.removedCandidates(installed: [], systemTCC: sysTCC)
        let ids = Set(rows.map(\.bundleID))
        XCTAssertTrue(ids.contains("com.example.allowed"))
        XCTAssertEqual(ids, ["com.example.allowed", "com.example.limited"])
        let grants = AppLeftoverScanner.scanTCCPermissions(for: "com.example.allowed", homeDirectory: home, systemTCC: sysTCC, isRegistered: { _ in true })
        XCTAssertEqual(Set(grants.map(\.serviceKey)), ["kTCCServiceAccessibility", "kTCCServiceSystemPolicyAllFiles"])
        XCTAssertTrue(grants.allSatisfy { $0.canAutoReset && $0.requiresAdmin && !$0.isSelected })
        let limited = AppLeftoverScanner.scanTCCPermissions(for: "com.example.limited", homeDirectory: home, systemTCC: sysTCC, isRegistered: { _ in true })
        XCTAssertEqual(limited.first?.canAutoReset, false)
        XCTAssertTrue(limited.first?.systemSettingsURLString.contains("Privacy_Photos") == true)
    }

    @MainActor
    func testReturnFromSettingsPreservesChecksAndRemovesLastGrant() async throws {
        let fm = FileManager.default
        let home = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: home) }
        let url = home.appendingPathComponent("Library/Application Support/com.apple.TCC/TCC.db")
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        let sql = """
        CREATE TABLE access (service TEXT, client TEXT, client_type INTEGER, auth_value INTEGER);
        INSERT INTO access VALUES ('kTCCServiceCamera', 'org.fixture.grants', 0, 2);
        INSERT INTO access VALUES ('kTCCServiceMicrophone', 'org.fixture.grants', 0, 2);
        INSERT INTO access VALUES ('kTCCServiceSystemPolicyAllFiles', 'org.fixture.denied', 0, 0);
        """
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
        let model = ApplicationManager(catalog: ApplicationCatalog(home: home, isRegistered: { _ in true }))
        model.scope = .removed
        model.reload()
        func settle() async throws {
            for _ in 0..<200 {
                if !model.loading && !model.scanning { return }
                try await Task.sleep(nanoseconds: 20_000_000)
            }
            XCTFail("复查超时")
        }
        try await settle()
        XCTAssertEqual(model.removed.map(\.bundleID), ["org.fixture.grants"])
        guard let i = model.result?.permissions.firstIndex(where: { $0.serviceKey == "kTCCServiceCamera" }) else {
            return XCTFail("缺少相机授权")
        }
        model.result?.permissions[i].isSelected = true
        let event = Notification(name: NSWindow.didBecomeKeyNotification)
        XCTAssertEqual(sqlite3_exec(db, "UPDATE access SET auth_value=0 WHERE service='kTCCServiceMicrophone'", nil, nil, nil), SQLITE_OK)
        model.windowDidBecomeKey(event)
        try await settle()
        XCTAssertEqual(model.result?.permissions.count, 1)
        XCTAssertEqual(model.result?.permissions.first?.isSelected, true)
        XCTAssertEqual(sqlite3_exec(db, "UPDATE access SET auth_value=0", nil, nil, nil), SQLITE_OK)
        model.windowDidBecomeKey(event)
        try await settle()
        XCTAssertNil(model.selection)
        XCTAssertTrue(model.removed.isEmpty)
        model.windowWillClose(event)
    }

    func testUninstallerHelperScriptMarkersAndWhitelist() {
        let body = OneBoardUninstallerHelper.helperBody
        XCTAssertTrue(OneBoardUninstallerHelper.isCurrentHelperScript(body))
        XCTAssertFalse(OneBoardUninstallerHelper.isCurrentHelperScript("#!/bin/sh\necho old"))
        XCTAssertTrue(body.contains("--reset-tcc"))
        XCTAssertTrue(body.contains("--trash-system-file"))
        XCTAssertTrue(body.contains("--uninstall"))
        XCTAssertTrue(body.contains("Accessibility|ScreenCapture|SystemPolicyAllFiles|ListenEvent|PostEvent"))
        XCTAssertFalse(body.contains("tccutil reset All"))
    }

    func testScannerFindsBlenderLikeLeftoversIncludingExtensionsDarwinCacheAndSharedFileList() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("OneBoard.UninstallerTest.\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }

        let home = root.appendingPathComponent("home", isDirectory: true)
        let darwinCache = root.appendingPathComponent("darwin-c", isDirectory: true)
        let appSupport = home.appendingPathComponent("Library/Application Support", isDirectory: true)
        let containers = home.appendingPathComponent("Library/Containers", isDirectory: true)
        let scripts = home.appendingPathComponent("Library/Application Scripts", isDirectory: true)
        let sharedFileList = home.appendingPathComponent(
            "Library/Application Support/com.apple.sharedfilelist/com.apple.LSSharedFileList.ApplicationRecentDocuments",
            isDirectory: true
        )

        for dir in [
            appSupport.appendingPathComponent("Blender", isDirectory: true),
            appSupport.appendingPathComponent("UnrelatedApp", isDirectory: true),
            containers.appendingPathComponent("org.blenderfoundation.blender.thumbnailer", isDirectory: true),
            scripts.appendingPathComponent("org.blenderfoundation.blender.thumbnailer", isDirectory: true),
            darwinCache.appendingPathComponent("org.blenderfoundation.blender", isDirectory: true),
            sharedFileList,
        ] {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        try Data("recent".utf8).write(to: sharedFileList.appendingPathComponent("org.blenderfoundation.blender.sfl4"))
        try Data("cache".utf8).write(to: darwinCache.appendingPathComponent("org.blenderfoundation.blender/data.bin"))

        let appInfo = TrashedAppInfo(
            bundleURL: home.appendingPathComponent(".Trash/Blender.app"),
            bundleID: "org.blenderfoundation.blender",
            appName: "Blender",
            displayName: "Blender",
            embeddedBundleIDs: ["org.blenderfoundation.blender.thumbnailer"],
            appGroupIDs: []
        )

        let result = AppLeftoverScanner.scan(
            app: appInfo,
            includeSystemLibrary: false,
            homeDirectory: home,
            darwinCacheDir: darwinCache,
            darwinTempDir: nil,
            fileManager: fm
        )

        let titles = Set(result.leftovers.map(\.title))
        XCTAssertTrue(titles.contains("Blender"))
        XCTAssertTrue(titles.contains("org.blenderfoundation.blender.thumbnailer"))
        XCTAssertTrue(titles.contains("org.blenderfoundation.blender"))
        XCTAssertTrue(titles.contains("org.blenderfoundation.blender.sfl4"))
        XCTAssertFalse(titles.contains("UnrelatedApp"))
    }

    func testMatcherRejectsShortNamesProtectedPrefixesAndSubstringFalsePositives() {
        let opera = TrashedAppInfo(
            bundleURL: URL(fileURLWithPath: "/tmp/Opera.app"),
            bundleID: "com.operasoftware.Opera",
            appName: "Opera",
            displayName: "Opera",
            embeddedBundleIDs: [],
            appGroupIDs: []
        )
        XCTAssertTrue(AppLeftoverScanner.matches(entryName: "com.operasoftware.Opera.plist", app: opera))
        XCTAssertTrue(AppLeftoverScanner.matches(entryName: "Opera", app: opera))
        XCTAssertFalse(AppLeftoverScanner.matches(entryName: "operations.pdf", app: opera))
        XCTAssertFalse(AppLeftoverScanner.matches(entryName: "com.oneboard.mac.plist", app: opera))
        XCTAssertFalse(AppLeftoverScanner.matches(entryName: "com.apple.Opera.plist", app: opera))

        let shortApp = TrashedAppInfo(
            bundleURL: URL(fileURLWithPath: "/tmp/Arc.app"),
            bundleID: "company.thebrowser.Browser",
            appName: "Arc",
            displayName: "Arc",
            embeddedBundleIDs: [],
            appGroupIDs: []
        )
        XCTAssertFalse(AppLeftoverScanner.matches(entryName: "Arc", app: shortApp))
        XCTAssertTrue(AppLeftoverScanner.matches(entryName: "company.thebrowser.Browser", app: shortApp))
    }

    func testCleanupReportSummaryOmitsZeroPermissionsCount() {
        let filesOnly = AppCleanupReport(trashedCount: 10, freedBytes: 4_900_000, resetPermissionsCount: 0, failedPaths: [])
        XCTAssertFalse(filesOnly.summaryText.contains("权限"))
        XCTAssertTrue(filesOnly.summaryText.contains("10"))

        let permsOnly = AppCleanupReport(trashedCount: 0, freedBytes: 0, resetPermissionsCount: 2, failedPaths: [])
        XCTAssertFalse(permsOnly.summaryText.contains("废纸篓"))
        XCTAssertTrue(permsOnly.summaryText.contains("2"))

        let withFailures = AppCleanupReport(trashedCount: 1, freedBytes: 1024, resetPermissionsCount: 0, failedPaths: ["/Library/Foo"])
        XCTAssertTrue(withFailures.summaryText.contains("1 项失败"))
    }
}
