import CoreServices
import Foundation

extension ScreenMemoryFileIndexer {
    // MARK: - 热点目录实时监听（FSEvents，保存即增量索引）

    func startHotspotWatcher() {
        guard Self.isEnabled else { return }
        watcherLock.lock()
        defer { watcherLock.unlock() }
        guard fsEventStream == nil else { return }

        let watchDirs = Self.watchedDirectoriesForCurrentScope()
        guard !watchDirs.isEmpty else { return }

        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil
        )
        let callback: FSEventStreamCallback = { _, clientInfo, numEvents, eventPaths, eventFlags, _ in
            guard let clientInfo else { return }
            let indexer = Unmanaged<ScreenMemoryFileIndexer>.fromOpaque(clientInfo).takeUnretainedValue()
            let paths = Unmanaged<CFArray>.fromOpaque(eventPaths).takeUnretainedValue() as? [String] ?? []
            guard paths.count == Int(numEvents) else { return }
            indexer.enqueueWatchedPaths(paths, flags: eventFlags)
        }
        let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer)
        guard let stream = FSEventStreamCreate(
            nil,
            callback,
            &context,
            watchDirs as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            2.0,
            flags
        ) else { return }
        FSEventStreamSetDispatchQueue(stream, watcherQueue)
        guard FSEventStreamStart(stream) else {
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            return
        }
        fsEventStream = stream
    }

    /// 计算当前 `scopeMode` 下应当监听的目录列表（公开给单测验证）。
    static func watchedDirectoriesForCurrentScope() -> [String] {
        let fm = FileManager.default
        var watchSet = Set<String>()
        switch scopeMode {
        case .commonFolders:
            for kind: FileManager.SearchPathDirectory in [.desktopDirectory, .documentDirectory, .downloadsDirectory] {
                if let url = fm.urls(for: kind, in: .userDomainMask).first,
                   fm.fileExists(atPath: url.path) {
                    watchSet.insert(url.standardizedFileURL.path)
                }
            }
        case .custom:
            for dir in customDirectories where fm.fileExists(atPath: dir.path) {
                watchSet.insert(dir.standardizedFileURL.path)
            }
        case .fullHome:
            for kind: FileManager.SearchPathDirectory in [.desktopDirectory, .documentDirectory, .downloadsDirectory] {
                if let url = fm.urls(for: kind, in: .userDomainMask).first,
                   fm.fileExists(atPath: url.path) {
                    watchSet.insert(url.standardizedFileURL.path)
                }
            }
            for dir in customDirectories where fm.fileExists(atPath: dir.path) {
                watchSet.insert(dir.standardizedFileURL.path)
            }
            let home = fm.homeDirectoryForCurrentUser
            if let children = try? fm.contentsOfDirectory(at: home, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
                for child in children {
                    let name = child.lastPathComponent.lowercased()
                    guard name != "library", name != "applications", !excludedFolderNames.contains(name) else { continue }
                    let isDir = (try? child.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
                    if isDir { watchSet.insert(child.standardizedFileURL.path) }
                }
            }
        }
        if let archiveDir = WebArchiveService.archiveDirectoryURL,
           fm.fileExists(atPath: archiveDir.path) {
            watchSet.insert(archiveDir.standardizedFileURL.path)
        }
        return Array(watchSet).sorted()
    }

    func restartHotspotWatcher() {
        stopHotspotWatcher()
        startHotspotWatcher()
    }

    func stopHotspotWatcher() {
        watcherLock.lock()
        defer { watcherLock.unlock() }
        if let stream = fsEventStream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            fsEventStream = nil
        }
        // 与回调和写入批次在同一串行队列释放待办，避免更改目录时并发修改集合。
        watcherQueue.async { [weak self] in
            self?.watchDebounceWork?.cancel()
            self?.watchDebounceWork = nil
            self?.pendingWatchPaths.removeAll()
            self?.watchRecovery.work?.cancel()
            self?.watchRecovery = WatchRecovery()
        }
    }

    // MARK: - 独立后台定时增量扫描（不依赖录屏权限或插电空闲门禁）

    private static let periodicScanLock = NSLock()
    private static var periodicScanTimer: DispatchSourceTimer?
    // 遍历网络卷可能耗时数分钟，不能占用接收本机保存事件的队列。
    private static let backgroundScanQueue = DispatchQueue(label: "com.oneboard.screenmemory.scan", qos: .utility)
    private static var pendingScanLimit: Int?

    /// 插件激活或用户开启文件索引时启动：延迟 6 秒执行一次轻量增量扫描，之后每 30 分钟增量同步一次。
    func startPeriodicBackgroundScan() {
        guard Self.isEnabled else { return }
        Self.periodicScanLock.lock()
        defer { Self.periodicScanLock.unlock() }
        guard Self.periodicScanTimer == nil else { return }

        let timer = DispatchSource.makeTimerSource(queue: Self.backgroundScanQueue)
        timer.schedule(deadline: .now() + 6, repeating: .seconds(1800), leeway: .seconds(30))
        timer.setEventHandler { [weak self] in
            self?.triggerBackgroundScanNow(limit: 256)
        }
        Self.periodicScanTimer = timer
        timer.resume()
    }

    func stopPeriodicBackgroundScan() {
        Self.periodicScanLock.lock()
        defer { Self.periodicScanLock.unlock() }
        Self.periodicScanTimer?.cancel()
        Self.periodicScanTimer = nil
        Self.pendingScanLimit = nil
    }

    /// 串行扫描，执行中最多保留一个待处理请求，采用请求中的最大额度。
    func triggerBackgroundScanNow(limit: Int = 128) {
        guard Self.isEnabled else { return }
        let enqueue = Self.periodicScanLock.withLock {
            let pending = Self.pendingScanLimit
            Self.pendingScanLimit = max(pending ?? 0, limit)
            return pending == nil
        }
        guard enqueue else { return }
        Self.backgroundScanQueue.async { [weak self] in
            let pending = Self.periodicScanLock.withLock {
                defer { Self.pendingScanLimit = nil }
                return Self.pendingScanLimit
            }
            guard let self, let pending, Self.isEnabled, !ProcessInfo.processInfo.isLowPowerModeEnabled else { return }
            self.runBackgroundScanPassIfNeeded(limit: pending)
        }
    }

    private func runBackgroundScanPassIfNeeded(limit: Int) {
        do {
            let added = try scanIncremental(limit: limit, fullList: false)
            if added > 0 {
                AppLogger.shared.info("[FileIndexer] 后台增量扫描完成，新增/更新 \(added) 份文件")
            }
        } catch is CancellationError {
            return
        } catch {
            AppLogger.shared.error("[FileIndexer] 后台增量扫描失败: \(error.localizedDescription)")
        }
    }

    private func enqueueWatchedPaths(_ paths: [String], flags: UnsafePointer<FSEventStreamEventFlags>? = nil) {
        guard Self.isEnabled else { return }
        // FSEventStream 已在 watcherQueue 回调。先筛扩展名和重复项，避免为无关路径创建 URL。
        let allowed = Self.activeSupportedExtensions
        let dropped = FSEventStreamEventFlags(kFSEventStreamEventFlagMustScanSubDirs |
                                              kFSEventStreamEventFlagUserDropped | kFSEventStreamEventFlagKernelDropped)
        var previous: DirectoryRules?
        for (index, path) in paths.enumerated() {
            let event = flags?[index] ?? 0
            if event & dropped != 0 {
                noteMissingEvents(in: path)
                continue
            }
            guard event & FSEventStreamEventFlags(kFSEventStreamEventFlagItemIsDir) == 0,
                  !pendingWatchPaths.contains(path),
                  let dot = path.lastIndex(of: "."), allowed.contains(path[path.index(after: dot)...].lowercased()),
                  !Self.isRuntimeLog(path) else { continue }
            let url = URL(fileURLWithPath: path, isDirectory: false)
            guard !Self.shouldExcludeFile(url: url, previous: &previous) else { continue }
            if pendingWatchPaths.count < 512 {
                pendingWatchPaths.insert(path)
            } else {
                noteMissingEvents(in: url.deletingLastPathComponent().path)
            }
        }
        // 以首个有效事件为准。连续保存或无关事件均不能推迟已经安排的刷新。
        scheduleWatchFlush(after: 2.5)
    }

    private func scheduleWatchFlush(after seconds: TimeInterval) {
        guard !pendingWatchPaths.isEmpty, watchDebounceWork == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            self?.watchDebounceWork = nil
            self?.flushWatchedPaths()
        }
        watchDebounceWork = work
        watcherQueue.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    /// 不重复枚举主目录。范围收窄后，队列里尚未写入的旧路径也必须失效。
    private static func currentWatchPrefixes() -> [String] {
        var roots = configuredDirectories
        if scopeMode == .fullHome { roots.append(contentsOf: customDirectories) }
        if let archive = WebArchiveService.archiveDirectoryURL { roots.append(archive) }
        return roots.map {
            let path = $0.standardizedFileURL.path
            return path.hasSuffix("/") ? path : path + "/"
        }
    }

    /// 以下状态仅由 watcherQueue 访问。事件风暴最多保留一份定向补扫，不重复排队扫描整个范围。
    struct WatchRecovery {
        var directories = Set<String>()
        var work: DispatchWorkItem?
        var nextAllowed: DispatchTime = .now()
        let generation = UUID()
    }

    private func noteMissingEvents(in directory: String) {
        // 根路径和超大范围变更交给既有周期扫描。拒绝把事件溢出升级成全盘扫描。
        guard directory != "/", directory != FileManager.default.homeDirectoryForCurrentUser.path,
              watchRecovery.directories.count < 32,
              watchRecovery.directories.insert(directory).inserted,
              watchRecovery.work == nil else { return }
        let generation = watchRecovery.generation
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let pending: Set<String> = self.watcherQueue.sync {
                guard self.watchRecovery.generation == generation else { return [] }
                let paths = self.watchRecovery.directories
                self.watchRecovery.directories.removeAll()
                self.watchRecovery.work = nil
                self.watchRecovery.nextAllowed = .now() + 300
                return paths
            }
            guard !pending.isEmpty, Self.isEnabled, !ProcessInfo.processInfo.isLowPowerModeEnabled else { return }
            let prefixes = Self.currentWatchPrefixes()
            let directories = pending.compactMap { path -> URL? in
                let url = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL
                let prefix = url.path + "/"
                guard prefixes.contains(where: { prefix.hasPrefix($0) }),
                      !DirectoryRules(prefix).excluded else { return nil }
                return url
            }
            guard !directories.isEmpty else { return }
            _ = try? self.scanIncremental(dirs: directories, limit: 128, fullList: false)
        }
        watchRecovery.work = work
        Self.backgroundScanQueue.asyncAfter(deadline: max(.now() + 2.5, watchRecovery.nextAllowed), execute: work)
    }

    private func flushWatchedPaths() {
        guard Self.isEnabled else { pendingWatchPaths.removeAll(); return }
        let batch = Array(pendingWatchPaths.prefix(16))
        pendingWatchPaths.subtract(batch)
        defer { scheduleWatchFlush(after: 1) }
        let prefixes = Self.currentWatchPrefixes()
        let allowed = Self.activeSupportedExtensions
        guard let metadata = try? store.indexedMetadata(paths: batch) else { return }
        for path in batch {
            guard Self.isEnabled else { return }
            let url = URL(fileURLWithPath: path, isDirectory: false)
            let ext = url.pathExtension.lowercased()
            // FSEvents 可能给出 /private/var 等卷上的真实路径，范围设置保存的是标准化路径。
            let scopedPath = url.standardizedFileURL.path
            guard allowed.contains(ext), prefixes.contains(where: { scopedPath.hasPrefix($0) }) else { continue }
            let prior = metadata[path]?.time
            guard !Self.shouldExcludeFile(url: url) else { continue }
            let values: URLResourceValues
            do {
                values = try url.resourceValues(forKeys: [.isDirectoryKey, .contentModificationDateKey, .fileSizeKey])
            } catch {
                // 网络卷断开、无权限或临时读取失败不能推断文件已删除。
                if prior != nil, (error as? CocoaError)?.code == .fileReadNoSuchFile,
                   FileManager.default.isReadableFile(atPath: url.deletingLastPathComponent().path) {
                    try? store.deleteFileIndex(path: path)
                }
                continue
            }
            guard values.isDirectory != true,
                  let size = values.fileSize, size > 0, UInt64(size) <= Self.maxFileSizeBytes,
                  let mtime = values.contentModificationDate?.timeIntervalSince1970, mtime > 0,
                  prior != mtime else { continue }
            if ScreenMemoryImageIndex.extensions.contains(ext) {
                _ = try? indexImage(url, modifiedAt: mtime, snapshot: .init(modifiedAt: prior))
                continue
            }
            guard let text = Self.extractText(from: url), !text.isEmpty else { continue }
            let maxChunks = Self.documentExtensions.contains(ext) ? Self.maxDocumentChunksPerFile : Self.maxCodeChunksPerFile
            let chunks = Self.chunkText(text, maxChunks: maxChunks)
            guard Self.isEnabled, Self.activeSupportedExtensions.contains(ext),
                  Self.currentWatchPrefixes().contains(where: { scopedPath.hasPrefix($0) }) else { continue }
            _ = try? store.saveFileChunks(path: path, fileName: url.lastPathComponent, modifiedAt: mtime, chunks: chunks,
                                          snapshot: .init(modifiedAt: prior))
        }
    }
}
