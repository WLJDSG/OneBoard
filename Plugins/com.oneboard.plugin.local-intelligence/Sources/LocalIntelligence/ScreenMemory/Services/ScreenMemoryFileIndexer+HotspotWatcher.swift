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
        let callback: FSEventStreamCallback = { _, clientInfo, numEvents, eventPaths, _, _ in
            guard let clientInfo else { return }
            let indexer = Unmanaged<ScreenMemoryFileIndexer>.fromOpaque(clientInfo).takeUnretainedValue()
            let paths = Unmanaged<CFArray>.fromOpaque(eventPaths).takeUnretainedValue() as? [String] ?? []
            indexer.enqueueWatchedPaths(Array(paths.prefix(Int(numEvents))))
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
        FSEventStreamStart(stream)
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
        watchDebounceWork?.cancel()
        watchDebounceWork = nil
        pendingWatchPaths.removeAll()
        if let stream = fsEventStream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            fsEventStream = nil
        }
    }

    // MARK: - 独立后台定时增量扫描（不依赖录屏权限或插电空闲门禁）

    private static let periodicScanLock = NSLock()
    private static var periodicScanTimer: DispatchSourceTimer?
    private static var isPeriodicScanRunning = false

    /// 插件激活或用户开启文件索引时启动：延迟 6 秒执行一次轻量增量扫描，之后每 30 分钟增量同步一次。
    func startPeriodicBackgroundScan() {
        guard Self.isEnabled else { return }
        Self.periodicScanLock.lock()
        defer { Self.periodicScanLock.unlock() }
        guard Self.periodicScanTimer == nil else { return }

        let timer = DispatchSource.makeTimerSource(queue: watcherQueue)
        timer.schedule(deadline: .now() + 6, repeating: .seconds(1800), leeway: .seconds(30))
        timer.setEventHandler { [weak self] in
            self?.runBackgroundScanPassIfNeeded(limit: 96)
        }
        Self.periodicScanTimer = timer
        timer.resume()
    }

    func stopPeriodicBackgroundScan() {
        Self.periodicScanLock.lock()
        defer { Self.periodicScanLock.unlock() }
        Self.periodicScanTimer?.cancel()
        Self.periodicScanTimer = nil
    }

    /// 触发一次非阻塞后台增量扫描（带重入保护）。
    func triggerBackgroundScanNow(limit: Int = 128) {
        guard Self.isEnabled else { return }
        watcherQueue.async { [weak self] in
            self?.runBackgroundScanPassIfNeeded(limit: limit)
        }
    }

    private func runBackgroundScanPassIfNeeded(limit: Int) {
        guard Self.isEnabled else { return }
        guard !ProcessInfo.processInfo.isLowPowerModeEnabled else { return }
        Self.periodicScanLock.lock()
        if Self.isPeriodicScanRunning {
            Self.periodicScanLock.unlock()
            return
        }
        Self.isPeriodicScanRunning = true
        Self.periodicScanLock.unlock()
        defer {
            Self.periodicScanLock.lock()
            Self.isPeriodicScanRunning = false
            Self.periodicScanLock.unlock()
        }

        do {
            let added = try scanIncremental(limit: limit, fullList: false)
            if added > 0 {
                AppLogger.shared.info("[FileIndexer] 后台增量扫描完成，新增/更新 \(added) 份文件")
            }
        } catch {
            AppLogger.shared.error("[FileIndexer] 后台增量扫描失败: \(error.localizedDescription)")
        }
    }

    private func enqueueWatchedPaths(_ paths: [String]) {
        guard Self.isEnabled else { return }
        watcherQueue.async { [weak self] in
            guard let self else { return }
            let allowed = Self.activeSupportedExtensions
            for path in paths {
                let url = URL(fileURLWithPath: path)
                guard !Self.isRuntimeLog(path), !Self.shouldExcludeFile(url: url) else { continue }
                let ext = url.pathExtension.lowercased()
                guard allowed.contains(ext) else { continue }
                if self.pendingWatchPaths.count >= 512 { break }
                self.pendingWatchPaths.insert(path)
            }
            guard !self.pendingWatchPaths.isEmpty else { return }
            self.watchDebounceWork?.cancel()
            let work = DispatchWorkItem { [weak self] in
                self?.flushWatchedPaths()
            }
            self.watchDebounceWork = work
            self.watcherQueue.asyncAfter(deadline: .now() + 2.5, execute: work)
        }
    }

    private func flushWatchedPaths() {
        let batch = Array(pendingWatchPaths.prefix(16))
        for path in batch {
            pendingWatchPaths.remove(path)
        }
        for path in batch {
            let url = URL(fileURLWithPath: path)
            guard FileManager.default.fileExists(atPath: path) else {
                try? store.deleteFileIndex(path: path)
                continue
            }
            guard !Self.shouldExcludeFile(url: url) else {
                try? store.deleteFileIndex(path: path)
                continue
            }
            guard let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .contentModificationDateKey, .fileSizeKey]),
                  values.isDirectory != true,
                  let size = values.fileSize, UInt64(size) > 0, UInt64(size) <= Self.maxFileSizeBytes,
                  let mtime = values.contentModificationDate?.timeIntervalSince1970, mtime > 0 else { continue }
            if (try? store.fileFrameExists(path: path, modifiedAt: mtime)) == true { continue }
            if ScreenMemoryImageIndex.extensions.contains(url.pathExtension.lowercased()) {
                _ = try? indexImage(url, modifiedAt: mtime)
                continue
            }
            guard let text = Self.extractText(from: url), !text.isEmpty else { continue }
            let ext = url.pathExtension.lowercased()
            let maxChunks = Self.documentExtensions.contains(ext) ? Self.maxDocumentChunksPerFile : Self.maxCodeChunksPerFile
            let chunks = Self.chunkText(text, maxChunks: maxChunks)
            try? store.saveFileChunks(path: path, fileName: url.lastPathComponent, modifiedAt: mtime, chunks: chunks)
        }
        if !pendingWatchPaths.isEmpty {
            let nextWork = DispatchWorkItem { [weak self] in
                self?.flushWatchedPaths()
            }
            watchDebounceWork = nextWork
            watcherQueue.asyncAfter(deadline: .now() + 1.0, execute: nextWork)
        }
    }
}
