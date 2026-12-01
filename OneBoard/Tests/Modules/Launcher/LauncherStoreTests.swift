import GRDB
import XCTest
@testable import OneBoardKit

final class LauncherStoreTests: XCTestCase {
    private func makeTestDB() throws -> (DatabaseManager, PrivateDataRepository) {
        let queue = try DatabaseQueue()
        var migrator = DatabaseMigrator()
        migrator.registerMigration(V5_CreatePrivateDataTables.identifier) { db in
            try V5_CreatePrivateDataTables.migrate(db)
        }
        migrator.registerMigration("v12_launcher_state") { db in
            try LauncherStore.migrate(db)
        }
        try migrator.migrate(queue)
        return (DatabaseManager(queue: queue), PrivateDataRepository(queue: queue))
    }

    private func makeApp(bundleID: String, name: String, isUtility: Bool = false) -> InstalledAppEntry {
        InstalledAppEntry(
            bundleID: bundleID,
            appURL: URL(fileURLWithPath: "/Applications/\(name).app"),
            localizedName: name,
            englishName: name,
            isUtility: isUtility,
            searchEntry: SearchIndexEntry(text: name)
        )
    }

    func testInitialReconcileGroupsUtilitiesFolderAndPaginates() throws {
        let apps = [
            makeApp(bundleID: "com.apple.Safari", name: "Safari"),
            makeApp(bundleID: "com.tencent.xinWeChat", name: "微信"),
            makeApp(bundleID: "com.apple.Terminal", name: "终端", isUtility: true),
            makeApp(bundleID: "com.apple.ActivityMonitor", name: "活动监视器", isUtility: true),
        ]

        let layout = LauncherStore.reconcileLayout(nil, apps: apps, columns: 7, rows: 5)
        XCTAssertEqual(layout.pages.count, 1)
        XCTAssertEqual(layout.pages[0].count, 3)

        let folderItem = layout.pages[0].last
        guard case .folder(let folder)? = folderItem else {
            return XCTFail("Expected utilities folder")
        }
        XCTAssertEqual(folder.appBundleIDs, ["com.apple.Terminal", "com.apple.ActivityMonitor"])
    }

    func testIncrementalReconcileRemovesUninstalledAppendsNewAndRespectsHidden() throws {
        let (db, privateRepo) = try makeTestDB()
        let store = LauncherStore(dbManager: db, privateRepository: privateRepo)

        let initialApps = [
            makeApp(bundleID: "com.app.one", name: "One"),
            makeApp(bundleID: "com.app.two", name: "Two"),
            makeApp(bundleID: "com.app.hidden", name: "Hidden"),
        ]
        var state = LauncherStore.reconcileLayout(nil, apps: initialApps)
        state.hiddenBundleIDs.insert("com.app.hidden")
        try store.saveLayout(state)

        let updatedApps = [
            makeApp(bundleID: "com.app.one", name: "One"),
            makeApp(bundleID: "com.app.hidden", name: "Hidden"),
            makeApp(bundleID: "com.app.three", name: "Three"),
        ]
        let loaded = try store.loadLayout()
        let reconciled = LauncherStore.reconcileLayout(loaded, apps: updatedApps)
        let flatIDs = reconciled.pages.flatMap { $0 }.map(\.id)

        XCTAssertTrue(flatIDs.contains("app:com.app.one"))
        XCTAssertTrue(flatIDs.contains("app:com.app.three"))
        XCTAssertFalse(flatIDs.contains("app:com.app.two"))
        XCTAssertFalse(flatIDs.contains("app:com.app.hidden"))

        // CloudSync 镜像恢复
        try store.saveLayout(reconciled, syncToCloud: true)
        let restored = try store.restoreLayoutFromCloudIfAvailable()
        XCTAssertEqual(restored, reconciled)
    }

    func testUsageStatsPersistAndIncrement() throws {
        let (db, privateRepo) = try makeTestDB()
        let store = LauncherStore(dbManager: db, privateRepository: privateRepo)

        store.recordUsage(itemID: "app:com.tencent.xinWeChat", at: Date(timeIntervalSince1970: 1_700_000_000))
        store.recordUsage(itemID: "app:com.tencent.xinWeChat", at: Date(timeIntervalSince1970: 1_700_000_100))

        let stats = store.usageMap()
        XCTAssertEqual(stats["app:com.tencent.xinWeChat"]?.useCount, 2)
    }

    func testLaunchpadGridNavigationComputesExpectedIndices() {
        XCTAssertEqual(LaunchpadViewModel.nextGridIndex(current: 0, count: 12, columns: 5, direction: .right), 1)
        XCTAssertEqual(LaunchpadViewModel.nextGridIndex(current: 0, count: 12, columns: 5, direction: .left), 0)
        XCTAssertEqual(LaunchpadViewModel.nextGridIndex(current: 1, count: 12, columns: 5, direction: .down), 6)
        XCTAssertEqual(LaunchpadViewModel.nextGridIndex(current: 6, count: 12, columns: 5, direction: .up), 1)
        XCTAssertEqual(LaunchpadViewModel.nextGridIndex(current: 9, count: 12, columns: 5, direction: .down), 9)
    }

    @MainActor
    func testMergeTwoAppsCreatesFolderAndReturnsFolder() throws {
        let (db, privateRepo) = try makeTestDB()
        let store = LauncherStore(dbManager: db, privateRepository: privateRepo)
        let viewModel = LaunchpadViewModel(appIndex: .shared, store: store, observeAppIndex: false)
        viewModel.layoutState = LaunchpadLayoutState(
            pages: [[.app(bundleID: "com.app.a"), .app(bundleID: "com.app.b")]],
            hiddenBundleIDs: [],
            columns: 7,
            rows: 5
        )

        let created = viewModel.mergeIntoFolder(draggedAppID: "app:com.app.b", targetItemID: "app:com.app.a")
        XCTAssertNotNil(created)
        XCTAssertEqual(created?.appBundleIDs, ["com.app.a", "com.app.b"])
        XCTAssertEqual(viewModel.layoutState.pages[0].count, 1)
        if case .folder(let folder) = viewModel.layoutState.pages[0][0] {
            XCTAssertEqual(folder.id, created?.id)
            viewModel.openFolder(folder)
            XCTAssertEqual(viewModel.openedFolderID, folder.id)
        } else {
            XCTFail("Expected merged folder")
        }
    }

    @MainActor
    func testMergeAppIntoExistingFolderAppendsAndReturnsUpdatedFolder() throws {
        let (db, privateRepo) = try makeTestDB()
        let store = LauncherStore(dbManager: db, privateRepository: privateRepo)
        let viewModel = LaunchpadViewModel(appIndex: .shared, store: store, observeAppIndex: false)
        let existingFolder = LaunchpadFolder(name: "Tools", appBundleIDs: ["com.app.a", "com.app.b"])
        viewModel.layoutState = LaunchpadLayoutState(
            pages: [[.folder(existingFolder), .app(bundleID: "com.app.c")]],
            hiddenBundleIDs: [],
            columns: 7,
            rows: 5
        )

        let updated = viewModel.mergeIntoFolder(draggedAppID: "app:com.app.c", targetItemID: "folder:\(existingFolder.id.uuidString)")
        XCTAssertEqual(updated?.id, existingFolder.id)
        XCTAssertEqual(updated?.appBundleIDs, ["com.app.a", "com.app.b", "com.app.c"])
        XCTAssertEqual(viewModel.layoutState.pages[0].count, 1)
    }

    @MainActor
    func testMoveAppOutOfFolderExtractsAndDissolvesSingleItemFolder() throws {
        let (db, privateRepo) = try makeTestDB()
        let store = LauncherStore(dbManager: db, privateRepository: privateRepo)
        let viewModel = LaunchpadViewModel(appIndex: .shared, store: store, observeAppIndex: false)

        let twoAppFolder = LaunchpadFolder(name: "Pair", appBundleIDs: ["com.app.a", "com.app.b"])
        viewModel.layoutState = LaunchpadLayoutState(
            pages: [[.folder(twoAppFolder)]],
            hiddenBundleIDs: [],
            columns: 7,
            rows: 5
        )
        viewModel.openFolder(twoAppFolder)
        viewModel.moveAppOutOfFolder(bundleID: "com.app.b", folderID: twoAppFolder.id, persist: false)
        XCTAssertNil(viewModel.openedFolderID)
        XCTAssertEqual(viewModel.layoutState.pages[0], [.app(bundleID: "com.app.a"), .app(bundleID: "com.app.b")])

        let threeAppFolder = LaunchpadFolder(name: "Trio", appBundleIDs: ["com.app.a", "com.app.b", "com.app.c"])
        viewModel.layoutState = LaunchpadLayoutState(
            pages: [[.folder(threeAppFolder)]],
            hiddenBundleIDs: [],
            columns: 7,
            rows: 5
        )
        viewModel.moveAppOutOfFolder(bundleID: "com.app.c", folderID: threeAppFolder.id, persist: false)
        XCTAssertEqual(viewModel.layoutState.pages[0].count, 2)
        if case .folder(let remainingFolder) = viewModel.layoutState.pages[0][0] {
            XCTAssertEqual(remainingFolder.appBundleIDs, ["com.app.a", "com.app.b"])
        } else {
            XCTFail("Expected folder to remain with 2 apps")
        }
        XCTAssertEqual(viewModel.layoutState.pages[0][1], .app(bundleID: "com.app.c"))
    }
}
