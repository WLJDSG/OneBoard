import Foundation

struct FolderEntry: Identifiable, Sendable {
    var id: URL { url }
    let url: URL
    let name: String
    let isDirectory: Bool
    let isPackage: Bool
    let isLink: Bool
    let isLocal: Bool
    let size: Int?
    let modified: Date?
    var canEnter: Bool { isDirectory && !isPackage && !isLink }
    var canPreview: Bool { !isDirectory && !isPackage && !isLink }
}

enum FolderSort: String, CaseIterable, Sendable { case name, size, modified }
enum FolderViewMode: String, Sendable { case list, icons }

struct FolderPreviewPreferences {
    private let defaults: UserDefaults
    init(defaults: UserDefaults = .standard) { self.defaults = defaults }
    var mode: FolderViewMode {
        get { FolderViewMode(rawValue: defaults.string(forKey: "folderPreview.viewMode") ?? "") ?? .list }
        nonmutating set { defaults.set(newValue.rawValue, forKey: "folderPreview.viewMode") }
    }
    var showHidden: Bool {
        get { defaults.bool(forKey: "folderPreview.showHidden") }
        nonmutating set { defaults.set(newValue, forKey: "folderPreview.showHidden") }
    }
    var sort: FolderSort {
        get { FolderSort(rawValue: defaults.string(forKey: "folderPreview.sort") ?? "") ?? .name }
        nonmutating set { defaults.set(newValue.rawValue, forKey: "folderPreview.sort") }
    }
    var ascending: Bool {
        get { defaults.object(forKey: "folderPreview.ascending") as? Bool ?? true }
        nonmutating set { defaults.set(newValue, forKey: "folderPreview.ascending") }
    }
}

enum FolderContentsLoader {
    static let keys: Set<URLResourceKey> = [.nameKey, .isDirectoryKey, .isPackageKey,
        .isSymbolicLinkKey, .isAliasFileKey, .isHiddenKey, .fileSizeKey,
        .contentModificationDateKey, .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey]

    static func load(_ url: URL, showHidden: Bool, within boundary: URL? = nil) throws -> [FolderEntry] {
        if let boundary {
            let rootPath = boundary.resolvingSymlinksInPath().standardizedFileURL.path
            let path = url.resolvingSymlinksInPath().standardizedFileURL.path
            guard path == rootPath || path.hasPrefix(rootPath == "/" ? "/" : rootPath + "/") else {
                throw CocoaError(.fileReadNoPermission)
            }
        }
        let root = try url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey, .isAliasFileKey])
        guard root.isDirectory == true, root.isPackage != true,
              root.isSymbolicLink != true, root.isAliasFile != true else {
            throw CocoaError(.fileReadUnsupportedScheme)
        }
        let urls = try FileManager.default.contentsOfDirectory(at: url,
            includingPropertiesForKeys: Array(keys), options: showHidden ? [] : [.skipsHiddenFiles])
        return try urls.map { url in
            try Task.checkCancellation()
            let values = try? url.resourceValues(forKeys: keys)
            return FolderEntry(url: URL(fileURLWithPath: url.standardizedFileURL.path, isDirectory: false), name: values?.name ?? url.lastPathComponent,
                isDirectory: values?.isDirectory == true, isPackage: values?.isPackage == true,
                isLink: values == nil || values?.isSymbolicLink == true || values?.isAliasFile == true,
                isLocal: isLocallyAvailable(ubiquitous: values?.isUbiquitousItem, status: values?.ubiquitousItemDownloadingStatus),
                size: values?.fileSize, modified: values?.contentModificationDate)
        }
    }

    static func isLocallyAvailable(ubiquitous: Bool?, status: URLUbiquitousItemDownloadingStatus?) -> Bool {
        guard ubiquitous == true else { return true }
        // Missing or future cloud states are not evidence of a local copy.
        return status == .current || status == .downloaded
    }

    static func sorted(_ entries: [FolderEntry], by sort: FolderSort, ascending: Bool) -> [FolderEntry] {
        entries.sorted { lhs, rhs in
            if lhs.canEnter != rhs.canEnter { return lhs.canEnter }
            let result: ComparisonResult
            switch sort {
            case .name: result = lhs.name.localizedStandardCompare(rhs.name)
            case .size:
                let a = lhs.isDirectory ? -1 : lhs.size ?? -1
                let b = rhs.isDirectory ? -1 : rhs.size ?? -1
                result = a == b ? .orderedSame : a < b ? .orderedAscending : .orderedDescending
            case .modified:
                let a = lhs.modified ?? .distantPast, b = rhs.modified ?? .distantPast
                result = a.compare(b)
            }
            if result == .orderedSame { return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending }
            return ascending ? result == .orderedAscending : result == .orderedDescending
        }
    }
}

@MainActor
final class FolderPreviewSession {
    struct Location {
        let url: URL
        var selected: URL?
        var scrollY: CGFloat = 0 // Offset from the visible content top, excluding a table header.
        var selectFirstOnLoad = false
    }
    private(set) var root: URL?
    private(set) var history: [Location] = []
    private(set) var entries: [FolderEntry] = []
    private(set) var loading = false
    private(set) var error: Error?
    var onChange: (() -> Void)?
    let preferences: FolderPreviewPreferences
    private var task: Task<Void, Never>?
    private var loadingNotification: Task<Void, Never>?
    private var generation = 0
    private var pendingEnter: URL?
    private var scopedURL: URL?
    var current: Location? { history.last }

    init(preferences: FolderPreviewPreferences = FolderPreviewPreferences()) { self.preferences = preferences }

    func prepare(_ url: URL) {
        close()
        root = URL(fileURLWithPath: url.standardizedFileURL.path, isDirectory: false)
        scopedURL = url.startAccessingSecurityScopedResource() ? url : nil
        history = [Location(url: root!)]
        reload()
    }

    func remember(selected: URL?, scrollY: CGFloat) {
        guard !history.isEmpty, !loading else { return }
        history[history.count - 1].selected = selected
        history[history.count - 1].scrollY = scrollY
    }

    @discardableResult func enter(_ entry: FolderEntry) -> Bool {
        guard entry.canEnter, entries.contains(where: { $0.url == entry.url }),
              contains(entry.url), entry.url.deletingLastPathComponent().standardizedFileURL.path == current?.url.path else { return false }
        history.append(Location(url: entry.url.standardizedFileURL, selectFirstOnLoad: true))
        reload()
        return true
    }

    @discardableResult func enterCurrentSelection() -> Bool {
        guard let selected = current?.selected else { return false }
        if loading {
            pendingEnter = selected
            return true
        }
        guard let entry = entries.first(where: { $0.url == selected }) else { return false }
        return enter(entry)
    }

    func back(to index: Int? = nil) {
        let target = index ?? history.count - 2
        guard history.indices.contains(target), target < history.count - 1 else { return }
        history.removeSubrange((target + 1)..<history.count)
        reload()
    }

    func contains(_ url: URL) -> Bool {
        guard let root else { return false }
        let path = url.standardizedFileURL.path
        return path == root.path || path.hasPrefix(root.path == "/" ? "/" : root.path + "/")
    }

    func reload() {
        pendingEnter = nil
        loadingNotification?.cancel()
        task?.cancel()
        generation += 1
        guard let url = current?.url else { return }
        let token = generation, hidden = preferences.showHidden
        entries = []
        error = nil
        loading = true
        // Fast navigation needs one UI rebuild, without flashing an empty/loading view.
        // For slower storage, keep a visible loading state after a short grace period.
        loadingNotification = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(150)) }
            catch { return }
            guard let self, self.generation == token, self.loading else { return }
            self.onChange?()
        }
        let boundary = root
        let sort = preferences.sort, ascending = preferences.ascending
        let worker = Task.detached {
            let entries = try FolderContentsLoader.load(url, showHidden: hidden, within: boundary)
            try Task.checkCancellation()
            return FolderContentsLoader.sorted(entries, by: sort, ascending: ascending)
        }
        task = Task { [weak self] in
            let result = await withTaskCancellationHandler(operation: { await worker.result }, onCancel: { worker.cancel() })
            guard !Task.isCancelled, let self, self.generation == token else { return }
            self.loadingNotification?.cancel()
            self.loadingNotification = nil
            self.loading = false
            switch result {
            case .success(let entries):
                guard self.preferences.sort == sort, self.preferences.ascending == ascending else {
                    self.reload()
                    return
                }
                self.entries = entries
                if self.current?.selectFirstOnLoad == true {
                    self.history[self.history.count - 1].selected = entries.first?.url
                    self.history[self.history.count - 1].selectFirstOnLoad = false
                }
                if let selected = self.current?.selected, !self.entries.contains(where: { $0.url == selected }) {
                    self.history[self.history.count - 1].selected = nil
                }
            case .failure(let error): self.error = error
            }
            let deferredSelection = self.pendingEnter
            self.pendingEnter = nil
            if self.error == nil, let deferredSelection,
               let entry = self.entries.first(where: { $0.url == deferredSelection }), self.enter(entry) {
                return
            }
            self.onChange?()
        }
    }

    func resort() {
        entries = FolderContentsLoader.sorted(entries, by: preferences.sort, ascending: preferences.ascending)
        onChange?()
    }

    func close() {
        pendingEnter = nil
        generation += 1
        loadingNotification?.cancel()
        loadingNotification = nil
        task?.cancel()
        task = nil
        scopedURL?.stopAccessingSecurityScopedResource()
        scopedURL = nil
        root = nil
        history = []
        entries = []
        error = nil
        loading = false
    }

    deinit { loadingNotification?.cancel(); task?.cancel(); scopedURL?.stopAccessingSecurityScopedResource() }
}
