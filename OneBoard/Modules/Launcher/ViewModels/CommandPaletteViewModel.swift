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

    var previousFrontmostApp: NSRunningApplication?
    var onDismiss: (() -> Void)?
    var onSwitchToLaunchpad: (() -> Void)?
    var onSelectionChanged: (() -> Void)?

    var selectedItem: CommandPaletteItem? {
        results.indices.contains(selectedIndex) ? results[selectedIndex] : nil
    }

    var selectedPreviewURL: URL? {
        guard let item = selectedItem, item.kind == .file else { return nil }
        return item.fileURL
    }

    private let providers = CommandPaletteProviders()
    private let fileSearchService = SpotlightFileSearchService()
    private var fileResults: [SpotlightFileEntry] = []
    private var searchTask: Task<Void, Never>?
    private var fileSearchTask: Task<Void, Never>?

    func prepareForDisplay(previousApp: NSRunningApplication?) {
        previousFrontmostApp = previousApp
        fileSearchTask?.cancel()
        fileSearchService.cancel()
        fileResults = []
        isSearchingFiles = false
        isPureFileMode = false
        query = ""
        selectedIndex = 0
        InstalledAppIndex.shared.prewarm()
        rebuildResults()
        Task { [weak self] in
            await self?.providers.refreshVolatileCachesIfNeeded()
            self?.rebuildResults()
        }
    }

    func dismissCleanup() {
        fileSearchTask?.cancel()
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

    private func scheduleSearch() {
        searchTask?.cancel()
        fileSearchTask?.cancel()

        let currentQuery = query
        let parsed = SpotlightFileSearchService.parseFileQuery(currentQuery)
        isPureFileMode = parsed.isPureFileMode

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
            isPureFileMode: isPureFileMode,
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
}
