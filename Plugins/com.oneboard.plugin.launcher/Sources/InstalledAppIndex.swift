import AppKit
import Foundation

/// 本机已安装应用索引与原生图标缓存。
@MainActor
final class InstalledAppIndex: ObservableObject {
    static let shared = InstalledAppIndex()

    @Published private(set) var apps: [InstalledAppEntry] = []
    private var byBundleID: [String: InstalledAppEntry] = [:]
    private let iconCache = NSCache<NSString, NSImage>()
    private var scanTask: Task<Void, Never>?
    private var prewarmTask: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []
    private var lastScanAt: Date = .distantPast

    private init() {
        iconCache.countLimit = 400
        iconCache.totalCostLimit = 16 * 1024 * 1024
        let center = NSWorkspace.shared.notificationCenter
        observers.append(center.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  let bundleID = app.bundleIdentifier else { return }
            Task { @MainActor [weak self] in
                guard let self else { return }
                if self.byBundleID[bundleID] == nil {
                    self.refreshNow()
                }
            }
        })
    }

    internal init(forTestingApps apps: [InstalledAppEntry], lastScanAt: Date = Date()) {
        self.apps = apps
        self.byBundleID = Dictionary(uniqueKeysWithValues: apps.map { ($0.bundleID, $0) })
        self.lastScanAt = lastScanAt
    }

    func prewarm() {
        guard apps.isEmpty, scanTask == nil else { return }
        refreshNow()
    }

    /// 打开启动台或面板时做轻量过期检查：立即剔除已被卸载的 App，并在超过阈值后后台重扫。
    @discardableResult
    func refreshIfStale(maxAge: TimeInterval = 15) -> Bool {
        let fm = FileManager.default
        let filtered = apps.filter { fm.fileExists(atPath: $0.appURL.path) }
        let didPrune = filtered.count != apps.count
        if didPrune {
            apps = filtered
            byBundleID = Dictionary(uniqueKeysWithValues: filtered.map { ($0.bundleID, $0) })
        }
        if scanTask == nil && Date().timeIntervalSince(lastScanAt) > maxAge {
            refreshNow()
        }
        return didPrune
    }

    func scheduleLaunchpadRefresh() {
        guard scanTask == nil, Date().timeIntervalSince(lastScanAt) > 15 else { return }
        refreshNow()
    }

    func refreshNow() {
        scanTask?.cancel()
        lastScanAt = Date()
        scanTask = Task { [weak self] in
            let scanned = await Task.detached(priority: .utility) {
                Self.scanInstalledApps()
            }.value
            guard !Task.isCancelled, let self else { return }
            self.apps = scanned
            self.byBundleID = Dictionary(uniqueKeysWithValues: scanned.map { ($0.bundleID, $0) })
            self.scanTask = nil
            self.prewarmIcons(for: scanned)
        }
    }

    func entry(for bundleID: String) -> InstalledAppEntry? {
        byBundleID[bundleID]
    }

    func icon(for appURL: URL) -> NSImage {
        let key = appURL.path as NSString
        if let cached = iconCache.object(forKey: key) {
            return cached
        }
        let icon = NSWorkspace.shared.icon(forFile: appURL.path)
        icon.size = NSSize(width: 128, height: 128)
        iconCache.setObject(icon, forKey: key, cost: 128 * 128 * 4)
        return icon
    }

    func trimIdleIcons(keeping items: [LaunchpadItem]) {
        prewarmTask?.cancel()
        prewarmTask = nil
        let retained = Set(items.flatMap { item -> [String] in
            switch item {
            case .app(let id): return [id]
            case .folder(let folder): return Array(folder.appBundleIDs.prefix(9))
            }
        })
        for entry in apps where !retained.contains(entry.bundleID) {
            iconCache.removeObject(forKey: entry.appURL.path as NSString)
        }
    }

    private func prewarmIcons(for entries: [InstalledAppEntry]) {
        prewarmTask?.cancel()
        let paths = entries.map(\.appURL.path)
        guard !paths.isEmpty else { return }

        prewarmTask = Task { [weak self] in
            let batchSize = 12
            var index = 0
            while index < paths.count {
                guard !Task.isCancelled else { return }
                let end = min(index + batchSize, paths.count)
                let slice = Array(paths[index..<end])
                let decoded: [(String, CGImage)] = await Task.detached(priority: .utility) {
                    slice.compactMap { path in
                        guard let cgImage = Self.loadRasterizedIcon(forPath: path) else { return nil }
                        return (path, cgImage)
                    }
                }.value
                guard !Task.isCancelled, let self else { return }
                for (path, cgImage) in decoded {
                    let key = path as NSString
                    if self.iconCache.object(forKey: key) == nil {
                        let image = NSImage(cgImage: cgImage, size: NSSize(width: 128, height: 128))
                        self.iconCache.setObject(image, forKey: key, cost: cgImage.bytesPerRow * cgImage.height)
                    }
                }
                index = end
                await Task.yield()
            }
        }
    }

    nonisolated private static func loadRasterizedIcon(forPath path: String) -> CGImage? {
        let icon = NSWorkspace.shared.icon(forFile: path)
        var proposedRect = CGRect(x: 0, y: 0, width: 128, height: 128)
        guard let sourceCG = icon.cgImage(forProposedRect: &proposedRect, context: nil, hints: nil) else {
            return nil
        }
        let pixelSize = 256
        guard let context = CGContext(
            data: nil,
            width: pixelSize,
            height: pixelSize,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else {
            return sourceCG
        }
        context.interpolationQuality = .high
        context.draw(sourceCG, in: CGRect(x: 0, y: 0, width: pixelSize, height: pixelSize))
        return context.makeImage() ?? sourceCG
    }

    func icon(forBundleID bundleID: String) -> NSImage? {
        guard let entry = byBundleID[bundleID] else { return nil }
        return icon(for: entry.appURL)
    }

    nonisolated static func scanInstalledApps(fileManager: FileManager = .default) -> [InstalledAppEntry] {
        let userApps = fileManager.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true)
        let roots: [(url: URL, isUtilityRoot: Bool)] = [
            (URL(fileURLWithPath: "/Applications", isDirectory: true), false),
            (userApps, false),
            (URL(fileURLWithPath: "/System/Applications", isDirectory: true), false),
            (URL(fileURLWithPath: "/System/Applications/Utilities", isDirectory: true), true),
            (URL(fileURLWithPath: "/System/Cryptexes/App/System/Applications", isDirectory: true), false),
            (URL(fileURLWithPath: "/System/Volumes/Preboot/Cryptexes/App/System/Applications", isDirectory: true), false),
        ]

        var seenBundleIDs = Set<String>()
        var results: [InstalledAppEntry] = []

        for (root, isUtilityRoot) in roots {
            guard fileManager.fileExists(atPath: root.path) else { continue }
            let collected = collectAppBundles(in: root, depth: 0, maxDepth: 2, fileManager: fileManager)
            for appURL in collected {
                let path = appURL.path
                let isUtility = isUtilityRoot || path.hasPrefix("/System/Applications/Utilities/")
                guard let bundle = Bundle(url: appURL),
                      let rawBundleID = bundle.bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !rawBundleID.isEmpty else {
                    continue
                }
                guard !shouldSkip(bundleID: rawBundleID, appURL: appURL) else { continue }
                guard seenBundleIDs.insert(rawBundleID).inserted else { continue }

                let info = bundle.infoDictionary ?? [:]
                let isBackgroundOnly = (info["LSBackgroundOnly"] as? Bool == true)
                    || ((info["LSBackgroundOnly"] as? String)?.lowercased() == "true")
                    || (info["LSBackgroundOnly"] as? String == "1")
                guard !isBackgroundOnly else { continue }
                guard !isUnsupportedInCurrentRegion(info: info) else { continue }
                guard !isHiddenSystemFeatureApp(info: info) else { continue }

                let localizedInfo = bundle.localizedInfoDictionary ?? [:]
                let displayName = fileManager.displayName(atPath: path)
                let cleanedDisplay = displayName.hasSuffix(".app") ? String(displayName.dropLast(4)) : displayName
                let englishName = (info["CFBundleDisplayName"] as? String)
                    ?? (info["CFBundleName"] as? String)
                    ?? appURL.deletingPathExtension().lastPathComponent
                let localizedName = (localizedInfo["CFBundleDisplayName"] as? String)
                    ?? (localizedInfo["CFBundleName"] as? String)
                    ?? (!cleanedDisplay.isEmpty ? cleanedDisplay : englishName)

                let finalLocalized = localizedName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? englishName
                    : localizedName.trimmingCharacters(in: .whitespacesAndNewlines)
                let finalEnglish = englishName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? finalLocalized
                    : englishName.trimmingCharacters(in: .whitespacesAndNewlines)

                let searchEntry = SearchIndexEntry(text: finalLocalized)
                let englishSearchEntry = finalEnglish == finalLocalized ? searchEntry : SearchIndexEntry(text: finalEnglish)
                var indexed = InstalledAppEntry(
                    bundleID: rawBundleID,
                    appURL: appURL,
                    localizedName: finalLocalized,
                    englishName: finalEnglish,
                    isUtility: isUtility,
                    searchEntry: searchEntry,
                    englishSearchEntry: englishSearchEntry
                )
                indexed.removable = PluginApplicationPolicy.canTrash(appURL, id: rawBundleID)
                results.append(indexed)
            }
        }

        return results.sorted {
            $0.localizedName.localizedCaseInsensitiveCompare($1.localizedName) == .orderedAscending
        }
    }

    private nonisolated static func collectAppBundles(
        in directory: URL,
        depth: Int,
        maxDepth: Int,
        fileManager: FileManager
    ) -> [URL] {
        guard depth <= maxDepth,
              let children = try? fileManager.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
              ) else {
            return []
        }

        var apps: [URL] = []
        for child in children {
            if child.pathExtension.lowercased() == "app" {
                apps.append(child)
                continue
            }
            if depth < maxDepth,
               (try? child.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                apps.append(contentsOf: collectAppBundles(in: child, depth: depth + 1, maxDepth: maxDepth, fileManager: fileManager))
            }
        }
        return apps
    }

    private nonisolated static func shouldSkip(bundleID: String, appURL: URL) -> Bool {
        let lowerID = bundleID.lowercased()
        let lowerName = appURL.deletingPathExtension().lastPathComponent.lowercased()
        if lowerID == (Bundle.main.bundleIdentifier ?? "com.oneboard.mac").lowercased() {
            return false
        }
        if lowerName.contains("uninstall") || lowerID.contains("helper") {
            return true
        }
        return false
    }

    nonisolated static func isUnsupportedInCurrentRegion(
        info: [String: Any],
        currentRegionCode: String? = Locale.current.region?.identifier
    ) -> Bool {
        guard let regions = info["LSSupportedRegions"] as? [String],
              !regions.isEmpty,
              let rawRegion = currentRegionCode?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawRegion.isEmpty else {
            return false
        }
        let normalizedCurrent = rawRegion.uppercased()
        return !regions.contains {
            $0.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() == normalizedCurrent
        }
    }

    nonisolated static func isHiddenSystemFeatureApp(info: [String: Any]) -> Bool {
        let isDefaultHidden = (info["LSDefaultSystemHidden"] as? Bool == true)
            || ((info["LSDefaultSystemHidden"] as? NSNumber)?.boolValue == true)
            || (info["LSDefaultSystemHidden"] as? String == "1")
        let hasRequiredFeatureFlags: Bool = {
            if let dict = info["LSRequiredFeatureFlags"] as? [String: Any] {
                return !dict.isEmpty
            }
            return false
        }()
        return isDefaultHidden && hasRequiredFeatureFlags
    }
}
