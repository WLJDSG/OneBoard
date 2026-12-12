import AppKit
import Combine
import Foundation

@MainActor
final class CommandPaletteViewModel: ObservableObject {
    @Published var query: String = "" {
        didSet { scheduleSearch() }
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

    /// AI 查询改写任务与缓存：同一 query 只调一次本地模型，结果进程内复用。
    private var rewriteTask: Task<Void, Never>?
    nonisolated(unsafe) private static var rewriteCache: [String: String] = [:]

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
    private var searchTask: Task<Void, Never>?
    private var fileSearchTask: Task<Void, Never>?
    private var portSearchTask: Task<Void, Never>?
    private var browserTabTask: Task<Void, Never>?
    private var screenMemoryTask: Task<Void, Never>?

    /// 面板从 orderOut 状态重新显示时，SwiftUI 仍认为 @FocusState 为 true，
    /// 但窗口的第一响应者已经丢失；递增 token 让视图重新把焦点下发到 NSTextField。
    func requestSearchFocus() {
        focusRequestID &+= 1
    }

    func prepareForDisplay(previousApp: NSRunningApplication?) {
        previousFrontmostApp = previousApp
        fileSearchTask?.cancel()
        portSearchTask?.cancel()
        browserTabTask?.cancel()
        screenMemoryTask?.cancel()
        fileSearchService.cancel()
        fileResults = []
        portResults = []
        browserTabSnapshot = BrowserTabFetcher.shared.cachedSnapshot()
        screenMemoryHits = []
        knowledgeFacts = []
        isSearchingFiles = false
        isPureFileMode = false
        isPureTabMode = false
        query = ""
        selectedIndex = 0
        InstalledAppIndex.shared.refreshIfStale()
        rebuildResults()
        Task { [weak self] in
            await self?.providers.refreshVolatileCachesIfNeeded()
            self?.rebuildResults()
        }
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
        fileSearchTask?.cancel()
        screenMemoryTask?.cancel()
        fileSearchService.cancel()
        isSearchingFiles = false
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
        searchTask?.cancel()
        fileSearchTask?.cancel()
        portSearchTask?.cancel()
        screenMemoryTask?.cancel()
        rewriteTask?.cancel()

        let currentQuery = query
        let parsedTab = CommandPaletteProviders.parseBrowserTabQuery(currentQuery)
        isPureTabMode = parsedTab.isPureTabMode

        if parsedTab.isPureTabMode {
            fileSearchService.cancel()
            fileResults = []
            portResults = []
            screenMemoryHits = []
            knowledgeFacts = []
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
            portSearchTask = Task { [weak self] in
                let entries = await PortInspectorService.fetchListeningPorts(filter: portFilter)
                guard !Task.isCancelled, let self, self.query == currentQuery else { return }
                self.portResults = entries
                self.rebuildResults()
            }
        } else {
            portResults = []
        }

        // 回想与个人知识库内联召回：后台 250ms 防抖查询，只取前 6 条记忆 + 3 条知识，不阻塞按键
        if !parsed.isPureFileMode, CommandPaletteProviders.shouldSearchScreenMemoryInline(currentQuery) {
            screenMemoryTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 250_000_000)
                guard !Task.isCancelled else { return }
                async let hitsTask = Self.searchScreenMemory(query: currentQuery)
                async let factsTask = ScreenMemoryStore.shared.searchRelevantFactsAsync(query: currentQuery, limit: 3)
                let (hits, facts) = await (hitsTask, factsTask)
                guard !Task.isCancelled, let self, self.query == currentQuery else { return }
                self.screenMemoryHits = hits
                self.knowledgeFacts = facts
                self.rebuildResults()
            }
            // AI 查询改写：规则结果先显示，模型返回后把改写词作为「额外扩展词」追加检索，
            // 不替换原查询——小模型可能误解口语（如「很蠢」→「妒忌」），只做补充不做决策。
            if currentQuery.count >= 2 {
                rewriteTask = Task { [weak self] in
                    guard let rewritten = await Self.aiRewriteQuery(currentQuery), !Task.isCancelled else { return }
                    guard let self, self.query == currentQuery else { return }
                    let originalTokens = ScreenMemoryQueryParser.parse(currentQuery).keywords
                    let extra = rewritten.split(separator: " ").map(String.init)
                        .filter { !originalTokens.contains($0) }
                    guard !extra.isEmpty else { return }
                    let hits = await Self.searchScreenMemory(query: currentQuery, extraTerms: extra)
                    guard !Task.isCancelled, self.query == currentQuery else { return }
                    self.screenMemoryHits = hits
                    self.rebuildResults()
                }
            }
        } else {
            screenMemoryHits = []
            knowledgeFacts = []
        }

        let fileSearchEnabled = LauncherDefaultsKeys.isFeatureEnabled(LauncherDefaultsKeys.fileSearchEnabled)
        if !fileSearchEnabled || !parsed.shouldSearch {
            fileSearchService.cancel()
            fileResults = []
            isSearchingFiles = false
        }

        rebuildResults()

        if !parsed.isPureFileMode {
            searchTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 35_000_000)
                guard !Task.isCancelled else { return }
                await self?.providers.refreshVolatileCachesIfNeeded()
                guard !Task.isCancelled else { return }
                self?.rebuildResults()
            }
        }

        guard fileSearchEnabled, parsed.shouldSearch else { return }
        isSearchingFiles = true
        let debounceNs: UInt64 = parsed.isPureFileMode ? 60_000_000 : 100_000_000
        let limit = parsed.isPureFileMode ? 20 : 12
        let scopes = SpotlightFileSearchService.resolveSearchScopes(
            mode: LauncherDefaultsKeys.fileSearchScope(),
            customPaths: LauncherDefaultsKeys.customFileSearchPaths()
        )

        fileSearchTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: debounceNs)
            guard !Task.isCancelled, let self else { return }
            self.fileSearchService.search(parsed: parsed, scopes: scopes, limit: limit) { [weak self] entries in
                guard let self, self.query == currentQuery else { return }
                self.fileResults = entries
                self.isSearchingFiles = false
                self.rebuildResults()
            }
        }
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

    private nonisolated static func searchScreenMemory(query: String, extraTerms: [String] = []) async -> [ScreenMemorySearchHit] {
        (try? await ScreenMemoryStore.shared.searchAsync(query: query, extraExpandedTerms: extraTerms, limit: 6)) ?? []
    }

    /// 用本地/已配置的 AI 对查询做联想扩展（同义、品牌、产品、界面文字）；失败或超时返回 nil 走纯规则。
    private nonisolated static func aiRewriteQuery(_ query: String) async -> String? {
        if let cached = rewriteCache[query] { return cached }
        guard await isLocalModelAvailable() else { return nil }
        let prompt = "下面是用户查找电脑画面的搜索词。请补充与它强相关的检索词：同义词、书面语、相关品牌与产品名、相关界面文字（例如搜 ai 可补充 gemini、chatgpt、claude、大模型）。不要复述原词，不要解释，只输出补充词，空格分隔，最多 8 个，没有就输出空：\n\(query)"
        do {
            let raw = try await Task { @MainActor in
                try await IntelligenceBackendRouter.shared.complete(prompt: prompt, isBackgroundIdle: false)
            }.value
            let cleaned = raw
                .components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }.first ?? ""
            guard !cleaned.isEmpty, cleaned.count <= 120 else { return nil }
            rewriteCache[query] = cleaned
            return cleaned
        } catch {
            return nil
        }
    }

    /// 快速探测本地推理服务是否在线（优先检查 MLX 本地模型，再按 0.6s 超时探测 Ollama）。
    private nonisolated static func isLocalModelAvailable() async -> Bool {
        let (mode, activeOption, port) = await MainActor.run {
            (
                IntelligenceBackendRouter.shared.mode,
                IntelligenceBackendRouter.shared.activeInferenceOption,
                IntelligenceBackendRouter.shared.localPort
            )
        }
        guard mode != .cloudAI else { return true }
        if activeOption.backend == .mlx {
            let installed = await MainActor.run {
                LocalModelManager.shared.optionStates[activeOption.id]?.isInstalled == true
            }
            if installed { return true }
        }
        guard let url = URL(string: "http://127.0.0.1:\(port)/api/tags") else { return false }
        var request = URLRequest(url: url)
        request.timeoutInterval = 0.6
        do {
            let (_, response) = try await URLSession.shared.data(for: request)
            return (response as? HTTPURLResponse)?.statusCode == 200
        } catch {
            return false
        }
    }
}
