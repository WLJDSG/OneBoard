import CoreServices
import Foundation
import os

private let sentinelLogger = Logger(subsystem: "com.oneboard.mac", category: "AppUninstaller")

private enum AppUninstallerDefaults {
    static let sentinelEnabled = "app_uninstaller_sentinel_enabled"
    static let includeSystemLibrary = "app_uninstaller_include_system_library"
    static let ignoredApps = "app_uninstaller_ignored_apps"
}

/// 同时监听 `/Applications`、`~/Applications` 与 `~/.Trash`：
/// - 提前缓存已安装应用的 Bundle ID 与嵌套扩展信息，即使 `~/.Trash` 受 TCC 限制无法读取，也能在应用从应用程序目录移出时准确扫描残留；
/// - 同时保留 `~/.Trash` 监听以覆盖从下载/桌面直接拖入废纸篓的应用，并按 Bundle ID 去重防重复弹窗。
@MainActor
public final class AppTrashSentinel: ObservableObject {
    public static let shared = AppTrashSentinel()

    @Published private(set) var isRunning = false

    private let systemAppsURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
    private let userAppsURL: URL
    private let trashURL: URL

    private let eventQueue = DispatchQueue(label: "com.oneboard.appuninstaller.fsevents", qos: .utility)
    private var streamRef: FSEventStreamRef?

    private var knownSystemApps = Set<String>()
    private var knownUserApps = Set<String>()
    private var knownTrashApps = Set<String>()
    private var installedAppsIndex: [String: TrashedAppInfo] = [:]
    private var pendingScanTasks: [String: Task<Void, Never>] = [:]
    private var recentTriggeredKeys: [String: Date] = [:]

    private init() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        self.userAppsURL = home.appendingPathComponent("Applications", isDirectory: true)
        self.trashURL = home.appendingPathComponent(".Trash", isDirectory: true)
    }

    public var isEnabled: Bool {
        get {
            UserDefaults.standard.object(forKey: AppUninstallerDefaults.sentinelEnabled) as? Bool ?? true
        }
        set {
            UserDefaults.standard.set(newValue, forKey: AppUninstallerDefaults.sentinelEnabled)
            if newValue {
                start()
            } else {
                stop()
            }
        }
    }

    public func start() {
        guard NSClassFromString("XCTestCase") == nil else { return }
        guard isEnabled else {
            stop()
            return
        }
        guard streamRef == nil else { return }

        knownSystemApps = Self.currentAppNames(in: systemAppsURL)
        knownUserApps = Self.currentAppNames(in: userAppsURL)
        knownTrashApps = Self.currentAppNames(in: trashURL)

        let systemURL = systemAppsURL
        let userURL = userAppsURL
        Task.detached(priority: .utility) {
            let index = Self.buildInstalledAppsIndex(directories: [systemURL, userURL])
            await MainActor.run {
                AppTrashSentinel.shared.installedAppsIndex = index
                sentinelLogger.info("[AppTrashSentinel] 已索引 \(index.count) 个已安装应用元数据")
            }
            await ApplicationCatalog.shared.rememberInstalled(index.values.map(\.bundleURL))
        }

        var watchPaths: [String] = [systemAppsURL.path, trashURL.path]
        if FileManager.default.fileExists(atPath: userAppsURL.path) {
            watchPaths.append(userAppsURL.path)
        }

        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil
        )
        let paths = watchPaths as CFArray
        let flags = FSEventStreamCreateFlags(
            kFSEventStreamCreateFlagUseCFTypes
            | kFSEventStreamCreateFlagNoDefer
            | kFSEventStreamCreateFlagFileEvents
        )

        let callback: FSEventStreamCallback = { _, info, _, _, _, _ in
            guard let info else { return }
            let sentinel = Unmanaged<AppTrashSentinel>.fromOpaque(info).takeUnretainedValue()
            Task { @MainActor in
                sentinel.handleDirectoryChanges()
            }
        }

        guard let stream = FSEventStreamCreate(
            kCFAllocatorDefault,
            callback,
            &context,
            paths,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            0.5,
            flags
        ) else {
            sentinelLogger.error("[AppTrashSentinel] 无法创建 FSEvents 监听流")
            return
        }

        FSEventStreamSetDispatchQueue(stream, eventQueue)
        if FSEventStreamStart(stream) {
            streamRef = stream
            isRunning = true
            sentinelLogger.info("[AppTrashSentinel] 已启动应用卸载监听（/Applications、~/Applications、~/.Trash）")
        } else {
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            sentinelLogger.error("[AppTrashSentinel] 启动 FSEvents 监听失败")
        }
    }

    public func stop() {
        for task in pendingScanTasks.values {
            task.cancel()
        }
        pendingScanTasks.removeAll()
        if let stream = streamRef {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            streamRef = nil
        }
        isRunning = false
    }

    private func handleDirectoryChanges() {
        let currentSystem = Self.currentAppNames(in: systemAppsURL)
        let currentUser = Self.currentAppNames(in: userAppsURL)
        let currentTrash = Self.currentAppNames(in: trashURL)

        let removedFromSystem = knownSystemApps.subtracting(currentSystem)
        let removedFromUser = knownUserApps.subtracting(currentUser)
        let addedToSystem = currentSystem.subtracting(knownSystemApps)
        let addedToUser = currentUser.subtracting(knownUserApps)
        let addedToTrash = currentTrash.subtracting(knownTrashApps)
        let removedFromTrash = knownTrashApps.subtracting(currentTrash)

        knownSystemApps = currentSystem
        knownUserApps = currentUser
        knownTrashApps = currentTrash

        // 为新安装的应用补充元数据缓存
        if !addedToSystem.isEmpty || !addedToUser.isEmpty {
            let newURLs = addedToSystem.map { systemAppsURL.appendingPathComponent($0, isDirectory: true) }
                + addedToUser.map { userAppsURL.appendingPathComponent($0, isDirectory: true) }
            Task.detached(priority: .utility) {
                var updates: [String: TrashedAppInfo] = [:]
                for url in newURLs {
                    if let info = AppLeftoverScanner.inspectAppBundle(at: url) {
                        updates[url.lastPathComponent.lowercased()] = info
                    }
                }
                if !updates.isEmpty {
                    await MainActor.run { [updates] in
                        for (k, v) in updates {
                            AppTrashSentinel.shared.installedAppsIndex[k] = v
                        }
                    }
                    await ApplicationCatalog.shared.rememberInstalled(updates.values.map(\.bundleURL))
                }
            }
        }

        // 若应用重新回到 /Applications 或从废纸篓被还原，取消待扫描任务
        for restored in addedToSystem.union(addedToUser).union(removedFromTrash) {
            pendingScanTasks.removeValue(forKey: restored.lowercased())?.cancel()
        }

        guard isEnabled else { return }

        // 通道 1（主通道，无 TCC 限制）：从 /Applications 或 ~/Applications 移出的应用
        for appFileName in removedFromSystem.union(removedFromUser) {
            guard !currentSystem.contains(appFileName), !currentUser.contains(appFileName) else { continue }
            let cachedInfo = installedAppsIndex.removeValue(forKey: appFileName.lowercased())
            scheduleInspection(for: appFileName, cachedInfo: cachedInfo)
        }

        // 通道 2（补充通道）：从桌面/下载等非应用程序目录直接拖进废纸篓的应用
        for appFileName in addedToTrash {
            let key = appFileName.lowercased()
            if pendingScanTasks[key] == nil {
                scheduleInspection(for: appFileName, cachedInfo: installedAppsIndex[key])
            }
        }
    }

    var knownDisplayNames: [String: String] {
        var names = [String: String]()
        for app in installedAppsIndex.values where !app.bundleID.isEmpty && !app.primaryTitle.isEmpty {
            names[app.bundleID.lowercased()] = app.primaryTitle
        }
        return names
    }

    func markManaged(_ id: String) {
        recentTriggeredKeys = recentTriggeredKeys.filter { Date().timeIntervalSince($0.value) < 5 }
        recentTriggeredKeys[id.lowercased()] = Date()
    }

    private func scheduleInspection(for appFileName: String, cachedInfo: TrashedAppInfo?) {
        let taskKey = appFileName.lowercased()
        pendingScanTasks[taskKey]?.cancel()

        let trashAppURL = trashURL.appendingPathComponent(appFileName, isDirectory: true)
        let includeSystem = UserDefaults.standard.bool(forKey: AppUninstallerDefaults.includeSystemLibrary)
        let ignoredSet = Self.ignoredAppNames()

        pendingScanTasks[taskKey] = Task { @MainActor [weak self] in
            // 防抖：避免覆盖升级或用户立刻撤销删除触发误报
            try? await Task.sleep(nanoseconds: 850_000_000)
            guard !Task.isCancelled, let self else { return }
            self.pendingScanTasks.removeValue(forKey: taskKey)

            let fm = FileManager.default
            let systemAppPath = self.systemAppsURL.appendingPathComponent(appFileName).path
            let userAppPath = self.userAppsURL.appendingPathComponent(appFileName).path
            if fm.fileExists(atPath: systemAppPath) || fm.fileExists(atPath: userAppPath) {
                sentinelLogger.info("[AppTrashSentinel] 检测到同名应用仍在应用程序目录，跳过覆盖更新: \(appFileName)")
                return
            }

            let scanResult = await Task.detached(priority: .utility) { () -> AppUninstallScanResult? in
                // 优先读取废纸篓中实体的 Info.plist；若受 TCC 限制无法读废纸篓，则直接回退到预先缓存的元数据
                let info: TrashedAppInfo?
                if let fromTrash = AppLeftoverScanner.inspectAppBundle(at: trashAppURL) {
                    info = fromTrash
                } else if let cached = cachedInfo {
                    info = TrashedAppInfo(
                        bundleURL: fm.fileExists(atPath: trashAppURL.path) ? trashAppURL : cached.bundleURL,
                        bundleID: cached.bundleID,
                        appName: cached.appName,
                        displayName: cached.displayName,
                        embeddedBundleIDs: cached.embeddedBundleIDs,
                        appGroupIDs: cached.appGroupIDs
                    )
                } else {
                    let fallbackName = (appFileName as NSString).deletingPathExtension
                    guard fallbackName.count >= 4 else { return nil }
                    info = TrashedAppInfo(
                        bundleURL: trashAppURL,
                        bundleID: "",
                        appName: fallbackName,
                        displayName: fallbackName,
                        embeddedBundleIDs: [],
                        appGroupIDs: []
                    )
                }

                guard let resolvedInfo = info else { return nil }
                if resolvedInfo.bundleID.lowercased().hasPrefix("com.oneboard.") { return nil }
                if ignoredSet.contains(resolvedInfo.appName.lowercased())
                    || ignoredSet.contains(resolvedInfo.displayName.lowercased())
                    || ignoredSet.contains(resolvedInfo.bundleID.lowercased()) {
                    return nil
                }

                let installed = InstalledComponents(home: fm.homeDirectoryForCurrentUser, files: fm)
                guard !installed.contains(resolvedInfo.bundleID) else { return nil }
                var result = AppLeftoverScanner.scan(app: resolvedInfo, includeSystemLibrary: includeSystem)
                result.leftovers.removeAll { installed.protects($0.url) }
                if result.isEmpty && !result.missingFullDiskAccess {
                    await ApplicationCatalog.shared.discardIfEmpty(result)
                    sentinelLogger.info("[AppTrashSentinel] 应用 \(resolvedInfo.primaryTitle) 未发现残留文件或权限，静默跳过")
                    return nil
                }
                return result
            }.value

            guard !Task.isCancelled, let scanResult else { return }

            // 5 秒内对同一 Bundle ID / 应用名去重，避免双通道重复弹窗
            let dedupKey = (scanResult.app.bundleID.isEmpty ? scanResult.app.appName : scanResult.app.bundleID).lowercased()
            let now = Date()
            if let last = self.recentTriggeredKeys[dedupKey], now.timeIntervalSince(last) < 5 {
                return
            }
            self.markManaged(dedupKey)

            sentinelLogger.info(
                "[AppTrashSentinel] 检测到卸载应用 \(scanResult.app.primaryTitle)：\(scanResult.leftovers.count) 处残留，\(scanResult.permissions.count) 项权限"
            )
            AppUninstallerWindowManager.shared.show(result: scanResult)
        }
    }

    private nonisolated static func buildInstalledAppsIndex(directories: [URL]) -> [String: TrashedAppInfo] {
        var index: [String: TrashedAppInfo] = [:]
        let fm = FileManager.default
        for dir in directories {
            guard let entries = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else {
                continue
            }
            for url in entries where url.pathExtension.lowercased() == "app" {
                if let info = AppLeftoverScanner.inspectAppBundle(at: url, fileManager: fm) {
                    index[url.lastPathComponent.lowercased()] = info
                }
            }
        }
        return index
    }

    private static func currentAppNames(in directoryURL: URL) -> Set<String> {
        guard let entries = try? FileManager.default.contentsOfDirectory(atPath: directoryURL.path) else {
            return []
        }
        return Set(entries.filter { $0.lowercased().hasSuffix(".app") })
    }

    private static func ignoredAppNames() -> Set<String> {
        let custom = UserDefaults.standard.stringArray(forKey: AppUninstallerDefaults.ignoredApps) ?? []
        return Set((custom + ["OneBoard", "com.oneboard.mac"]).map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() })
    }
}
