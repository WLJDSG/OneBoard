import AppKit
import Combine
import Foundation

@MainActor
final class CommandPaletteViewModel: ObservableObject {
    @Published var query: String = "" {
        didSet { if oldValue != query { scheduleSearch() } }
    }
    @Published private(set) var results: [CommandPaletteItem] = []
    @Published var selectedIndex: Int = 0 {
        didSet { onSelectionChanged?() }
    }
    @Published private(set) var isSearchingFiles: Bool = false
    @Published private(set) var isPureFileMode: Bool = false
    @Published private(set) var isPureTabMode: Bool = false
    @Published private(set) var screenMemoryHits: [ScreenMemorySearchHit] = []
    @Published private(set) var knowledgeFacts: [ScreenMemoryFactRecord] = []
    /// 面板每次重新显示时递增，驱动搜索框重新拿回键盘焦点。
    @Published private(set) var focusRequestID: Int = 0

    var previousFrontmostApp: NSRunningApplication?
    var onDismiss: (() -> Void)?
    var onSwitchToLaunchpad: (() -> Void)?
    var onSelectionChanged: (() -> Void)?

    var selectedItem: CommandPaletteItem? {
        results.indices.contains(selectedIndex) ? results[selectedIndex] : nil
    }

    var selectedPreviewURL: URL? {
        guard let item = selectedItem else { return nil }
        guard item.kind == .file || item.kind == .screenMemory else { return nil }
        return item.fileURL
    }

    private let providers = CommandPaletteProviders()
    private let fileSearchService = SpotlightFileSearchService()
    private var fileResults: [SpotlightFileEntry] = []
    private var portResults: [ListeningPortProcess] = []
    private var browserTabSnapshot: BrowserTabSnapshot = .empty
    private var recall = PaletteRecall()
    private var fileSearchTask: Task<Void, Never>?
    private var browserTabTask: Task<Void, Never>?
    private var screenMemoryTask: Task<Void, Never>?

    /// 面板从 orderOut 状态重新显示时，SwiftUI 仍认为 @FocusState 为 true，
    /// 但窗口的第一响应者已经丢失；递增 token 让视图重新把焦点下发到 NSTextField。
    func requestSearchFocus() {
        focusRequestID &+= 1
    }

    func prepareForDisplay(previousApp: NSRunningApplication?) {
        previousFrontmostApp = previousApp
        cancelSearches()
        fileResults = []
        portResults = []
        browserTabSnapshot = BrowserTabFetcher.shared.cachedSnapshot()
        screenMemoryHits = []
        knowledgeFacts = []
        isSearchingFiles = false
        isPureFileMode = false
        isPureTabMode = false
        selectedIndex = 0
        InstalledAppIndex.shared.refreshIfStale()
        if query.isEmpty { rebuildResults() } else { query = "" }
        if LauncherDefaultsKeys.isFeatureEnabled(LauncherDefaultsKeys.browserTabSearchEnabled) {
            let frontBundleID = previousApp?.bundleIdentifier
            browserTabTask = Task { [weak self] in
                let snapshot = await BrowserTabFetcher.shared.refreshIfStale(
                    force: true,
                    frontmostBundleID: frontBundleID
                )
                guard !Task.isCancelled, let self else { return }
                self.browserTabSnapshot = snapshot
                self.rebuildResults()
            }
        }
    }

    func dismissCleanup() {
        cancelSearches()
        isSearchingFiles = false
    }

    private func cancelSearches() {
        browserTabTask?.cancel()
        cancelQuerySearches()
    }

    private func cancelQuerySearches() {
        fileSearchTask?.cancel()
        fileSearchService.cancel()
        screenMemoryTask?.cancel()
        recall.cancel()
    }

    func moveSelection(_ delta: Int) {
        guard !results.isEmpty else { return }
        selectedIndex = (selectedIndex + delta + results.count) % results.count
    }

    func executeSelected() {
        guard results.indices.contains(selectedIndex) else { return }
        results[selectedIndex].execute()
    }

    func execute(item: CommandPaletteItem) {
        item.execute()
    }

    func revealSelectedInFinder() {
        guard results.indices.contains(selectedIndex),
              let url = results[selectedIndex].fileURL else { return }
        onDismiss?()
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func copySelectedFilePath() {
        guard let item = selectedItem,
              item.kind == .file,
              let url = item.fileURL else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url.path, forType: .string)
        onDismiss?()
    }

    func copySelectedItemSecondaryURL() {
        selectedItem?.onCopyAction?()
    }

    func closeSelectedBrowserTab() {
        selectedItem?.onCloseAction?()
    }

    func archiveSelectedBrowserTab() {
        selectedItem?.onArchiveAction?()
    }

    private func scheduleSearch() {
        cancelQuerySearches()
        screenMemoryHits = []
        knowledgeFacts = []
        fileResults = []

        let currentQuery = query
        let parsedTab = CommandPaletteProviders.parseBrowserTabQuery(currentQuery)
        isPureTabMode = parsedTab.isPureTabMode

        if parsedTab.isPureTabMode {
            portResults = []
            isSearchingFiles = false
            isPureFileMode = false
            rebuildResults()

            let frontBundleID = previousFrontmostApp?.bundleIdentifier
            browserTabTask?.cancel()
            browserTabTask = Task { [weak self] in
                let snapshot = await BrowserTabFetcher.shared.refreshIfStale(
                    force: false,
                    frontmostBundleID: frontBundleID
                )
                guard !Task.isCancelled, let self, self.query == currentQuery else { return }
                self.browserTabSnapshot = snapshot
                self.rebuildResults()
            }
            return
        }

        let parsed = SpotlightFileSearchService.parseFileQuery(currentQuery)
        isPureFileMode = parsed.isPureFileMode

        if let portFilter = CommandPaletteProviders.extractPortFilter(currentQuery), !parsed.isPureFileMode {
            let filterJSON = (try? String(data: JSONSerialization.data(withJSONObject: ["filter": portFilter]), encoding: .utf8)) ?? "{}"
            let raw = InstalledPluginStore.shared.performAction(forPluginID: OneBoardPluginID.systemStatus, action: "queryPorts", payloadJSON: filterJSON)
            let entries: [ListeningPortProcess] = raw.flatMap { $0.data(using: .utf8) }.flatMap { try? JSONDecoder().decode([ListeningPortProcess].self, from: $0) } ?? []
            portResults = entries
        } else {
            portResults = []
        }

        // 按键只更新本地结果。停顿后发起一次请求，退格再输入相同文本也必须匹配新请求 ID。
        if !parsed.isPureFileMode, CommandPaletteProviders.shouldSearchScreenMemoryInline(currentQuery) {
            screenMemoryTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 250_000_000)
                guard !Task.isCancelled, let self, self.query == currentQuery,
                      PluginHostBridge.isPluginEnabled(OneBoardPluginID.localIntelligence) else { return }
                self.recall.start(query: currentQuery)
            }
        }

        let fileSearchEnabled = LauncherDefaultsKeys.isFeatureEnabled(LauncherDefaultsKeys.fileSearchEnabled)
        isSearchingFiles = fileSearchEnabled && parsed.shouldSearch
        rebuildResults()

        guard fileSearchEnabled, parsed.shouldSearch else { return }
        let debounceNs: UInt64 = parsed.isPureFileMode ? 60_000_000 : 100_000_000
        let limit = parsed.isPureFileMode ? 20 : 12
        fileSearchTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: debounceNs)
            guard !Task.isCancelled else { return }
            let scopes = await Self.fileSearchScopes()
            guard !Task.isCancelled, let self, self.query == currentQuery else { return }
            self.fileSearchService.search(parsed: parsed, scopes: scopes, limit: limit) { [weak self] entries in
                guard let self, self.query == currentQuery else { return }
                self.fileResults = entries
                self.isSearchingFiles = false
                self.rebuildResults()
            }
        }
    }

    // 范围解析会检查自定义目录是否存在，尤其是网络卷，应在输入停顿后离开主线程执行。
    nonisolated static func fileSearchScopes() async -> [URL] {
        SpotlightFileSearchService.resolveSearchScopes(
            mode: LauncherDefaultsKeys.fileSearchScope(),
            customPaths: LauncherDefaultsKeys.customFileSearchPaths()
        )
    }

    private func rebuildResults() {
        results = providers.search(
            query: query,
            previousFrontmostApp: previousFrontmostApp,
            fileResults: fileResults,
            portResults: portResults,
            screenMemoryHits: screenMemoryHits,
            knowledgeFacts: knowledgeFacts,
            isPureFileMode: isPureFileMode,
            browserTabSnapshot: browserTabSnapshot,
            isPureTabMode: isPureTabMode,
            onCloseBrowserTab: { [weak self] tab in
                BrowserTabFetcher.shared.removeTabFromCache(tab)
                self?.browserTabSnapshot = BrowserTabFetcher.shared.cachedSnapshot()
                self?.rebuildResults()
                Task.detached(priority: .userInitiated) {
                    _ = await BrowserTabFetcher.shared.closeTab(tab)
                }
            },
            fileIconProvider: { [fileSearchService] entry in
                fileSearchService.icon(for: entry)
            },
            dismissPalette: { [weak self] in self?.onDismiss?() },
            openLaunchpad: { [weak self] in self?.onSwitchToLaunchpad?() }
        )
        if selectedIndex >= results.count {
            selectedIndex = max(0, results.count - 1)
        }
        onSelectionChanged?()
    }

    /// ⌘↵：把当前画面记忆结果带到屏幕时光机窗口继续筛选。
    func showSelectedScreenMemoryInWindow() {
        guard let item = selectedItem, item.kind == .screenMemory else { return }
        let currentQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        onDismiss?()
        ScreenMemoryWindowManager.shared.show(initialQuery: currentQuery)
    }

    func receivePaletteResults(_ json: String) {
        guard let reply = recall.accept(json),
              PluginHostBridge.isPluginEnabled(OneBoardPluginID.localIntelligence),
              !reply.hits.isEmpty || !reply.facts.isEmpty else { return }
        screenMemoryHits = reply.hits
        knowledgeFacts = reply.facts
        rebuildResults()
    }
}
