import AppKit
import Combine
import Foundation
import SwiftUI

enum LaunchpadNavigationDirection {
    case up, down, left, right
}

/// 全屏启动台状态管理：分页、拼音搜索过滤、拖拽排序、文件夹合并/改名/移出与隐藏应用管理。
@MainActor
final class LaunchpadViewModel: ObservableObject {
    static let shared = LaunchpadViewModel()

    @Published var layoutState = LaunchpadLayoutState()
    @Published var currentPage: Int = 0
    @Published var searchQuery: String = ""
    @Published var openedFolderID: UUID?
    @Published var folderSourceAnchor: CGPoint?
    @Published var draggingItemID: String?
    @Published var selectedItemID: String?
    @Published var selectedFolderAppBundleID: String?
    @Published private(set) var focusSearchTrigger = UUID()
    @Published private(set) var focusFolderTitleTrigger = UUID()

    let motion = LaunchpadMotionState()

    var onDismiss: (() -> Void)?

    private let appIndex: InstalledAppIndex
    private let store: LauncherStore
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

    var pageCount: Int {
        max(1, layoutState.pages.count)
    }

    var filteredApps: [InstalledAppEntry] {
        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let hidden = layoutState.hiddenBundleIDs
        return appIndex.apps
            .filter { !hidden.contains($0.bundleID) }
            .compactMap { entry -> (InstalledAppEntry, Double)? in
                let score = FuzzyPinyinMatcher.matchScore(
                    query: trimmed,
                    against: [entry.searchEntry, SearchIndexEntry(text: entry.englishName)]
                )
                return score > 0 ? (entry, score) : nil
            }
            .sorted { $0.1 > $1.1 }
            .map(\.0)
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

    var hiddenAppEntries: [InstalledAppEntry] {
        layoutState.hiddenBundleIDs.compactMap { appIndex.entry(for: $0) }
            .sorted { $0.localizedName.localizedCaseInsensitiveCompare($1.localizedName) == .orderedAscending }
    }

    func prepareForDisplay() {
        folderOpenTask?.cancel()
        folderOpenTask = nil
        folderCloseTask?.cancel()
        folderCloseTask = nil
        searchQuery = ""
        openedFolderID = nil
        folderSourceAnchor = nil
        draggingItemID = nil
        selectedItemID = nil
        selectedFolderAppBundleID = nil
        motion.pageOffsetX = 0
        motion.isDraggingPage = false
        motion.pageSnapVelocity = 0
        motion.folderProgress = 0
        appIndex.prewarm()
        if layoutState.pages.isEmpty && !appIndex.apps.isEmpty {
            reconcileWithApps(appIndex.apps)
        }
        if currentPage >= pageCount {
            currentPage = max(0, pageCount - 1)
        }
        focusSearchTrigger = UUID()
    }

    func openFolder(_ folder: LaunchpadFolder, anchor: CGPoint? = nil) {
        folderOpenTask?.cancel()
        folderOpenTask = nil
        folderCloseTask?.cancel()
        folderCloseTask = nil
        folderSourceAnchor = anchor
        selectedFolderAppBundleID = nil
        openedFolderID = folder.id
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            motion.folderProgress = 1
        } else {
            motion.folderProgress = 0
            let targetID = folder.id
            folderOpenTask = Task { @MainActor [weak self] in
                await Task.yield()
                guard !Task.isCancelled, let self, self.openedFolderID == targetID else { return }
                withAnimation(.spring(response: 0.30, dampingFraction: 0.86)) {
                    self.motion.folderProgress = 1
                }
            }
        }
    }

    func requestCloseFolder(immediate: Bool = false) {
        folderOpenTask?.cancel()
        folderOpenTask = nil
        folderCloseTask?.cancel()
        folderCloseTask = nil
        guard openedFolderID != nil else {
            motion.folderProgress = 0
            return
        }
        if immediate || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            motion.folderProgress = 0
            openedFolderID = nil
            selectedFolderAppBundleID = nil
            return
        }
        withAnimation(.spring(response: 0.24, dampingFraction: 0.90)) {
            motion.folderProgress = 0
        }
        folderCloseTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled, let self else { return }
            if self.motion.folderProgress < 0.05 {
                self.openedFolderID = nil
                self.selectedFolderAppBundleID = nil
            }
        }
    }

    func closeFolder() {
        requestCloseFolder(immediate: false)
    }

    func itemIndexOnCurrentPage(id: String) -> Int? {
        currentPageItems.firstIndex(where: { $0.id == id })
    }

    func requestSearchFocus() {
        focusSearchTrigger = UUID()
    }

    func requestFolderTitleEdit() {
        focusFolderTitleTrigger = UUID()
    }

    func syncSelectionForSearchQuery() {
        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            selectedItemID = filteredApps.first.map { "app:\($0.bundleID)" }
        } else {
            selectedItemID = nil
        }
    }

    func moveSelection(_ direction: LaunchpadNavigationDirection) {
        if let folder = openedFolder {
            let items = folder.appBundleIDs
            guard !items.isEmpty else { return }
            guard let currentSelected = selectedFolderAppBundleID,
                  let currentIndex = items.firstIndex(of: currentSelected) else {
                selectedFolderAppBundleID = items.first
                return
            }
            let nextIndex = Self.nextGridIndex(current: currentIndex, count: items.count, columns: 4, direction: direction)
            selectedFolderAppBundleID = items[nextIndex]
            return
        }

        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            let items = filteredApps
            guard !items.isEmpty else { return }
            let ids = items.map { "app:\($0.bundleID)" }
            let currentIndex = selectedItemID.flatMap { ids.firstIndex(of: $0) } ?? 0
            let nextIndex = Self.nextGridIndex(current: currentIndex, count: ids.count, columns: max(1, columns), direction: direction)
            selectedItemID = ids[nextIndex]
            return
        }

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
            let apps = filteredApps
            guard !apps.isEmpty else { return false }
            let target = apps.first(where: { "app:\($0.bundleID)" == selectedItemID }) ?? apps[0]
            launchApp(bundleID: target.bundleID)
            return true
        }

        guard let selectedItemID else { return false }
        let items = currentPageItems
        guard let target = items.first(where: { $0.id == selectedItemID }) else { return false }
        switch target {
        case .app(let bundleID):
            launchApp(bundleID: bundleID)
        case .folder(let folder):
            openFolder(folder)
        }
        return true
    }

    private var currentPageItems: [LaunchpadItem] {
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
        currentPage = min(max(0, page), pageCount - 1)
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
        for app in NSRunningApplication.runningApplications(withBundleIdentifier: bundleID) {
            app.terminate()
        }
    }

    func hideApp(bundleID: String) {
        layoutState.hiddenBundleIDs.insert(bundleID)
        removeAppFromPages(bundleID: bundleID)
        persistLayout()
    }

    func unhideApp(bundleID: String) {
        layoutState.hiddenBundleIDs.remove(bundleID)
        reconcileWithApps(appIndex.apps)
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

    func commitLayoutChanges() {
        persistLayout()
    }

    @discardableResult
    func mergeIntoFolder(draggedAppID: String, targetItemID: String) -> LaunchpadFolder? {
        guard draggedAppID != targetItemID,
              draggedAppID.hasPrefix("app:") else { return nil }
        let draggedBundleID = String(draggedAppID.dropFirst(4))

        guard let sourceLoc = findItemLocation(id: draggedAppID),
              let targetLoc = findItemLocation(id: targetItemID) else { return nil }

        let resultFolder: LaunchpadFolder
        let targetItem = layoutState.pages[targetLoc.page][targetLoc.index]
        switch targetItem {
        case .app(let targetBundleID):
            let folder = LaunchpadFolder(name: L10n.tr("新建文件夹"), appBundleIDs: [targetBundleID, draggedBundleID])
            layoutState.pages[targetLoc.page][targetLoc.index] = .folder(folder)
            if sourceLoc.page == targetLoc.page {
                let adjustedIndex = sourceLoc.index > targetLoc.index ? sourceLoc.index : sourceLoc.index
                layoutState.pages[sourceLoc.page].remove(at: adjustedIndex)
            } else {
                layoutState.pages[sourceLoc.page].remove(at: sourceLoc.index)
            }
            resultFolder = folder
        case .folder(var folder):
            guard !folder.appBundleIDs.contains(draggedBundleID) else { return nil }
            folder.appBundleIDs.append(draggedBundleID)
            layoutState.pages[targetLoc.page][targetLoc.index] = .folder(folder)
            layoutState.pages[sourceLoc.page].remove(at: sourceLoc.index)
            resultFolder = folder
        }

        rebalancePagesAfterEdit()
        persistLayout()
        return resultFolder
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

    private func persistLayout() {
        try? store.saveLayout(layoutState)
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
