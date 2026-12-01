import AppKit
import Combine
import Foundation

@MainActor
final class CommandPaletteViewModel: ObservableObject {
    @Published var query: String = "" {
        didSet { scheduleSearch() }
    }
    @Published private(set) var results: [CommandPaletteItem] = []
    @Published var selectedIndex: Int = 0

    var previousFrontmostApp: NSRunningApplication?
    var onDismiss: (() -> Void)?
    var onSwitchToLaunchpad: (() -> Void)?

    private let providers = CommandPaletteProviders()
    private var searchTask: Task<Void, Never>?

    func prepareForDisplay(previousApp: NSRunningApplication?) {
        previousFrontmostApp = previousApp
        query = ""
        selectedIndex = 0
        InstalledAppIndex.shared.prewarm()
        rebuildResults()
        Task { [weak self] in
            await self?.providers.refreshVolatileCachesIfNeeded()
            self?.rebuildResults()
        }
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
              let url = results[selectedIndex].appURL else { return }
        onDismiss?()
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    private func scheduleSearch() {
        searchTask?.cancel()
        rebuildResults()
        searchTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 35_000_000)
            guard !Task.isCancelled else { return }
            await self?.providers.refreshVolatileCachesIfNeeded()
            guard !Task.isCancelled else { return }
            self?.rebuildResults()
        }
    }

    private func rebuildResults() {
        results = providers.search(
            query: query,
            previousFrontmostApp: previousFrontmostApp,
            dismissPalette: { [weak self] in self?.onDismiss?() },
            openLaunchpad: { [weak self] in self?.onSwitchToLaunchpad?() }
        )
        if selectedIndex >= results.count {
            selectedIndex = max(0, results.count - 1)
        }
    }
}
