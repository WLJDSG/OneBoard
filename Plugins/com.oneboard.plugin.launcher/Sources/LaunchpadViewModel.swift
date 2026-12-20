import AppKit
import Combine
import Foundation
import SwiftUI

enum LaunchpadNavigationDirection {
    case up, down, left, right
}

/// 连续手势合并文件夹时的暂存会话：保持背景网格静止不重排，直到用户松手落位或拖出取消。
struct LaunchpadPendingFolderSession: Equatable {
    let draggedAppID: String
    let draggedBundleID: String
    let targetItemID: String
    let previewFolder: LaunchpadFolder
    let anchor: CGPoint
    let isExistingFolder: Bool
    var isSettled: Bool = false
}

/// 全屏启动台状态管理：分页、拼音搜索过滤、拖拽排序、文件夹合并/改名/移出与隐藏应用管理。
@MainActor
final class LaunchpadViewModel: ObservableObject {
    static let shared = LaunchpadViewModel()

    @Published var layoutState = LaunchpadLayoutState() {
        didSet { if !applyingSort { tileKeys.removeAll() } }
    }
    // 只保留当前页和左右相邻页的视图标识，不复制图标或布局。
    private(set) var tileKeys: [Int: [String]] = [:]
    private var applyingSort = false
    private(set) var sortRevision = 0

    func presentSortedLayout(_ next: LaunchpadLayoutState) {
        var keys: [Int: [String]] = [:]
        sortRevision &+= 1
        if !listMode, searchQuery.isEmpty {
            for page in (currentPage - 1)...(currentPage + 1)
                where layoutState.pages.indices.contains(page) && next.pages.indices.contains(page) {
                let old = layoutState.pages[page]
                let ids = tileKeys[page] ?? old.map(\.id)
                if page == currentPage {
                    let previous = Dictionary(zip(old.map(\.id), ids), uniquingKeysWith: min)
                    keys[page] = next.pages[page].map { previous[$0.id] ?? "\(sortRevision):\($0.id)" }
                } else if ids.count == next.pages[page].count {
                    // 屏幕外按位置复用图块，避免为每个跨页应用重新创建手势和菜单。
                    keys[page] = ids
                }
            }
        }
        tileKeys = keys
        applyingSort = true
        layoutState = next
        applyingSort = false
    }
    @Published var currentPage: Int = 0
    @Published private(set) var pagingAnchor: Int?
    private var pageTransition = 0

    func settlePage(_ target: Int, animation: Animation) {
        let page = min(max(0, target), pageCount - 1)
        pageTransition &+= 1
        let transition = pageTransition
        let previous = currentPage
        withAnimation(animation, completionCriteria: .logicallyComplete) {
            if previous != page { pagingAnchor = previous }
            setPage(page)
            motion.pageOffsetX = 0
        } completion: { [weak self] in
            guard let self, self.pageTransition == transition, self.pagingAnchor != nil else { return }
            self.pagingAnchor = nil
        }
    }

    func finishPaging() {
        pageTransition &+= 1
        if pagingAnchor != nil { pagingAnchor = nil }
    }
    @Published var searchQuery: String = ""
    @Published var openedFolderID: UUID?
    @Published var folderCurrentPage: Int = 0
    @Published var pendingFolderSession: LaunchpadPendingFolderSession?
    @Published var isClosingFolder = false
    @Published var folderSourceAnchor: CGPoint?
    // 拖动的开始和结束只刷新位置层，避免整页重建图标与手势。
    let dragState = LaunchpadDragState()
    var draggingItemID: String? {
        get { dragState.id }
        set { dragState.id = newValue }
    }
    @Published var selectedIDs = Set<String>()
    @Published var selectedItemID: String?
    @Published var selectedFolderAppBundleID: String?
    weak var searchField: LaunchpadSearchField?
    @Published var editingSearch = false
    @Published var expandedMatches = false
    @Published private(set) var focusFolderTitleTrigger = UUID()

    let motion = LaunchpadMotionState()

    var onDismiss: (() -> Void)?

    @Published var dialog: LaunchpadDialog?
    @Published var listMode = UserDefaults.standard.bool(forKey: "launcher.listMode") {
        didSet { UserDefaults.standard.set(listMode, forKey: "launcher.listMode") }
    }
    @Published var numbered = UserDefaults.standard.object(forKey: "launcher.numbered") as? Bool ?? true {
        didSet { UserDefaults.standard.set(numbered, forKey: "launcher.numbered") }
    }
    @Published var wallpaper = UserDefaults.standard.string(forKey: "launcher.wallpaper") ?? "" {
        didSet { UserDefaults.standard.set(wallpaper, forKey: "launcher.wallpaper"); LaunchpadWindowController.shared.wallpaperChanged() }
    }
    @Published var category = LaunchpadCategory.all
    @Published var matches: [LaunchpadHit] = []
    @Published var fileHits: [LaunchpadHit] = []
    @Published var findingFiles = false
    var fileService: SpotlightFileSearchService?
    var providers: CommandPaletteProviders?
    var fileTask: Task<Void, Never>?
    var sortTask: Task<Void, Never>?
    @Published var regroupAll = false
    var groupingSnapshot: LaunchpadLayoutState?
    @Published var groupingModels: [PluginAIModelOption] = []
    @Published var groupingSelection = ""
    @Published var groupingError: String?
    var groupingHubDisabled = false
    var aiTask: Task<Void, Never>?
    let appIndex: InstalledAppIndex
    let store: LauncherStore
    private var cancellables: Set<AnyCancellable> = []
    private var folderOpenTask: Task<Void, Never>?
    private var folderCloseTask: Task<Void, Never>?

    private convenience init() {
        self.init(appIndex: .shared, store: .shared, observeAppIndex: true)
    }

    internal init(appIndex: InstalledAppIndex, store: LauncherStore, observeAppIndex: Bool = false) {
        self.appIndex = appIndex
        self.store = store
        if observeAppIndex {
            appIndex.$apps
                .receive(on: RunLoop.main)
                .sink { [weak self] apps in
                    guard !apps.isEmpty else { return }
                    self?.reconcileWithApps(apps)
                }
                .store(in: &cancellables)
            reloadLayout()
        }
    }

    var columns: Int {
        layoutState.clampedColumns
    }

    var rows: Int {
        layoutState.clampedRows
    }

    static let folderItemsPerPage = 12

    var pageCount: Int {
        max(1, layoutState.pages.count)
    }

    var folderPageCount: Int {
        guard let folder = activeFolder else { return 1 }
        let hasPendingSlot = pendingFolderSession.map { !$0.isSettled } ?? false
        let total = folder.appBundleIDs.count + (hasPendingSlot ? 1 : 0)
        return max(1, Int(ceil(Double(max(1, total)) / Double(Self.folderItemsPerPage))))
    }

    var openedFolder: LaunchpadFolder? {
        guard let openedFolderID else { return nil }
        for page in layoutState.pages {
            for item in page {
                if case .folder(let folder) = item, folder.id == openedFolderID {
                    return folder
                }
            }
        }
        return nil
    }

    var activeFolder: LaunchpadFolder? {
        if let session = pendingFolderSession {
            if session.isSettled {
                var settled = session.previewFolder
                if !settled.appBundleIDs.contains(session.draggedBundleID) {
                    settled.appBundleIDs.append(session.draggedBundleID)
                }
                return settled
            }
            return session.previewFolder
        }
        return openedFolder
    }

    var hiddenAppEntries: [InstalledAppEntry] {
        layoutState.hiddenBundleIDs.compactMap { appIndex.entry(for: $0) }
            .sorted { $0.localizedName.localizedCaseInsensitiveCompare($1.localizedName) == .orderedAscending }
    }

    func prepareForDisplay() {
        finishPaging()
        if pendingFolderSession?.isSettled == true {
            commitPendingFolderSession()
        }
        folderOpenTask?.cancel()
        folderOpenTask = nil
        folderCloseTask?.cancel()
        folderCloseTask = nil
        if !searchQuery.isEmpty { searchQuery = "" }
        if category != .all { category = .all }
        if openedFolderID != nil { openedFolderID = nil }
        if folderCurrentPage != 0 { folderCurrentPage = 0 }
        if pendingFolderSession != nil { pendingFolderSession = nil }
        if isClosingFolder { isClosingFolder = false }
        if folderSourceAnchor != nil { folderSourceAnchor = nil }
        if draggingItemID != nil { draggingItemID = nil }
        if !selectedIDs.isEmpty { selectedIDs = [] }
        if selectedItemID != nil { selectedItemID = nil }
        if selectedFolderAppBundleID != nil { selectedFolderAppBundleID = nil }
        if motion.pageOffsetX != 0 { motion.pageOffsetX = 0 }
        if motion.isDraggingPage { motion.isDraggingPage = false }
        if motion.pageSnapVelocity != 0 { motion.pageSnapVelocity = 0 }
        if motion.folderPaging.pageOffsetX != 0 { motion.folderPaging.pageOffsetX = 0 }
        if motion.folderPaging.isDraggingPage { motion.folderPaging.isDraggingPage = false }
        if motion.folderProgress != 0 { motion.folderProgress = 0 }
        appIndex.scheduleLaunchpadRefresh()
        if layoutState.pages.isEmpty && !appIndex.apps.isEmpty {
            reconcileWithApps(appIndex.apps)
        }
        pruneEmptyPages()
        if currentPage >= pageCount {
            currentPage = max(0, pageCount - 1)
        }
    }

    func openFolder(_ folder: LaunchpadFolder, anchor: CGPoint? = nil) {
        if !selectedIDs.isEmpty { selectedIDs = [] }
        folderOpenTask?.cancel()
        folderOpenTask = nil
        folderCloseTask?.cancel()
        folderCloseTask = nil
        isClosingFolder = false
        pendingFolderSession = nil
        folderSourceAnchor = anchor
        selectedFolderAppBundleID = nil
        openedFolderID = folder.id
        folderCurrentPage = 0
        motion.folderPaging.pageOffsetX = 0
        motion.folderPaging.isDraggingPage = false
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            motion.folderProgress = 1
        } else {
            motion.folderProgress = 0
        }
    }

    @discardableResult
    func openPendingFolder(draggedAppID: String, targetItemID: String, anchor: CGPoint) -> Bool {
        guard draggedAppID != targetItemID,
              draggedAppID.hasPrefix("app:"),
              let targetLoc = findItemLocation(id: targetItemID) else {
            return false
        }
        let draggedBundleID = String(draggedAppID.dropFirst(4))
        let targetItem = layoutState.pages[targetLoc.page][targetLoc.index]

        let previewFolder: LaunchpadFolder
        let isExistingFolder: Bool
        switch targetItem {
        case .app(let targetBundleID):
            previewFolder = LaunchpadFolder(name: L10n.tr("新建文件夹"), appBundleIDs: [targetBundleID])
            isExistingFolder = false
        case .folder(let folder):
            guard !folder.appBundleIDs.contains(draggedBundleID) else { return false }
            previewFolder = folder
            isExistingFolder = true
        }

        folderOpenTask?.cancel()
        folderOpenTask = nil
        folderCloseTask?.cancel()
        folderCloseTask = nil
        isClosingFolder = false
        openedFolderID = nil
        selectedFolderAppBundleID = nil
        folderSourceAnchor = anchor
        folderCurrentPage = previewFolder.appBundleIDs.count / Self.folderItemsPerPage
        motion.folderPaging.pageOffsetX = 0
        motion.folderPaging.isDraggingPage = false
        pendingFolderSession = LaunchpadPendingFolderSession(
            draggedAppID: draggedAppID,
            draggedBundleID: draggedBundleID,
            targetItemID: targetItemID,
            previewFolder: previewFolder,
            anchor: anchor,
            isExistingFolder: isExistingFolder
        )
        motion.folderProgress = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 1 : 0
        return true
    }

    func triggerFolderOpenAnimationIfNeeded() {
        guard activeFolder != nil, !isClosingFolder, motion.folderProgress < 0.99 else { return }
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            motion.folderProgress = 1
        } else {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                motion.folderProgress = 1
            }
        }
    }

    func settlePendingFolderSessionVisually() {
        pendingFolderSession?.isSettled = true
    }

    func commitPendingFolderSession() {
        guard let session = pendingFolderSession else { return }
        folderOpenTask?.cancel()
        folderOpenTask = nil
        folderCloseTask?.cancel()
        folderCloseTask = nil
        isClosingFolder = false

        let animation: Animation? = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            ? nil
            : .spring(response: 0.30, dampingFraction: 0.88)
        withAnimation(animation) {
            if let mergedFolder = mergeIntoFolder(
                draggedAppID: session.draggedAppID,
                targetItemID: session.targetItemID,
                preferredFolderID: session.previewFolder.id
            ) {
                openedFolderID = mergedFolder.id
            }
            pendingFolderSession = nil
            motion.folderProgress = 1
        }
    }

    func cancelPendingFolderSession(immediate: Bool = false) {
        folderOpenTask?.cancel()
        folderOpenTask = nil
        folderCloseTask?.cancel()
        folderCloseTask = nil
        guard pendingFolderSession != nil else {
            isClosingFolder = false
            return
        }
        if immediate || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            motion.folderProgress = 0
            pendingFolderSession = nil
            folderCurrentPage = 0
            motion.folderPaging.pageOffsetX = 0
            motion.folderPaging.isDraggingPage = false
            isClosingFolder = false
            return
        }
        isClosingFolder = true
        withAnimation(.spring(response: 0.24, dampingFraction: 0.90)) {
            motion.folderProgress = 0
        }
        folderCloseTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled, let self else { return }
            if self.motion.folderProgress < 0.05 {
                self.pendingFolderSession = nil
                self.folderCurrentPage = 0
                self.motion.folderPaging.pageOffsetX = 0
                self.motion.folderPaging.isDraggingPage = false
                self.isClosingFolder = false
            }
        }
    }

    func requestCloseFolder(immediate: Bool = false) {
        if let pending = pendingFolderSession {
            if pending.isSettled {
                commitPendingFolderSession()
            } else {
                cancelPendingFolderSession(immediate: immediate)
                return
            }
        }
        folderOpenTask?.cancel()
        folderOpenTask = nil
        folderCloseTask?.cancel()
        folderCloseTask = nil
        guard openedFolderID != nil else {
            motion.folderProgress = 0
            isClosingFolder = false
            return
        }
        if immediate || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            motion.folderProgress = 0
            openedFolderID = nil
            folderCurrentPage = 0
            motion.folderPaging.pageOffsetX = 0
            motion.folderPaging.isDraggingPage = false
            selectedFolderAppBundleID = nil
            isClosingFolder = false
            return
        }
        isClosingFolder = true
        withAnimation(.spring(response: 0.24, dampingFraction: 0.90)) {
            motion.folderProgress = 0
        }
        folderCloseTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled, let self else { return }
            if self.motion.folderProgress < 0.05 {
                self.openedFolderID = nil
                self.folderCurrentPage = 0
                self.motion.folderPaging.pageOffsetX = 0
                self.motion.folderPaging.isDraggingPage = false
                self.selectedFolderAppBundleID = nil
                self.isClosingFolder = false
            }
        }
    }

    func closeFolder() {
        requestCloseFolder(immediate: false)
    }

    func itemIndexOnCurrentPage(id: String) -> Int? {
        currentPageItems.firstIndex(where: { $0.id == id })
    }

    func selectApps(in rect: CGRect, geometry: LaunchpadGridGeometry) {
        let ids = Set(currentPageItems.enumerated().compactMap { index, item -> String? in
            guard case .app = item, rect.intersects(geometry.tileFrame(at: index)) else { return nil }
            return item.id
        })
        if selectedItemID != nil { selectedItemID = nil }
        if selectedIDs != ids { selectedIDs = ids }
    }

    func requestFolderTitleEdit() {
        focusFolderTitleTrigger = UUID()
    }

    func moveSelection(_ direction: LaunchpadNavigationDirection) {
        if let folder = openedFolder {
            let items = folder.appBundleIDs
            guard !items.isEmpty else { return }
            guard let currentSelected = selectedFolderAppBundleID,
                  let currentIndex = items.firstIndex(of: currentSelected) else {
                selectedFolderAppBundleID = items.first
                setFolderPage(0)
                return
            }
            let nextIndex = Self.nextGridIndex(current: currentIndex, count: items.count, columns: 4, direction: direction)
            selectedFolderAppBundleID = items[nextIndex]
            let targetPage = nextIndex / Self.folderItemsPerPage
            if targetPage != folderCurrentPage {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.88)) {
                    setFolderPage(targetPage)
                }
            }
            return
        }

        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            let ids = displayedHits.map(\.id)
            guard !ids.isEmpty else { return }
            let i = selectedItemID.flatMap { ids.firstIndex(of: $0) } ?? 0
            let split = visiblePrimary.count
            let width = listMode ? 2 : columns
            let next: Int
            if direction == .down && i < split && i + width >= split && split < ids.count {
                next = min(ids.count - 1, split + i % width)
            } else if direction == .up && i >= split && i < split + width && split > 0 {
                next = min(split - 1, ((split - 1) / width) * width + i - split)
            } else {
                next = Self.nextGridIndex(current: i, count: ids.count, columns: width, direction: direction)
            }
            selectedItemID = ids[next]
            return
        }

        if listMode { moveInDirectory(direction); return }
        let items = currentPageItems
        guard !items.isEmpty else { return }
        let ids = items.map(\.id)
        guard let currentIndex = selectedItemID.flatMap({ ids.firstIndex(of: $0) }) else {
            selectedItemID = ids.first
            return
        }

        if direction == .left && currentIndex == 0 && currentPage > 0 {
            setPage(currentPage - 1)
            selectedItemID = currentPageItems.last?.id
            return
        }
        if direction == .right && currentIndex == ids.count - 1 && currentPage + 1 < pageCount {
            setPage(currentPage + 1)
            selectedItemID = currentPageItems.first?.id
            return
        }

        let nextIndex = Self.nextGridIndex(current: currentIndex, count: ids.count, columns: max(1, columns), direction: direction)
        selectedItemID = ids[nextIndex]
    }

    @discardableResult
    func activateSelectedItem() -> Bool {
        if let folder = openedFolder {
            guard let target = selectedFolderAppBundleID,
                  folder.appBundleIDs.contains(target) else { return false }
            launchApp(bundleID: target)
            return true
        }

        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            let hits = displayedHits
            guard let target = hits.first(where: { $0.id == selectedItemID }) ?? hits.first else { return false }
            activate(target)
            return true
        }

        guard let selectedItemID else { return false }
        let items = browsableItems
        guard let target = items.first(where: { $0.id == selectedItemID }) else { return false }
        switch target {
        case .app(let bundleID):
            launchApp(bundleID: bundleID)
        case .folder(let folder):
            openFolder(folder)
        }
        return true
    }

    var currentPageItems: [LaunchpadItem] {
        guard layoutState.pages.indices.contains(currentPage) else { return [] }
        return layoutState.pages[currentPage]
    }

    nonisolated static func nextGridIndex(current: Int, count: Int, columns: Int, direction: LaunchpadNavigationDirection) -> Int {
        guard count > 0 else { return 0 }
        let safeCurrent = min(max(0, current), count - 1)
        let cols = max(1, columns)
        switch direction {
        case .left:
            return max(0, safeCurrent - 1)
        case .right:
            return min(count - 1, safeCurrent + 1)
        case .up:
            let candidate = safeCurrent - cols
            return candidate >= 0 ? candidate : safeCurrent
        case .down:
            let candidate = safeCurrent + cols
            return candidate < count ? candidate : safeCurrent
        }
    }

    func reloadLayout() {
        let saved = try? store.loadLayout()
        let cols = savedGridValue(key: LauncherDefaultsKeys.columns, fallback: saved?.columns ?? LaunchpadLayoutState.defaultColumns)
        let rws = savedGridValue(key: LauncherDefaultsKeys.rows, fallback: saved?.rows ?? LaunchpadLayoutState.defaultRows)
        if !appIndex.apps.isEmpty {
            layoutState = LauncherStore.reconcileLayout(saved, apps: appIndex.apps, columns: cols, rows: rws)
        } else if let saved {
            layoutState = saved
        }
    }

    func updateGrid(columns: Int, rows: Int) {
        UserDefaults.standard.set(columns, forKey: LauncherDefaultsKeys.columns)
        UserDefaults.standard.set(rows, forKey: LauncherDefaultsKeys.rows)
        let flat = layoutState.pages.flatMap { $0 }
        layoutState.columns = columns
        layoutState.rows = rows
        layoutState.pages = LauncherStore.paginate(items: flat, perPage: layoutState.itemsPerPage)
        if currentPage >= pageCount {
            currentPage = max(0, pageCount - 1)
        }
        persistLayout()
    }

    func resetLayoutToDefault() {
        let cols = savedGridValue(key: LauncherDefaultsKeys.columns, fallback: LaunchpadLayoutState.defaultColumns)
        let rws = savedGridValue(key: LauncherDefaultsKeys.rows, fallback: LaunchpadLayoutState.defaultRows)
        layoutState = LauncherStore.reconcileLayout(nil, apps: appIndex.apps, columns: cols, rows: rws)
        currentPage = 0
        requestCloseFolder(immediate: true)
        persistLayout()
    }

    func setPage(_ page: Int) {
        let next = min(max(0, page), pageCount - 1)
        guard next != currentPage else { return }
        if draggingItemID == nil, !selectedIDs.isEmpty { selectedIDs = [] }
        currentPage = next
    }

    func setFolderPage(_ page: Int) {
        folderCurrentPage = min(max(0, page), folderPageCount - 1)
    }

    func launchApp(bundleID: String) {
        guard let entry = appIndex.entry(for: bundleID) else { return }
        store.recordUsage(itemID: "app:\(bundleID)")
        onDismiss?()
        NSWorkspace.shared.open(entry.appURL)
    }

    func revealInFinder(bundleID: String) {
        guard let entry = appIndex.entry(for: bundleID) else { return }
        onDismiss?()
        NSWorkspace.shared.activateFileViewerSelecting([entry.appURL])
    }

    func isAppRunning(bundleID: String) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
    }

    func quitApp(bundleID: String) {
        #if ONEBOARD_MAC_APP_STORE
        return
        #else
        for app in NSRunningApplication.runningApplications(withBundleIdentifier: bundleID) {
            app.terminate()
        }
        #endif
    }

    func hideApp(bundleID: String) {
        selectedIDs = []
        layoutState.hiddenBundleIDs.insert(bundleID)
        removeAppFromPages(bundleID: bundleID)
        if !searchQuery.isEmpty { syncSelectionForSearchQuery() }
        persistLayout()
    }

    func unhideApp(bundleID: String) {
        layoutState.hiddenBundleIDs.remove(bundleID)
        layoutState = LauncherStore.reconcileLayout(layoutState, apps: appIndex.apps, columns: columns, rows: rows)
        persistLayout()
    }

    func renameFolder(id: UUID, newName: String) {
        let cleaned = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        for pIdx in layoutState.pages.indices {
            for iIdx in layoutState.pages[pIdx].indices {
                if case .folder(var folder) = layoutState.pages[pIdx][iIdx], folder.id == id {
                    folder.name = cleaned
                    layoutState.pages[pIdx][iIdx] = .folder(folder)
                    persistLayout()
                    return
                }
            }
        }
    }

    @discardableResult
    func moveAppInFolder(bundleID: String, folderID: UUID, toIndex targetIndex: Int, persist: Bool = true) -> Bool {
        for pIdx in layoutState.pages.indices {
            for iIdx in layoutState.pages[pIdx].indices {
                if case .folder(var folder) = layoutState.pages[pIdx][iIdx], folder.id == folderID {
                    guard let sourceIndex = folder.appBundleIDs.firstIndex(of: bundleID) else {
                        return false
                    }
                    let maxIndex = max(0, folder.appBundleIDs.count - 1)
                    let clampedTarget = min(max(0, targetIndex), maxIndex)
                    guard clampedTarget != sourceIndex else { return false }
                    let item = folder.appBundleIDs.remove(at: sourceIndex)
                    folder.appBundleIDs.insert(item, at: clampedTarget)
                    layoutState.pages[pIdx][iIdx] = .folder(folder)
                    if persist {
                        persistLayout()
                    }
                    return true
                }
            }
        }
        return false
    }

    @discardableResult
    func moveItem(draggedID: String, toPage targetPage: Int, index targetIndex: Int, persist: Bool = true) -> Bool {
        guard layoutState.pages.indices.contains(targetPage) else { return false }
        let local = layoutState.pages[targetPage].firstIndex { $0.id == draggedID }
        guard let source = local.map({ (page: targetPage, index: $0) }) ?? findItemLocation(id: draggedID) else { return false }

        // 在局部副本上一次完成移动，避免发布缺少拖动项的中间布局。
        var pages = layoutState.pages
        if selectedIDs.count > 1 && selectedIDs.contains(draggedID) {
            let group = pages[source.page].filter { selectedIDs.contains($0.id) }
            guard group.count == selectedIDs.count, group.count <= layoutState.itemsPerPage else { return false }
            // 框选只占一个落点，插入位置仅计算该点之前未被带走的图标。
            let removedBefore = pages[targetPage].prefix(max(0, targetIndex)).filter { selectedIDs.contains($0.id) }.count
            pages[source.page].removeAll { selectedIDs.contains($0.id) }
            let last = min(pages[targetPage].count, layoutState.itemsPerPage - group.count)
            let insertion = min(last, max(0, targetIndex - removedBefore))
            pages[targetPage].insert(contentsOf: group, at: insertion)
            guard pages != layoutState.pages else { return false }
        } else {
            let limit = pages[targetPage].count - (source.page == targetPage ? 1 : 0)
            let insertion = min(max(0, targetIndex), limit)
            guard source.page != targetPage || insertion != source.index else { return false }
            let item = pages[source.page].remove(at: source.index)
            pages[targetPage].insert(item, at: insertion)
        }
        if source.page != targetPage {
            let capacity = layoutState.itemsPerPage
            var index = targetPage
            while pages[index].count > capacity {
                let overflow = Array(pages[index].dropFirst(capacity))
                pages[index].removeLast(overflow.count)
                index += 1
                if index == pages.count { pages.append([]) }
                pages[index].insert(contentsOf: overflow, at: 0)
            }
        }
        markCustomOrder()
        layoutState.pages = pages
        if currentPage != targetPage { currentPage = targetPage }

        if persist {
            persistLayout()
        }
        return true
    }

    func moveItem(draggedID: String, before targetID: String, persist: Bool = true) {
        guard draggedID != targetID else { return }
        guard let sourceLoc = findItemLocation(id: draggedID),
              let targetLoc = findItemLocation(id: targetID) else { return }

        let draggedItem = layoutState.pages[sourceLoc.page].remove(at: sourceLoc.index)
        let updatedTargetLoc = findItemLocation(id: targetID) ?? targetLoc
        layoutState.pages[updatedTargetLoc.page].insert(draggedItem, at: updatedTargetLoc.index)

        rebalancePagesAfterEdit()
        if persist {
            persistLayout()
        }
    }

    func markCustomOrder() {
        if layoutState.customOrder != nil {
            layoutState.customOrder = nil
            layoutState.sortMode = .custom
            layoutState.sortDescending = nil
        }
    }

    func commitLayoutChanges() {
        markCustomOrder()
        pruneEmptyPages()
        persistLayout()
    }

    func appendEmptyPageForDrag() -> Int {
        layoutState.pages.append([])
        return layoutState.pages.count - 1
    }

    func pruneEmptyPages() {
        let removedBefore = layoutState.pages.prefix(currentPage).filter(\.isEmpty).count
        var pages = layoutState.pages.filter { !$0.isEmpty }
        if removedBefore > 0 { currentPage -= removedBefore }
        if pages.isEmpty {
            pages = [[]]
        }
        if pages != layoutState.pages {
            layoutState.pages = pages
        }
        if currentPage >= pages.count {
            currentPage = max(0, pages.count - 1)
        }
    }

    @discardableResult
    func mergeIntoFolder(draggedAppID: String, targetItemID: String,
                         preferredFolderID: UUID? = nil, persist: Bool = true) -> LaunchpadFolder? {
        let ids: Set<String> = selectedIDs.contains(draggedAppID) ? selectedIDs : [draggedAppID]
        guard !ids.contains(targetItemID), let source = findItemLocation(id: draggedAppID),
              let target = findItemLocation(id: targetItemID) else { return nil }

        var pages = layoutState.pages
        let apps = pages[source.page].compactMap { item -> String? in
            guard ids.contains(item.id), case .app(let bundleID) = item else { return nil }
            return bundleID
        }
        guard apps.count == ids.count else { return nil }
        var folder: LaunchpadFolder
        switch pages[target.page][target.index] {
        case .app(let bundleID):
            folder = LaunchpadFolder(id: preferredFolderID ?? UUID(), name: L10n.tr("新建文件夹"),
                                     appBundleIDs: [bundleID])
        case .folder(let existing):
            folder = existing
        }
        guard Set(apps).isDisjoint(with: folder.appBundleIDs) else { return nil }
        folder.appBundleIDs.append(contentsOf: apps)
        pages[target.page][target.index] = .folder(folder)
        pages[source.page].removeAll { ids.contains($0.id) }
        let destination = pages.prefix(target.page).filter { !$0.isEmpty }.count
        markCustomOrder()
        layoutState.pages = pages.filter { !$0.isEmpty }
        if currentPage != destination { currentPage = destination }
        if !selectedIDs.isEmpty { selectedIDs = [] }
        if persist { persistLayout() }
        return folder
    }

    func moveAppOutOfFolder(bundleID: String, folderID: UUID, persist: Bool = true) {
        for pIdx in layoutState.pages.indices {
            for iIdx in layoutState.pages[pIdx].indices {
                if case .folder(var folder) = layoutState.pages[pIdx][iIdx], folder.id == folderID {
                    folder.appBundleIDs.removeAll { $0 == bundleID }
                    if folder.appBundleIDs.count == 1, let remaining = folder.appBundleIDs.first {
                        layoutState.pages[pIdx][iIdx] = .app(bundleID: remaining)
                        requestCloseFolder(immediate: true)
                    } else if folder.appBundleIDs.isEmpty {
                        layoutState.pages[pIdx].remove(at: iIdx)
                        requestCloseFolder(immediate: true)
                    } else {
                        layoutState.pages[pIdx][iIdx] = .folder(folder)
                    }
                    let insertPage = min(pIdx, layoutState.pages.count - 1)
                    layoutState.pages[insertPage].append(.app(bundleID: bundleID))
                    rebalancePagesAfterEdit()
                    folderCurrentPage = min(folderCurrentPage, max(0, folderPageCount - 1))
                    if persist {
                        persistLayout()
                    }
                    return
                }
            }
        }
    }

    func appEntry(for bundleID: String) -> InstalledAppEntry? {
        appIndex.entry(for: bundleID)
    }

    func appIcon(for bundleID: String) -> NSImage? {
        appIndex.icon(forBundleID: bundleID)
    }

    // MARK: - Private Helpers

    private func reconcileWithApps(_ apps: [InstalledAppEntry]) {
        let saved = try? store.loadLayout()
        let cols = savedGridValue(key: LauncherDefaultsKeys.columns, fallback: saved?.columns ?? LaunchpadLayoutState.defaultColumns)
        let rws = savedGridValue(key: LauncherDefaultsKeys.rows, fallback: saved?.rows ?? LaunchpadLayoutState.defaultRows)
        let reconciled = LauncherStore.reconcileLayout(saved ?? layoutState, apps: apps, columns: cols, rows: rws)
        if reconciled != layoutState {
            layoutState = reconciled
            try? store.saveLayout(reconciled)
        }
        if openedFolderID != nil && openedFolder == nil {
            requestCloseFolder(immediate: true)
        }
    }

    func persistLayout() {
        store.saveLayoutAsync(layoutState)
    }

    private func savedGridValue(key: String, fallback: Int) -> Int {
        let val = UserDefaults.standard.integer(forKey: key)
        return val > 0 ? val : fallback
    }

    private func findItemLocation(id: String) -> (page: Int, index: Int)? {
        for (pIdx, page) in layoutState.pages.enumerated() {
            if let iIdx = page.firstIndex(where: { $0.id == id }) {
                return (pIdx, iIdx)
            }
        }
        return nil
    }

    private func removeAppFromPages(bundleID: String) {
        for pIdx in layoutState.pages.indices {
            for iIdx in layoutState.pages[pIdx].indices.reversed() {
                switch layoutState.pages[pIdx][iIdx] {
                case .app(let bid) where bid == bundleID:
                    layoutState.pages[pIdx].remove(at: iIdx)
                case .folder(var folder):
                    folder.appBundleIDs.removeAll { $0 == bundleID }
                    if folder.appBundleIDs.count == 1, let remaining = folder.appBundleIDs.first {
                        layoutState.pages[pIdx][iIdx] = .app(bundleID: remaining)
                    } else if folder.appBundleIDs.isEmpty {
                        layoutState.pages[pIdx].remove(at: iIdx)
                    } else {
                        layoutState.pages[pIdx][iIdx] = .folder(folder)
                    }
                default:
                    break
                }
            }
        }
        rebalancePagesAfterEdit()
        folderCurrentPage = min(folderCurrentPage, max(0, folderPageCount - 1))
    }

    private func rebalancePagesAfterEdit() {
        let perPage = layoutState.itemsPerPage
        var pages = layoutState.pages.filter { !$0.isEmpty }
        for pIdx in pages.indices {
            while pages[pIdx].count > perPage {
                let overflow = pages[pIdx].removeLast()
                if pIdx + 1 < pages.count {
                    pages[pIdx + 1].insert(overflow, at: 0)
                } else {
                    pages.append([overflow])
                }
            }
        }
        if pages.isEmpty {
            pages = [[]]
        }
        layoutState.pages = pages
        if currentPage >= pages.count {
            currentPage = max(0, pages.count - 1)
        }
    }
}
