import GRDB
import XCTest
@testable import OneBoardKit
@testable import OneBoardPersistence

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

    @MainActor
    func testMoveItemToPageIndexSupportsRightwardLeftwardAndCrossPage() throws {
        let (db, privateRepo) = try makeTestDB()
        let store = LauncherStore(dbManager: db, privateRepository: privateRepo)
        let viewModel = LaunchpadViewModel(appIndex: .shared, store: store, observeAppIndex: false)
        let page0 = ["a", "b", "c", "d"].map { LaunchpadItem.app(bundleID: "com.app.\($0)") }
        let page1 = ["e", "f"].map { LaunchpadItem.app(bundleID: "com.app.\($0)") }
        viewModel.layoutState = LaunchpadLayoutState(
            pages: [page0, page1],
            hiddenBundleIDs: [],
            columns: 2,
            rows: 2
        )
        viewModel.currentPage = 0

        // 1. 同页向右移动到紧邻后一位（原 bug 的 no-op 场景）
        XCTAssertTrue(viewModel.moveItem(draggedID: "app:com.app.a", toPage: 0, index: 1, persist: false))
        XCTAssertEqual(viewModel.layoutState.pages[0].map(\.id), ["app:com.app.b", "app:com.app.a", "app:com.app.c", "app:com.app.d"])

        // 2. 同页向右移动到最后一格
        XCTAssertTrue(viewModel.moveItem(draggedID: "app:com.app.a", toPage: 0, index: 3, persist: false))
        XCTAssertEqual(viewModel.layoutState.pages[0].map(\.id), ["app:com.app.b", "app:com.app.c", "app:com.app.d", "app:com.app.a"])

        // 3. 移动到相同位置返回 false
        XCTAssertFalse(viewModel.moveItem(draggedID: "app:com.app.a", toPage: 0, index: 3, persist: false))

        // 4. 同页向左移动到第 0 格
        XCTAssertTrue(viewModel.moveItem(draggedID: "app:com.app.a", toPage: 0, index: 0, persist: false))
        XCTAssertEqual(viewModel.layoutState.pages[0].map(\.id), ["app:com.app.a", "app:com.app.b", "app:com.app.c", "app:com.app.d"])

        // 5. 跨页移动到下一页开头并触发满页重平衡（2x2 = 4）
        XCTAssertTrue(viewModel.moveItem(draggedID: "app:com.app.a", toPage: 1, index: 0, persist: false))
        XCTAssertEqual(viewModel.currentPage, 1)
        XCTAssertEqual(viewModel.layoutState.pages[0].map(\.id), ["app:com.app.b", "app:com.app.c", "app:com.app.d"])
        XCTAssertEqual(viewModel.layoutState.pages[1].map(\.id), ["app:com.app.a", "app:com.app.e", "app:com.app.f"])
    }

    func testSaveLayoutAsyncPersistsAndCanBeReloaded() throws {
        let (db, privateRepo) = try makeTestDB()
        let store = LauncherStore(dbManager: db, privateRepository: privateRepo)
        let state = LaunchpadLayoutState(
            pages: [[.app(bundleID: "com.app.async1"), .app(bundleID: "com.app.async2")]],
            hiddenBundleIDs: [],
            columns: 7,
            rows: 5
        )
        let exp = expectation(description: "saveLayoutAsync completed")
        store.saveLayoutAsync(state, syncToCloud: true) {
            exp.fulfill()
        }
        wait(for: [exp], timeout: 2.0)

        let reloaded = try store.loadLayout()
        XCTAssertEqual(reloaded, state)
    }

    @MainActor
    func testFolderPaginationCountsClampingSelectionAndOverlayGeometry() throws {
        let (db, privateRepo) = try makeTestDB()
        let store = LauncherStore(dbManager: db, privateRepository: privateRepo)
        let viewModel = LaunchpadViewModel(appIndex: .shared, store: store, observeAppIndex: false)

        let twelveApps = (0..<12).map { "com.app.item\($0)" }
        let thirteenApps = (0..<13).map { "com.app.item\($0)" }
        let twentyFiveApps = (0..<25).map { "com.app.item\($0)" }

        let folder12 = LaunchpadFolder(name: "Twelve", appBundleIDs: twelveApps)
        let folder13 = LaunchpadFolder(name: "Thirteen", appBundleIDs: thirteenApps)
        let folder25 = LaunchpadFolder(name: "TwentyFive", appBundleIDs: twentyFiveApps)

        viewModel.layoutState = LaunchpadLayoutState(
            pages: [[.folder(folder12), .folder(folder13), .folder(folder25), .app(bundleID: "com.app.extra")]],
            hiddenBundleIDs: [],
            columns: 7,
            rows: 5
        )

        viewModel.openFolder(folder12)
        XCTAssertEqual(viewModel.folderPageCount, 1)
        XCTAssertEqual(viewModel.folderCurrentPage, 0)

        viewModel.openFolder(folder13)
        XCTAssertEqual(viewModel.folderPageCount, 2)
        XCTAssertEqual(viewModel.folderCurrentPage, 0)
        viewModel.setFolderPage(5)
        XCTAssertEqual(viewModel.folderCurrentPage, 1)
        viewModel.setFolderPage(-2)
        XCTAssertEqual(viewModel.folderCurrentPage, 0)

        viewModel.openFolder(folder25)
        XCTAssertEqual(viewModel.folderPageCount, 3)

        // 方向键导航跨页时同步 folderCurrentPage
        viewModel.openFolder(folder13)
        viewModel.selectedFolderAppBundleID = thirteenApps[11]
        viewModel.moveSelection(.right)
        XCTAssertEqual(viewModel.selectedFolderAppBundleID, thirteenApps[12])
        XCTAssertEqual(viewModel.folderCurrentPage, 1)

        // 暂存合并到已满 12 个应用的文件夹时自动跳到第 2 页显示松手槽位
        XCTAssertTrue(
            viewModel.openPendingFolder(
                draggedAppID: "app:com.app.extra",
                targetItemID: LaunchpadItem.folder(folder12).id,
                anchor: CGPoint(x: 300, y: 300)
            )
        )
        XCTAssertEqual(viewModel.folderPageCount, 2)
        XCTAssertEqual(viewModel.folderCurrentPage, 1)

        // 验证多页卡片高度与第 2 页落位点坐标
        let rootSize = CGSize(width: 1440, height: 900)
        let singlePageRect = LaunchpadFolderOverlayView.cardFrame(in: rootSize, itemCount: 12)
        let multiPageRect = LaunchpadFolderOverlayView.cardFrame(in: rootSize, itemCount: 13)
        XCTAssertEqual(singlePageRect.height, 454)
        XCTAssertEqual(multiPageRect.height, 468)

        let slot0 = LaunchpadFolderOverlayView.dropSlotCenter(at: 0, in: rootSize, totalSlotCount: 13)
        let slot12 = LaunchpadFolderOverlayView.dropSlotCenter(at: 12, in: rootSize, totalSlotCount: 13)
        XCTAssertEqual(slot0.x, slot12.x, accuracy: 0.01)
        XCTAssertEqual(slot0.y, slot12.y, accuracy: 0.01)
    }

    @MainActor
    func testAppendEmptyPageForDragAndPruneEmptyPages() throws {
        let (db, privateRepo) = try makeTestDB()
        let store = LauncherStore(dbManager: db, privateRepository: privateRepo)
        let viewModel = LaunchpadViewModel(appIndex: .shared, store: store, observeAppIndex: false)

        let page0 = [LaunchpadItem.app(bundleID: "com.app.a"), .app(bundleID: "com.app.b")]
        let page1 = [LaunchpadItem.app(bundleID: "com.app.c"), .app(bundleID: "com.app.d")]
        viewModel.layoutState = LaunchpadLayoutState(
            pages: [page0, page1],
            hiddenBundleIDs: [],
            columns: 7,
            rows: 5
        )
        viewModel.currentPage = 1

        let newPageIndex = viewModel.appendEmptyPageForDrag()
        XCTAssertEqual(newPageIndex, 2)
        XCTAssertEqual(viewModel.pageCount, 3)

        XCTAssertTrue(viewModel.moveItem(draggedID: "app:com.app.d", toPage: newPageIndex, index: 0, persist: false))
        viewModel.setPage(newPageIndex)
        XCTAssertEqual(viewModel.currentPage, 2)
        XCTAssertEqual(viewModel.layoutState.pages[2], [.app(bundleID: "com.app.d")])

        // 如果创建了空白尾页但未落位，pruneEmptyPages 应清理空白页并收敛 currentPage
        let unusedPage = viewModel.appendEmptyPageForDrag()
        viewModel.setPage(unusedPage)
        XCTAssertEqual(viewModel.pageCount, 4)
        viewModel.pruneEmptyPages()
        XCTAssertEqual(viewModel.pageCount, 3)
        XCTAssertEqual(viewModel.currentPage, 2)
    }

    @MainActor
    func testMoveAppInFolderReordersAndComputesTargetIndexAcrossPages() throws {
        let (db, privateRepo) = try makeTestDB()
        let store = LauncherStore(dbManager: db, privateRepository: privateRepo)
        let viewModel = LaunchpadViewModel(appIndex: .shared, store: store, observeAppIndex: false)

        let apps = (0..<14).map { "com.app.item\($0)" }
        let folder = LaunchpadFolder(name: "Reorderable", appBundleIDs: apps)
        viewModel.layoutState = LaunchpadLayoutState(
            pages: [[.folder(folder)]],
            hiddenBundleIDs: [],
            columns: 7,
            rows: 5
        )
        viewModel.openFolder(folder)

        // 向后重排
        XCTAssertTrue(viewModel.moveAppInFolder(bundleID: apps[0], folderID: folder.id, toIndex: 3, persist: false))
        XCTAssertEqual(viewModel.openedFolder?.appBundleIDs.prefix(4), [apps[1], apps[2], apps[3], apps[0]])

        // 向前重排
        XCTAssertTrue(viewModel.moveAppInFolder(bundleID: apps[0], folderID: folder.id, toIndex: 0, persist: false))
        XCTAssertEqual(viewModel.openedFolder?.appBundleIDs.prefix(4), [apps[0], apps[1], apps[2], apps[3]])

        // 相同位置返回 false
        XCTAssertFalse(viewModel.moveAppInFolder(bundleID: apps[0], folderID: folder.id, toIndex: 0, persist: false))

        // 验证 reorderTargetIndex 在第 1 页和第 2 页的命中逻辑
        let rootSize = CGSize(width: 1440, height: 900)
        let slot1Center = LaunchpadFolderOverlayView.dropSlotCenter(at: 1, in: rootSize, totalSlotCount: 14)
        XCTAssertEqual(
            LaunchpadFolderOverlayView.reorderTargetIndex(
                at: slot1Center,
                in: rootSize,
                totalCount: 14,
                currentPage: 0,
                draggedIndex: 0
            ),
            1
        )
        XCTAssertNil(
            LaunchpadFolderOverlayView.reorderTargetIndex(
                at: slot1Center,
                in: rootSize,
                totalCount: 14,
                currentPage: 0,
                draggedIndex: 1
            )
        )
        // 第 2 页第 1 个格子对应全局索引 12
        let slot0Center = LaunchpadFolderOverlayView.dropSlotCenter(at: 0, in: rootSize, totalSlotCount: 14)
        XCTAssertEqual(
            LaunchpadFolderOverlayView.reorderTargetIndex(
                at: slot0Center,
                in: rootSize,
                totalCount: 14,
                currentPage: 1,
                draggedIndex: 13
            ),
            12
        )
        // 卡片外部返回 nil
        XCTAssertNil(
            LaunchpadFolderOverlayView.reorderTargetIndex(
                at: CGPoint(x: 10, y: 10),
                in: rootSize,
                totalCount: 14,
                currentPage: 0,
                draggedIndex: 0
            )
        )
    }

    func testRegionRestrictedAppVisibilityFiltering() {
        let newsLikeInfo: [String: Any] = ["LSSupportedRegions": ["US", "GB", "AU", "CA"]]
        XCTAssertTrue(InstalledAppIndex.isUnsupportedInCurrentRegion(info: newsLikeInfo, currentRegionCode: "CN"))
        XCTAssertFalse(InstalledAppIndex.isUnsupportedInCurrentRegion(info: newsLikeInfo, currentRegionCode: "US"))
        XCTAssertFalse(InstalledAppIndex.isUnsupportedInCurrentRegion(info: newsLikeInfo, currentRegionCode: "us"))
        XCTAssertFalse(InstalledAppIndex.isUnsupportedInCurrentRegion(info: [:], currentRegionCode: "CN"))
        XCTAssertFalse(InstalledAppIndex.isUnsupportedInCurrentRegion(info: ["LSSupportedRegions": [String]()], currentRegionCode: "CN"))
        XCTAssertFalse(InstalledAppIndex.isUnsupportedInCurrentRegion(info: newsLikeInfo, currentRegionCode: nil))
        XCTAssertFalse(InstalledAppIndex.isUnsupportedInCurrentRegion(info: newsLikeInfo, currentRegionCode: ""))

        let siriAILikeInfo: [String: Any] = [
            "LSDefaultSystemHidden": 1,
            "LSRequiredFeatureFlags": ["IntelligenceFlow/Campo": 1],
        ]
        XCTAssertTrue(InstalledAppIndex.isHiddenSystemFeatureApp(info: siriAILikeInfo))

        let normalSiriLikeInfo: [String: Any] = [
            "LSDefaultSystemHidden": 1,
        ]
        XCTAssertFalse(InstalledAppIndex.isHiddenSystemFeatureApp(info: normalSiriLikeInfo))
        XCTAssertFalse(InstalledAppIndex.isHiddenSystemFeatureApp(info: [:]))
    }

    func testScanInstalledAppsIncludesCryptexSafariWhenPresent() {
        let cryptexPaths = [
            "/System/Cryptexes/App/System/Applications/Safari.app",
            "/System/Volumes/Preboot/Cryptexes/App/System/Applications/Safari.app",
        ]
        guard cryptexPaths.contains(where: { FileManager.default.fileExists(atPath: $0) }) else {
            return
        }
        let scanned = InstalledAppIndex.scanInstalledApps()
        XCTAssertTrue(scanned.contains(where: { $0.bundleID == "com.apple.Safari" }))
    }

    @MainActor
    func testPrepareForDisplayPrunesUninstalledAppImmediately() throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("launchpad-prune-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let keptURL = tempDir.appendingPathComponent("Kept.app", isDirectory: true)
        let removedURL = tempDir.appendingPathComponent("Removed.app", isDirectory: true)
        try fm.createDirectory(at: keptURL, withIntermediateDirectories: true)
        try fm.createDirectory(at: removedURL, withIntermediateDirectories: true)

        let kept = InstalledAppEntry(
            bundleID: "com.test.kept",
            appURL: keptURL,
            localizedName: "Kept",
            englishName: "Kept",
            isUtility: false,
            searchEntry: SearchIndexEntry(text: "Kept")
        )
        let removed = InstalledAppEntry(
            bundleID: "com.test.removed",
            appURL: removedURL,
            localizedName: "Removed",
            englishName: "Removed",
            isUtility: false,
            searchEntry: SearchIndexEntry(text: "Removed")
        )

        try fm.removeItem(at: removedURL)

        let (db, privateRepo) = try makeTestDB()
        let store = LauncherStore(dbManager: db, privateRepository: privateRepo)
        let initialLayout = LaunchpadLayoutState(
            pages: [[.app(bundleID: kept.bundleID), .app(bundleID: removed.bundleID)]],
            hiddenBundleIDs: [],
            columns: 7,
            rows: 5
        )
        try store.saveLayout(initialLayout, syncToCloud: false)

        let index = InstalledAppIndex(forTestingApps: [kept, removed], lastScanAt: Date())
        let viewModel = LaunchpadViewModel(appIndex: index, store: store, observeAppIndex: false)
        viewModel.layoutState = initialLayout

        viewModel.prepareForDisplay()

        XCTAssertEqual(index.apps.map(\.bundleID), ["com.test.kept"])
        XCTAssertEqual(viewModel.layoutState.pages.flatMap { $0 }.map(\.id), ["app:com.test.kept"])
    }
}
