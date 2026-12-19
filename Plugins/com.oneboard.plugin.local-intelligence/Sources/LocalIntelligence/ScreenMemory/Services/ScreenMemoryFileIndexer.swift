import AppKit
import Combine
import CryptoKit
import Foundation
import PDFKit

/// 文件索引范围模式：默认「整个用户主目录」，也支持高频目录与自定义目录。
enum ScreenMemoryFileIndexScopeMode: String, CaseIterable, Identifiable, Sendable {
    case fullHome = "fullHome"
    case commonFolders = "commonFolders"
    case custom = "custom"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .fullHome: return "整个用户主目录"
        case .commonFolders: return "桌面、文稿与下载"
        case .custom: return "自定义目录"
        }
    }

    var subtitle: String {
        switch self {
        case .fullHome: return "自动覆盖主目录下全部文档，跳过系统、代码依赖与敏感目录"
        case .commonFolders: return "仅扫描桌面、文稿与下载中的常见文档"
        case .custom: return "只扫描你手动指定的文件夹"
        }
    }
}

/// 文件索引器（v3 全盘知识库版）：
/// - 默认覆盖整个用户主目录（`~`），优先用 Spotlight (`mdfind`) 增量发现文档（避免递归扫爆磁盘），不可用时自动回退目录枚举；
/// - 超过 2,000 字的长文档自动按段落/标题切块入库，避免长文档后半段搜不到；
/// - 强化隐私排除：系统库、代码依赖、构建缓存、SSH/云凭证、密钥文件与密码/钱包目录一律跳过；
/// - 文件删除后索引同步清理（pruneFileIndex）。
final class ScreenMemoryFileIndexer: @unchecked Sendable {
    static let shared = ScreenMemoryFileIndexer()

    static let enabledDefaultsKey = "screenMemoryFileIndexEnabled"
    static let includeCodeFilesDefaultsKey = "screenMemoryFileIndexIncludeCode"
    static let scopeModeDefaultsKey = "screenMemoryFileIndexScopeMode"
    static let directoriesDefaultsKey = "screenMemoryFileIndexDirectories"
    static let networkDirectoriesDefaultsKey = "screenMemoryFileIndexNetworkDirectories"
    static let lastScanAtDefaultsKey = "screenMemoryFileIndexLastScanAt"
    private static let pptxRepairKey = "screenMemoryFileIndex.pptxPipeRepairV1"
    private static let pdfRescanV2DefaultsKey = "screenMemoryFileIndex.pdfRescanV2Done"

    /// 个人文档与笔记扩展名（默认索引范围）。
    static let documentExtensions: Set<String> = [
        "txt", "md", "markdown", "rst", "org", "rtf", "pdf", "docx", "xlsx", "pptx", "csv", "tsv",
    ]
    /// 代码与配置文件扩展名（仅当开启「包含代码与配置」时纳入索引，移出 `.log`）。
    static let codeAndConfigExtensions: Set<String> = [
        "swift", "py", "js", "ts", "tsx", "jsx", "go", "rs", "java", "sh",
        "json", "jsonl", "yaml", "yml", "toml", "xml", "ini", "conf", "sql", "html", "htm",
    ]
    /// 当前生效的可索引扩展名集合。
    static var activeSupportedExtensions: Set<String> {
        let documents = includeCodeFiles ? documentExtensions.union(codeAndConfigExtensions) : documentExtensions
        return documents.union(ScreenMemoryImageIndex.extensions)
    }
    /// 兼容旧引用：返回当前生效的可索引扩展名集合。
    static var supportedExtensions: Set<String> { activeSupportedExtensions }

    /// 是否同时索引代码与配置文件（默认关闭，仅索引个人文档与笔记）。
    static var includeCodeFiles: Bool {
        get { UserDefaults.standard.bool(forKey: includeCodeFilesDefaultsKey) }
        set { UserDefaults.standard.set(newValue, forKey: includeCodeFilesDefaultsKey) }
    }

    /// 单文件解析上限（100 MB；抽取文本仍受 maxDocumentTextLength / maxCodeTextLength 保护）。
    static let maxFileSizeBytes: UInt64 = 100 * 1024 * 1024
    /// 个人文档抽取上限（足够覆盖长篇 PDF/MD 书籍与笔记）。
    static let maxDocumentTextLength = 160_000
    static let maxDocumentChunksPerFile = 120
    static let maxPDFPages = 400
    /// 代码/配置抽取上限。
    static let maxCodeTextLength = 16_000
    static let maxCodeChunksPerFile = 12
    /// 单块最大字符数与重叠字符数（保留 default 兼容旧调用）。
    static let maxTextLength = maxDocumentTextLength
    static let defaultChunkChars = 1_200
    static let defaultChunkOverlap = 120
    static let maxChunksPerFile = maxDocumentChunksPerFile
    /// 单轮扫描候选文件上限（本机 / 网络存储分别限流，避免海量目录拖垮扫描）。
    private static let maxCandidatesPerScan = 40_000
    private static let maxNetworkCandidatesPerScan = 4_000

    /// 路径里出现这些系统/构建/依赖缓存标记（不区分大小写）才跳过，不拦截用户个人目录。
    static let excludedPathMarkers = [
        "/99-系统管理/", "/library/", "/.git/", ".git/", "/node_modules/", "node_modules/", "/.trash/", "trash/",
        "/deriveddata/", "deriveddata/", "/.build/", ".build/", "/.build-work/", "/pods/", "pods/",
        "/__macosx/", "/.ssh/", "/.gnupg/", "/.aws/", "/.kube/", "/.npm/", "/.pnpm-store/",
        "/.cargo/", "/.rustup/", "/.pyenv/", "/.venv/", "/venv/", "/site-packages/",
        "/applications/", "/keychains/", "/.cache/", "/.local/", "/.gradle/", "/.m2/", "/.next/", "/.nuxt/",
        "/#recycle/", "/@eadir/", "/.synologyworkingdirectory/", "/$recycle.bin/", "/.appledouble/",
    ]
    /// 仅跳过系统缓存、代码依赖与 NAS 系统回收站/缩略图目录，不再拦截用户个人中文/英文目录。
    static let excludedFolderNames: Set<String> = [
        "keychain", "keychains", ".ssh", ".gnupg", ".aws", ".kube", "node_modules", "deriveddata",
        "#recycle", "@eadir", ".synologyworkingdirectory", "$recycle.bin", ".appledouble", "system volume information",
    ]
    /// 文件名命中明显密钥/凭据特征时跳过。
    private static let excludedFileNames: Set<String> = [
        ".env", "id_rsa", "id_ed25519", "id_ecdsa", "credentials", "credentials.json", "secrets.json",
    ]
    /// 文件名包含高敏凭证/恢复码关键词时跳过，避免账号恢复密钥进入本地知识库。
    private static let excludedFileNameKeywords: [String] = [
        "recovery-key", "recovery_key", "recovery-code", "recovery_code",
        "recovery-codes", "recovery_codes", "backup-code", "backup_code",
        "backup-codes", "backup_codes", "private-key", "private_key",
        "seed-phrase", "seed_phrase", "mnemonic", "recovery", "secret-key", "secret_key",
    ]
    private static let excludedFileExtensions: Set<String> = [
        "pem", "key", "p12", "pfx", "jks", "keystore", "kdbx", "1pux",
    ]

    /// 是否启用（设置页开关，默认开）。
    static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: enabledDefaultsKey) as? Bool ?? true
    }

    /// 索引范围模式（默认：整个用户主目录）。
    static var scopeMode: ScreenMemoryFileIndexScopeMode {
        get {
            guard let raw = UserDefaults.standard.string(forKey: scopeModeDefaultsKey),
                  let mode = ScreenMemoryFileIndexScopeMode(rawValue: raw) else {
                return .fullHome
            }
            return mode
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: scopeModeDefaultsKey)
        }
    }

    static var lastScanAt: Date? {
        let ts = UserDefaults.standard.double(forKey: lastScanAtDefaultsKey)
        return ts > 0 ? Date(timeIntervalSince1970: ts) : nil
    }

    /// 自定义目录列表（仅 `.custom` 模式或显式覆盖时使用）。
    static var customDirectories: [URL] {
        get {
            guard let raw = UserDefaults.standard.stringArray(forKey: directoriesDefaultsKey), !raw.isEmpty else {
                return []
            }
            return raw.compactMap { URL(fileURLWithPath: $0, isDirectory: true) }
        }
        set {
            UserDefaults.standard.set(newValue.map(\.path), forKey: directoriesDefaultsKey)
        }
    }

    /// 网络存储 / NAS 索引目录列表（叠加在任意本机索引模式之上，断开挂载时自动保留已有知识索引）。
    static var networkDirectories: [URL] {
        get {
            guard let raw = UserDefaults.standard.stringArray(forKey: networkDirectoriesDefaultsKey), !raw.isEmpty else {
                return []
            }
            return raw.compactMap { URL(fileURLWithPath: $0, isDirectory: true) }
        }
        set {
            var seen = Set<String>()
            let unique = newValue.map(\.standardizedFileURL.path).filter { seen.insert($0).inserted }
            UserDefaults.standard.set(unique, forKey: networkDirectoriesDefaultsKey)
        }
    }

    /// 检测当前 macOS 已挂载的网络卷（SMB / AFP / NFS / WebDAV 等 NAS 共享卷）。
    static func mountedNetworkVolumes() -> [URL] {
        let keys: [URLResourceKey] = [.volumeIsLocalKey, .volumeNameKey, .isDirectoryKey]
        guard let volumes = FileManager.default.mountedVolumeURLs(
            includingResourceValuesForKeys: keys,
            options: [.skipHiddenVolumes]
        ) else {
            return []
        }
        return volumes.filter { url in
            let values = try? url.resourceValues(forKeys: Set(keys))
            return values?.volumeIsLocal == false
        }.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    /// 检查网络存储目录当前是否已挂载且可读（离线时返回 false，跳过扫描并保留历史索引）。
    static func isNetworkDirectoryOnline(_ url: URL) -> Bool {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else {
            return false
        }
        return FileManager.default.isReadableFile(atPath: url.path)
    }

    /// 手动输入路径的解析结果。
    enum NetworkPathResolution {
        case resolved(URL)
        case notMounted
        case invalid
    }

    /// 解析手动输入的 NAS 路径：已挂载本地路径直接采用；smb:// 等 URL 在
    /// 已挂载卷中按原始挂载来源匹配；都不满足时返回待挂载/无效。
    /// 必须在后台线程调用，避免对网络路径做主线程 stat。
    static func resolveNetworkPathInput(_ raw: String) -> NetworkPathResolution {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return .invalid }
        let fm = FileManager.default

        let networkSchemes: Set<String> = ["smb", "nfs", "webdav", "afp", "cifs", "ftp"]
        if let url = URL(string: text), let scheme = url.scheme?.lowercased(), networkSchemes.contains(scheme), url.host != nil {
            // 在已挂载网络卷中按原始挂载来源（host + 共享名）匹配
            let volumes = fm.mountedVolumeURLs(includingResourceValuesForKeys: [.volumeURLForRemountingKey, .volumeNameKey], options: [.skipHiddenVolumes]) ?? []
            let host = url.host?.lowercased()
            let share = url.pathComponents.dropFirst().first
            for volume in volumes {
                guard let remount = try? volume.resourceValues(forKeys: [.volumeURLForRemountingKey]).volumeURLForRemounting else { continue }
                let remountHost = remount.host?.lowercased()
                let remountShare = remount.pathComponents.dropFirst().first
                if host == remountHost, share == nil || share == remountShare {
                    return .resolved(volume)
                }
            }
            return .notMounted
        }

        // 本地路径：需已存在、是目录且可读
        guard text.hasPrefix("/") else { return .invalid }
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: text, isDirectory: &isDir), isDir.boolValue, fm.isReadableFile(atPath: text) else {
            return .invalid
        }
        return .resolved(URL(fileURLWithPath: text, isDirectory: true))
    }

    /// 判断路径是否位于网络卷或已配置的网络存储目录下。
    static func isNetworkPath(_ path: String) -> Bool {
        if path.hasPrefix("/Volumes/") {
            let url = URL(fileURLWithPath: path)
            if let isLocal = try? url.resourceValues(forKeys: [.volumeIsLocalKey]).volumeIsLocal, !isLocal {
                return true
            }
        }
        for dir in networkDirectories {
            let prefix = dir.path.hasSuffix("/") ? dir.path : (dir.path + "/")
            if path.hasPrefix(prefix) || path == dir.path {
                return true
            }
        }
        return false
    }

    /// 当前生效的本机索引目录。
    static var configuredDirectories: [URL] {
        switch scopeMode {
        case .fullHome:
            return [FileManager.default.homeDirectoryForCurrentUser]
        case .commonFolders:
            var dirs = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask)
            dirs.append(contentsOf: FileManager.default.urls(for: .documentDirectory, in: .userDomainMask))
            dirs.append(contentsOf: FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask))
            return dirs
        case .custom:
            let custom = customDirectories
            if !custom.isEmpty { return custom }
            return [FileManager.default.homeDirectoryForCurrentUser]
        }
    }

    /// 存储入口（测试注入临时库，生产用全局单例）。
    private let storeProvider: () -> ScreenMemoryStore

    init(storeProvider: @escaping () -> ScreenMemoryStore = { ScreenMemoryStore.shared }) {
        self.storeProvider = storeProvider
    }

    var store: ScreenMemoryStore { storeProvider() }

    private let scanLock = NSLock()
    let scanning = CurrentValueSubject<Bool, Never>(false)

    // MARK: - 扫描

    /// 增量扫描一轮，返回本次新写/更新的文件数。
    @discardableResult
    func scanIncremental(dirs: [URL]? = nil, limit: Int = 32, fullList: Bool = false) throws -> Int {
        guard Self.isEnabled else { return 0 }
        // 自动扫描不堆积。显式请求和新加目录串行执行，避免同时解析同一份网络文档。
        if fullList || dirs != nil { scanLock.lock() }
        else if !scanLock.try() { return 0 }
        defer { scanning.send(false); scanLock.unlock() }
        guard Self.isEnabled else { return 0 }
        scanning.send(true)
        var localRoots = dirs ?? Self.configuredDirectories
        if dirs == nil, let archiveDir = WebArchiveService.archiveDirectoryURL {
            let archivePath = archiveDir.standardizedFileURL.path
            if !localRoots.contains(where: { $0.standardizedFileURL.path == archivePath }) {
                localRoots.append(archiveDir)
            }
        }
        let networkRoots = dirs == nil ? Self.networkDirectories : []
        let useSpotlight = dirs == nil && Self.scopeMode == .fullHome
        let localCandidates = Self.collectCandidates(in: localRoots, preferSpotlight: useSpotlight)
        var indexed = 0
        var imageCount = 0
        // 图片有独立的识别预算，先处理普通文档；重扫未变化的图片不占识别名额。
        let imageLimit = fullList ? 96 : min(24, max(1, limit / 3))
        var imageAttempts = 0
        var seenContentHashes: Set<String> = []
        let needPDFRescan = !UserDefaults.standard.bool(forKey: Self.pdfRescanV2DefaultsKey)

        // 旧解压器可能只保存了部分页面。只记待修复的帧 ID，离线文件留到下一轮。
        let defaults = UserDefaults.standard
        var repairIDs = Set(defaults.stringArray(forKey: Self.pptxRepairKey) ?? [])
        if dirs == nil && defaults.object(forKey: Self.pptxRepairKey) == nil {
            repairIDs = try store.indexedPresentationIDs()
            defaults.set(Array(repairIDs), forKey: Self.pptxRepairKey)
        }
        @discardableResult
        func indexBatch(_ batch: [URL], until end: Int, imageEnd: Int) throws -> [URL] {
            guard !batch.isEmpty else { return [] }
            let metadata = try store.indexedMetadata(paths: batch.map(\.path))
            var candidates: [URL] = []
            var images: [URL] = []
            for file in batch {
                if ScreenMemoryImageIndex.extensions.contains(file.pathExtension.lowercased()) {
                    images.append(file)
                } else {
                    candidates.append(file)
                }
            }
            var rest: [URL] = []
            let repairPaths = Set(metadata.keys.filter { path in
                !repairIDs.isEmpty && path.lowercased().hasSuffix(".pptx")
                    && repairIDs.contains(ScreenMemoryStore.fileFrameID(path: path))
            })
            let worklist = repairPaths.isEmpty ? candidates :
                candidates.filter { repairPaths.contains($0.path) } + candidates.filter { !repairPaths.contains($0.path) }
            for (index, file) in worklist.enumerated() {
                try Task.checkCancellation()
                guard Self.isEnabled else { throw CancellationError() }
                if indexed >= end { rest.append(contentsOf: worklist[index...]); break }
                let path = file.path
                guard !Self.isRuntimeLog(path), !Self.shouldExcludeFile(url: file) else { continue }
                let ext = file.pathExtension.lowercased()
                let mtime = (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)?.timeIntervalSince1970 ?? 0
                guard mtime > 0 else { continue }
                if !repairPaths.contains(path), let previous = metadata[path], abs(previous.time - mtime) < 1,
                   !(needPDFRescan && ext == "pdf" && previous.count == 16) { continue }
                guard let text = Self.extractText(from: file), !text.isEmpty else { continue }
                if text.count >= 200 {
                    let hash = SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
                    if !seenContentHashes.insert(hash).inserted { continue }
                }
                let maxChunks = Self.documentExtensions.contains(ext) ? Self.maxDocumentChunksPerFile : Self.maxCodeChunksPerFile
                let chunks = Self.chunkText(text, maxChunks: maxChunks)
                guard !chunks.isEmpty, Self.isEnabled else { continue }
                try store.saveFileChunks(
                    path: path,
                    fileName: file.lastPathComponent,
                    modifiedAt: mtime,
                    chunks: chunks
                )
                if repairPaths.contains(path) {
                    repairIDs.remove(ScreenMemoryStore.fileFrameID(path: path))
                    defaults.set(Array(repairIDs), forKey: Self.pptxRepairKey)
                }
                indexed += 1
            }
            for (index, file) in images.enumerated() {
                if imageAttempts >= imageEnd {
                    if imageEnd < imageLimit { rest.append(contentsOf: images[index...]) }
                    break
                }
                try Task.checkCancellation()
                guard canAnalyzeImages else { break }
                let path = file.path
                guard !Self.isRuntimeLog(path),
                      let time = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate?.timeIntervalSince1970,
                      metadata[path]?.time != time else { continue }
                imageAttempts += 1
                if try indexImage(file, modifiedAt: time) { imageCount += 1 }
            }
            return rest
        }

        // 本机先写入，给 NAS 留一半名额。网络目录边枚举边入库，不等所有共享目录返回。
        let localLimit = networkRoots.isEmpty ? limit : limit / 2
        let deferred = try indexBatch(localCandidates, until: localLimit, imageEnd: networkRoots.isEmpty ? imageLimit : imageLimit / 2)
        let onlineNetworkRoots = networkRoots.filter { Self.isNetworkDirectoryOnline($0) }
        let offlineNetworkPrefixes = Set(networkRoots.map(\.path)).subtracting(onlineNetworkRoots.map(\.path))
        var validPaths = Set(localCandidates.map(\.path))
        var batch: [URL] = []
        let complete = try Self.enumerateCandidates(in: onlineNetworkRoots,
            maxCandidates: Self.maxNetworkCandidatesPerScan) { url, _ in
            guard validPaths.insert(url.path).inserted else { return true }
            if imageAttempts >= imageLimit && ScreenMemoryImageIndex.extensions.contains(url.pathExtension.lowercased()) {
                return fullList || indexed < limit
            }
            if indexed < limit {
                batch.append(url)
                if batch.count == 32 {
                    try indexBatch(batch, until: limit, imageEnd: imageLimit)
                    batch.removeAll(keepingCapacity: true)
                }
            }
            return fullList || indexed < limit
        }
        try indexBatch(batch, until: limit, imageEnd: imageLimit)
        try indexBatch(deferred, until: limit, imageEnd: imageLimit)
        try Task.checkCancellation()
        guard Self.isEnabled else { return indexed }
        if needPDFRescan && fullList {
            UserDefaults.standard.set(true, forKey: Self.pdfRescanV2DefaultsKey)
        }

        // 被候选上限截断的清单不能用来推断文件已经删除。
        if fullList && dirs == nil && complete && localCandidates.count < Self.maxCandidatesPerScan {
            var preserved = offlineNetworkPrefixes
            if let archivePath = WebArchiveService.archiveDirectoryURL?.standardizedFileURL.path {
                preserved.insert(archivePath)
            }
            try store.pruneFileIndex(validPaths: validPaths, preservingPrefixes: preserved)
        }
        _ = try? store.pruneExcludedFileFrames(
            includeCodeFiles: Self.includeCodeFiles,
            documentExtensions: Self.documentExtensions
        )
        if dirs == nil {
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: Self.lastScanAtDefaultsKey)
        }
        return indexed + imageCount
    }

    private let imageLock = NSLock()
    private var canAnalyzeImages: Bool {
        let process = ProcessInfo.processInfo
        return Self.isEnabled && !Task.isCancelled && !process.isLowPowerModeEnabled
            && process.thermalState.rawValue < ProcessInfo.ThermalState.serious.rawValue
            && (PluginHostBridge.context?.allowsBackgroundImageAnalysis?() ?? true)
    }

    /// 扫描、FSEvents 和 Finder 共用单通道，不在内存中排队保留解码图。
    func indexImage(_ file: URL, modifiedAt: TimeInterval) throws -> Bool {
        guard canAnalyzeImages, imageLock.try() else { return false }
        defer { imageLock.unlock() }
        return try autoreleasepool {
            let path = file.path
            guard !Self.shouldExcludeFile(url: file), !Self.isRuntimeLog(path),
                  let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey]),
                  values.isRegularFile == true, values.isSymbolicLink != true,
                  values.ubiquitousItemDownloadingStatus != .notDownloaded,
                  let size = values.fileSize, size > 0, size <= ScreenMemoryImageIndex.byteLimit,
                  let fileHandle = try? FileHandle(forReadingFrom: file) else { return false }
            defer { try? fileHandle.close() }
            guard let data = try? fileHandle.read(upToCount: size + 1), data.count == size else { return false }
            let digest = Data(SHA256.hash(data: data))
            let existing = try store.indexedImageText(digest: digest)
            guard let text = existing ?? (try? ScreenMemoryImageIndex.analyze(data)), canAnalyzeImages else { return false }
            try store.saveFileChunks(path: path, fileName: file.lastPathComponent, modifiedAt: modifiedAt,
                                     chunks: [text], imageDigest: digest)
            return true
        }
    }

    /// 索引单个指定文件（供 Finder 右键「加入本地知识库」直接入库）。
    @discardableResult
    func indexSingleFile(_ file: URL) throws -> Bool {
        let path = file.standardizedFileURL.path
        let ext = file.pathExtension.lowercased()
        let mtime = (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)?.timeIntervalSince1970
            ?? Date().timeIntervalSince1970
        if ScreenMemoryImageIndex.extensions.contains(ext) {
            return try indexImage(file.standardizedFileURL, modifiedAt: mtime)
        }
        guard let text = Self.extractText(from: file), !text.isEmpty else { return false }
        let maxChunks = Self.documentExtensions.contains(ext) ? Self.maxDocumentChunksPerFile : Self.maxCodeChunksPerFile
        let chunks = Self.chunkText(text, maxChunks: maxChunks)
        try store.saveFileChunks(
            path: path,
            fileName: file.lastPathComponent,
            modifiedAt: mtime,
            chunks: chunks
        )
        return true
    }

    /// 从 Finder 右键将选中的文件或目录加入本地知识库。
    static func addFromFinder(urls: [URL], autoIndex: Bool) {
        let fileManager = FileManager.default
        var directoriesToScan: [URL] = []
        var filesToIndex: [URL] = []
        var addedDirectory = false

        for rawURL in urls {
            let url = rawURL.standardizedFileURL
            var isDirectory: ObjCBool = false
            guard fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory) else { continue }
            if isDirectory.boolValue {
                if isNetworkPath(url.path) {
                    var dirs = networkDirectories
                    if !dirs.contains(where: { $0.standardizedFileURL.path == url.path }) {
                        dirs.append(url)
                        networkDirectories = dirs
                        addedDirectory = true
                    }
                } else {
                    var dirs = customDirectories
                    if !dirs.contains(where: { $0.standardizedFileURL.path == url.path }) {
                        dirs.append(url)
                        customDirectories = dirs
                        addedDirectory = true
                    }
                }
                directoriesToScan.append(url)
            } else {
                filesToIndex.append(url)
            }
        }

        if addedDirectory {
            shared.restartHotspotWatcher()
        }

        guard autoIndex, (!directoriesToScan.isEmpty || !filesToIndex.isEmpty) else { return }
        let dirsSnapshot = directoriesToScan
        let filesSnapshot = filesToIndex
        Task.detached(priority: .utility) {
            if !dirsSnapshot.isEmpty {
                _ = try? ScreenMemoryFileIndexer.shared.scanIncremental(dirs: dirsSnapshot, limit: 64)
            }
            for file in filesSnapshot {
                _ = try? ScreenMemoryFileIndexer.shared.indexSingleFile(file)
            }
        }
    }

    /// 检查桌面/文稿/下载等 macOS TCC 受保护目录是否可读，供 UI 提示授权「完全磁盘访问权限」。
    static func hasProtectedFoldersAccess() -> Bool {
        let fm = FileManager.default
        let dirs: [FileManager.SearchPathDirectory] = [.desktopDirectory, .documentDirectory, .downloadsDirectory]
        var checkedAny = false
        for kind in dirs {
            guard let url = fm.urls(for: kind, in: .userDomainMask).first,
                  fm.fileExists(atPath: url.path) else { continue }
            checkedAny = true
            if (try? fm.contentsOfDirectory(atPath: url.path)) == nil {
                return false
            }
        }
        return checkedAny ? true : true
    }

    /// 供 UI「立即扫描」调用的异步入口（提高单次上限，尽量一轮补齐全部文档）。
    func scanNowAsync(limit: Int = 2000, fullList: Bool = true) async -> Int {
        await Task.detached(priority: .utility) { [self] in
            (try? scanIncremental(limit: limit, fullList: fullList)) ?? 0
        }.value
    }

    /// 路径过滤（仅排除系统/构建缓存与密钥证书文件，公开给单测验证）。
    static func isExcludedPath(_ path: String) -> Bool {
        let lower = path.lowercased()
        if excludedPathMarkers.contains(where: { lower.contains($0) }) { return true }
        let url = URL(fileURLWithPath: path, isDirectory: false)
        let fileName = url.lastPathComponent.lowercased()
        if fileName.hasPrefix(".") || excludedFileNames.contains(fileName) { return true }
        if excludedFileNameKeywords.contains(where: { fileName.contains($0) }) { return true }
        if excludedFileExtensions.contains(url.pathExtension.lowercased()) { return true }
        let components = url.deletingLastPathComponent().pathComponents
        for comp in components {
            let c = comp.lowercased()
            if excludedFolderNames.contains(c) { return true }
        }
        return false
    }

    /// 自动任务跳过轮转日志，保留已存档记录和 Finder 手动导入能力。
    static func isRuntimeLog(_ path: String) -> Bool {
        let lower = path.lowercased()
        return lower.contains("/logs/") || lower.contains("/log/") || lower.hasSuffix(".log.txt")
            || (lower.hasSuffix(".txt") && lower.split(separator: "/").last?.contains(".debug") == true)
    }

    /// 排除压缩前端产物、构建输出目录、Axure 原型机器脚本及日志文件。
    static func shouldExcludeFile(url: URL) -> Bool {
        let path = url.path
        if isExcludedPath(path) { return true }
        let lowerPath = path.lowercased()
        if ScreenMemoryImageIndex.extensions.contains(url.pathExtension.lowercased()),
           [".xcassets/", ".imageset/", ".appiconset/", "/.thumbnails/", "/thumbnails/", "/__snapshots__/"].contains(where: lowerPath.contains) { return true }
        let fileName = url.lastPathComponent.lowercased()
        let ext = url.pathExtension.lowercased()
        if ext == "log" { return true }
        let noisySuffixes = [
            ".min.js", ".min.css", ".bundle.js", ".chunk.js", ".temp.js", ".map", ".d.ts",
        ]
        if noisySuffixes.contains(where: { fileName.hasSuffix($0) }) { return true }
        if fileName == "package-lock.json" || fileName == "yarn.lock" || fileName == "pnpm-lock.yaml" {
            return true
        }
        let noisyPathMarkers = ["/resources/scripts/", "/data/document.js", "/dist/", "/out/", "/target/"]
        if noisyPathMarkers.contains(where: { lowerPath.contains($0) }) { return true }
        return false
    }

    /// 检测压缩代码（无换行或单行极长的 JS/CSS/HTML/JSON/XML）。
    static func isLikelyMinifiedContent(_ text: String, ext: String) -> Bool {
        let codeOrWeb: Set<String> = ["js", "css", "html", "htm", "json", "xml"]
        guard codeOrWeb.contains(ext.lowercased()) else { return false }
        let head = String(text.prefix(2000))
        if head.count >= 450 && !head.contains("\n") { return true }
        let lines = head.components(separatedBy: .newlines).filter { !$0.isEmpty }
        guard !lines.isEmpty else { return false }
        let avgLen = Double(head.count) / Double(lines.count)
        return avgLen > 400
    }

    /// 收集候选文件（mtime 新→旧）：始终执行目录枚举并与 Spotlight 结果合并去重，不再因 mdfind 返回少量结果就漏扫。
    static func collectCandidates(in roots: [URL], preferSpotlight: Bool = false) -> [URL] {
        let prioritizedRoots = expandPrioritizedRoots(roots)
        var merged: [(url: URL, mtime: Date)] = []
        var seen = Set<String>()

        for url in collectCandidatesViaEnumerator(in: prioritizedRoots, maxCandidates: maxCandidatesPerScan) {
            let path = url.standardizedFileURL.path
            guard seen.insert(path).inserted else { continue }
            let mtime = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            merged.append((url, mtime))
        }

        if preferSpotlight, let spotlight = collectCandidatesViaSpotlight(in: roots) {
            for url in spotlight {
                let path = url.standardizedFileURL.path
                guard seen.insert(path).inserted else { continue }
                let mtime = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                merged.append((url, mtime))
            }
        }

        return merged.sorted { $0.mtime > $1.mtime }.map(\.url)
    }

    /// 扫描用户主目录时，优先排入 Desktop / Documents / Downloads，避免单个超大代码目录先占满配额。
    private static func expandPrioritizedRoots(_ roots: [URL]) -> [URL] {
        let homePath = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
        var ordered: [URL] = []
        var seen = Set<String>()
        for root in roots {
            let std = root.standardizedFileURL.path
            if std == homePath {
                let fm = FileManager.default
                for kind: FileManager.SearchPathDirectory in [.desktopDirectory, .documentDirectory, .downloadsDirectory] {
                    if let url = fm.urls(for: kind, in: .userDomainMask).first,
                       seen.insert(url.standardizedFileURL.path).inserted {
                        ordered.append(url)
                    }
                }
                if let children = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
                    for child in children {
                        let cPath = child.standardizedFileURL.path
                        guard !seen.contains(cPath) else { continue }
                        let name = child.lastPathComponent.lowercased()
                        if name == "library" || name == "applications" || excludedFolderNames.contains(name) { continue }
                        if seen.insert(cPath).inserted { ordered.append(child) }
                    }
                }
            } else if seen.insert(std).inserted {
                ordered.append(root)
            }
        }
        return ordered
    }

    /// Spotlight 快速发现：按扩展名在主目录下查近期文档，毫秒级、避免全盘递归。
    private static func collectCandidatesViaSpotlight(in roots: [URL]) -> [URL]? {
        guard FileManager.default.fileExists(atPath: "/usr/bin/mdfind") else { return nil }
        let allowed = activeSupportedExtensions.subtracting(ScreenMemoryImageIndex.extensions)
        let extExpr = allowed.sorted().map { "kMDItemFSName == '*.\($0)'c" }.joined(separator: " || ")
        var found: [(url: URL, mtime: Date)] = []
        var seen = Set<String>()

        for root in roots {
            guard FileManager.default.fileExists(atPath: root.path) else { continue }
            let result = ProcessRunner.run(
                executablePath: "/usr/bin/mdfind",
                arguments: ["-onlyin", root.path, extExpr],
                timeout: 12
            )
            guard !result.timedOut, result.exitCode == 0 else { continue }
            let output = result.stdoutString
            for line in output.split(separator: "\n") {
                if found.count >= maxCandidatesPerScan { break }
                let path = String(line)
                guard !path.isEmpty, !seen.contains(path) else { continue }
                let url = URL(fileURLWithPath: path)
                guard !shouldExcludeFile(url: url),
                      allowed.contains(url.pathExtension.lowercased()) else { continue }
                let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .contentModificationDateKey, .fileSizeKey])
                guard values?.isDirectory != true else { continue }
                let size = UInt64(values?.fileSize ?? 0)
                guard size > 0, size <= maxFileSizeBytes else { continue }
                seen.insert(path)
                found.append((url, values?.contentModificationDate ?? .distantPast))
            }
        }
        return found.sorted { $0.mtime > $1.mtime }.map(\.url)
    }

    private static func collectCandidatesViaEnumerator(in roots: [URL], maxCandidates: Int = maxCandidatesPerScan) -> [URL] {
        var found: [(url: URL, mtime: Date)] = []
        _ = enumerateCandidates(in: roots, maxCandidates: maxCandidates) { url, time in
            found.append((url, time))
            return true
        }
        return found.sorted { $0.mtime > $1.mtime }.map(\.url)
    }

    private static func enumerateCandidates(in roots: [URL], maxCandidates: Int,
        visit: (URL, Date) throws -> Bool) rethrows -> Bool {
        var count = 0
        var images = 0
        var complete = true
        let allowed = activeSupportedExtensions
        for root in roots {
            guard FileManager.default.fileExists(atPath: root.path) else { complete = false; continue }
            let enumerator = FileManager.default.enumerator(
                at: root,
                includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey, .fileSizeKey],
                options: [.skipsHiddenFiles, .skipsPackageDescendants],
                errorHandler: { _, _ in complete = false; return true }
            )
            guard let enumerator else { complete = false; continue }
            while let item = enumerator.nextObject() as? URL {
                if count >= maxCandidates || Task.isCancelled { return false }
                let values = try? item.resourceValues(forKeys: [.isDirectoryKey, .contentModificationDateKey, .fileSizeKey])
                if values?.isDirectory == true {
                    let lower = item.path.lowercased() + "/"
                    let dirName = item.lastPathComponent.lowercased()
                    if excludedFolderNames.contains(dirName)
                        || excludedPathMarkers.contains(where: { lower.contains($0) }) {
                        enumerator.skipDescendants()
                    }
                    continue
                }
                let ext = item.pathExtension.lowercased()
                guard allowed.contains(ext) else { continue }
                let image = ScreenMemoryImageIndex.extensions.contains(ext)
                if image && images >= maxCandidates { complete = false; continue }
                let size = UInt64(values?.fileSize ?? 0)
                guard size > 0, size <= maxFileSizeBytes, !shouldExcludeFile(url: item) else { continue }
                if image {
                    guard size <= ScreenMemoryImageIndex.byteLimit else { continue }
                    images += 1
                } else { count += 1 }
                if try !visit(item, values?.contentModificationDate ?? .distantPast) { return false }
            }
        }
        return complete
    }

    // MARK: - 热点目录监听状态

    let watcherLock = NSLock()
    var fsEventStream: FSEventStreamRef?
    let watcherQueue = DispatchQueue(label: "com.oneboard.screenmemory.fsevents", qos: .utility)
    var pendingWatchPaths: Set<String> = []
    var watchDebounceWork: DispatchWorkItem?

    /// 根据当前 `scopeMode` 启动热点目录 FSEvents 监听，刚保存的文档几秒内自动增量入库。
}
