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

struct FolderSizeResult: Sendable, Equatable {
    let bytes: Int64
    let isPartial: Bool
    let itemCount: Int
    let isComputing: Bool

    static let computing = FolderSizeResult(bytes: 0, isPartial: false, itemCount: 0, isComputing: true)
}

enum FolderSizeCalculator {
    static let defaultMaxItems = 50_000
    static let defaultTimeoutSeconds: TimeInterval = 4.0
    private static let sizeKeys: Set<URLResourceKey> = [
        .isRegularFileKey,
        .isSymbolicLinkKey,
        .isAliasFileKey,
        .totalFileAllocatedSizeKey,
        .fileSizeKey,
        .isUbiquitousItemKey,
        .ubiquitousItemDownloadingStatusKey,
    ]

    static func calculateDirectorySize(
        at url: URL,
        maxItems: Int? = defaultMaxItems,
        timeoutSeconds: TimeInterval? = defaultTimeoutSeconds
    ) -> FolderSizeResult {
        let start = Date()
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: url,
            includingPropertiesForKeys: Array(sizeKeys),
            options: [],
            errorHandler: { _, _ in true }
        ) else {
            return FolderSizeResult(bytes: 0, isPartial: false, itemCount: 0, isComputing: false)
        }

        var totalBytes: Int64 = 0
        var items = 0
        var partial = false

        for case let itemURL as URL in enumerator {
            if Task.isCancelled {
                partial = true
                break
            }
            if let maxItems, items >= maxItems {
                partial = true
                break
            }
            if let timeoutSeconds, Date().timeIntervalSince(start) >= timeoutSeconds {
                partial = true
                break
            }
            items += 1
            guard let values = try? itemURL.resourceValues(forKeys: sizeKeys) else { continue }
            if values.isSymbolicLink == true || values.isAliasFile == true {
                enumerator.skipDescendants()
                continue
            }
            guard values.isRegularFile == true else { continue }
            guard FolderContentsLoader.isLocallyAvailable(
                ubiquitous: values.isUbiquitousItem,
                status: values.ubiquitousItemDownloadingStatus
            ) else { continue }
            let size = values.totalFileAllocatedSize ?? values.fileSize ?? 0
            totalBytes += Int64(max(0, size))
        }

        return FolderSizeResult(bytes: totalBytes, isPartial: partial, itemCount: items, isComputing: false)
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

    static func sorted(
        _ entries: [FolderEntry],
        by sort: FolderSort,
        ascending: Bool,
        directorySizes: [URL: FolderSizeResult] = [:]
    ) -> [FolderEntry] {
        entries.sorted { lhs, rhs in
            if lhs.canEnter != rhs.canEnter { return lhs.canEnter }
            let result: ComparisonResult
            switch sort {
            case .name: result = lhs.name.localizedStandardCompare(rhs.name)
            case .size:
                let a: Int64 = lhs.isDirectory
                    ? (directorySizes[lhs.url]?.bytes ?? -1)
                    : Int64(lhs.size ?? -1)
                let b: Int64 = rhs.isDirectory
                    ? (directorySizes[rhs.url]?.bytes ?? -1)
                    : Int64(rhs.size ?? -1)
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
    private(set) var directorySizes: [URL: FolderSizeResult] = [:]
    private(set) var currentTotalSize: FolderSizeResult = .computing
    var onChange: (() -> Void)?
    var onSizeUpdate: (() -> Void)?
    let preferences: FolderPreviewPreferences
    private var task: Task<Void, Never>?
    private var sizeTask: Task<Void, Never>?
    private var sizeCache: [String: FolderSizeResult] = [:]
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
        sizeTask?.cancel()
        generation += 1
        guard let url = current?.url else { return }
        let token = generation, hidden = preferences.showHidden
        entries = []
        error = nil
        loading = true
        currentTotalSize = .computing
        // Fast navigation needs one UI rebuild, without flashing an empty/loading view.
        // For slower storage, keep a visible loading state after a short grace period.
        loadingNotification = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(150)) }
            catch { return }
            guard let self, self.generation == token, self.loading else { return }
            self.onChange?()
        }
        let boundary = root
        let worker = Task.detached {
            let entries = try FolderContentsLoader.load(url, showHidden: hidden, within: boundary)
            try Task.checkCancellation()
            return entries
        }
        task = Task { [weak self] in
            let result = await withTaskCancellationHandler(operation: { await worker.result }, onCancel: { worker.cancel() })
            guard !Task.isCancelled, let self, self.generation == token else { return }
            self.loadingNotification?.cancel()
            self.loadingNotification = nil
            self.loading = false
            switch result {
            case .success(let entries):
                self.entries = FolderContentsLoader.sorted(entries, by: self.preferences.sort, ascending: self.preferences.ascending, directorySizes: self.directorySizes)
                if self.current?.selectFirstOnLoad == true {
                    self.history[self.history.count - 1].selected = self.entries.first?.url
                    self.history[self.history.count - 1].selectFirstOnLoad = false
                }
                if let selected = self.current?.selected, !self.entries.contains(where: { $0.url == selected }) {
                    self.history[self.history.count - 1].selected = nil
                }
                self.startDirectorySizeCalculation(for: url, entries: self.entries, token: token, unlimited: false)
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
        entries = FolderContentsLoader.sorted(entries, by: preferences.sort, ascending: preferences.ascending, directorySizes: directorySizes)
        onChange?()
    }

    func continueSizeCalculation() {
        guard let url = current?.url else { return }
        startDirectorySizeCalculation(for: url, entries: entries, token: generation, unlimited: true)
    }

    private func startDirectorySizeCalculation(for folderURL: URL, entries: [FolderEntry], token: Int, unlimited: Bool) {
        sizeTask?.cancel()
        let directFilesBytes: Int64 = entries.reduce(0) { sum, entry in
            guard !entry.isDirectory, entry.isLocal, !entry.isLink else { return sum }
            return sum + Int64(max(0, entry.size ?? 0))
        }
        let subdirs = entries.filter { $0.canEnter }
        for dir in subdirs {
            if !unlimited, let cached = sizeCache[dir.url.standardizedFileURL.path] {
                directorySizes[dir.url] = cached
            } else {
                directorySizes[dir.url] = .computing
            }
        }
        recomputeCurrentTotal(directFilesBytes: directFilesBytes, subdirs: subdirs)
        onSizeUpdate?()

        let pendingDirs = subdirs.filter { dir in
            unlimited || sizeCache[dir.url.standardizedFileURL.path] == nil
        }
        guard !pendingDirs.isEmpty else { return }

        sizeTask = Task { [weak self] in
            var lastUIUpdate = Date.distantPast
            for dir in pendingDirs {
                if Task.isCancelled { return }
                let dirURL = dir.url
                let res = await Task.detached(priority: .utility) {
                    FolderSizeCalculator.calculateDirectorySize(
                        at: dirURL,
                        maxItems: unlimited ? nil : FolderSizeCalculator.defaultMaxItems,
                        timeoutSeconds: unlimited ? nil : FolderSizeCalculator.defaultTimeoutSeconds
                    )
                }.value
                guard !Task.isCancelled, let self, self.generation == token else { return }
                self.sizeCache[dirURL.standardizedFileURL.path] = res
                self.directorySizes[dirURL] = res
                self.recomputeCurrentTotal(directFilesBytes: directFilesBytes, subdirs: subdirs)
                if Date().timeIntervalSince(lastUIUpdate) >= 0.15 {
                    lastUIUpdate = Date()
                    if self.preferences.sort == .size {
                        self.entries = FolderContentsLoader.sorted(self.entries, by: .size, ascending: self.preferences.ascending, directorySizes: self.directorySizes)
                    }
                    self.onSizeUpdate?()
                }
            }
            guard !Task.isCancelled, let self, self.generation == token else { return }
            self.recomputeCurrentTotal(directFilesBytes: directFilesBytes, subdirs: subdirs)
            if self.preferences.sort == .size {
                self.entries = FolderContentsLoader.sorted(self.entries, by: .size, ascending: self.preferences.ascending, directorySizes: self.directorySizes)
            }
            self.onSizeUpdate?()
        }
    }

    private func recomputeCurrentTotal(directFilesBytes: Int64, subdirs: [FolderEntry]) {
        var total = directFilesBytes
        var anyComputing = false
        var anyPartial = false
        var totalItems = entries.count
        for dir in subdirs {
            if let res = directorySizes[dir.url] {
                total += res.bytes
                totalItems += res.itemCount
                if res.isComputing { anyComputing = true }
                if res.isPartial { anyPartial = true }
            } else {
                anyComputing = true
            }
        }
        currentTotalSize = FolderSizeResult(
            bytes: total,
            isPartial: anyPartial,
            itemCount: totalItems,
            isComputing: anyComputing
        )
    }

    func close() {
        pendingEnter = nil
        generation += 1
        loadingNotification?.cancel()
        loadingNotification = nil
        task?.cancel()
        task = nil
        sizeTask?.cancel()
        sizeTask = nil
        directorySizes.removeAll()
        sizeCache.removeAll()
        scopedURL?.stopAccessingSecurityScopedResource()
        scopedURL = nil
        root = nil
        history = []
        entries = []
        error = nil
        loading = false
    }

    deinit { loadingNotification?.cancel(); task?.cancel(); sizeTask?.cancel(); scopedURL?.stopAccessingSecurityScopedResource() }
}
