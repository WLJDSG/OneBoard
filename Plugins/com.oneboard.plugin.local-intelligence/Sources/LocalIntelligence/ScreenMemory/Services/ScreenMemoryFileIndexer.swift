import AppKit
import Combine
import CryptoKit
import Foundation
import NetFS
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
    static let networkRemountURLsDefaultsKey = "screenMemoryFileIndexNetworkRemountURLs"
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
    private static let maxCandidatesPerScan = 100_000
    private static let maxNetworkCandidatesPerScan = 200_000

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
    /// recovery 和 mnemonic 可单独命中；其余敏感词都带连字符或下划线。
    private static let excludedFileNameKeywords = [
        "backup-code", "backup_code", "private-key", "private_key",
        "seed-phrase", "seed_phrase", "secret-key", "secret_key",
    ]
    private static let excludedFileExtensions: Set<String> = [
        "pem", "key", "p12", "pfx", "jks", "keystore", "kdbx", "1pux",
    ]

    /// 是否启用（设置页开关，默认开）。
    static var isEnabled: Bool {
        IntelligenceServices.knowledge && (UserDefaults.standard.object(forKey: enabledDefaultsKey) as? Bool ?? true)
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
            let existing = Set(unique)
            var saved = networkRemountURLs.filter { existing.contains($0.key) }
            for url in newValue {
                let key = url.standardizedFileURL.path
                if let remount = (try? url.resourceValues(forKeys: [.volumeURLForRemountingKey]).volumeURLForRemounting)?.absoluteString,
                   !remount.isEmpty {
                    saved[key] = remount
                }
            }
            UserDefaults.standard.set(saved, forKey: networkRemountURLsDefaultsKey)
        }
    }

    static var networkRemountURLs: [String: String] {
        get { UserDefaults.standard.dictionary(forKey: networkRemountURLsDefaultsKey) as? [String: String] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: networkRemountURLsDefaultsKey) }
    }

    /// 记录当前在线 NAS 目录的 SMB/AFP/NFS 重连地址，便于回到局域网后无感重挂。
    static func captureRemountURL(for url: URL) {
        guard let remount = (try? url.resourceValues(forKeys: [.volumeURLForRemountingKey]).volumeURLForRemounting)?.absoluteString,
              !remount.isEmpty else { return }
        var map = networkRemountURLs
        let key = url.standardizedFileURL.path
        if map[key] != remount {
            map[key] = remount
            networkRemountURLs = map
        }
    }

    private static let remountLock = NSLock()
    private static var lastRemountAttempt: [String: TimeInterval] = [:]

    /// 对离线但已保存重连地址（或可从当前已挂载同源网络卷推断）的 NAS 目录发起静默后台重挂（使用钥匙串凭据，不弹认证框）。
    @discardableResult
    static func attemptRemountOfflineNetworkDirectories() -> Int {
        let offline = networkDirectories.filter { !isNetworkDirectoryOnline($0) }
        guard !offline.isEmpty else { return 0 }
        let remounts = networkRemountURLs
        let baseURLs: [URL] = mountedNetworkVolumes().compactMap { vol in
            guard let remount = (try? vol.resourceValues(forKeys: [.volumeURLForRemountingKey]).volumeURLForRemounting) else { return nil }
            let stripped = remount.deletingLastPathComponent()
            return stripped.host != nil ? stripped : nil
        }
        var seenBases = Set<String>()
        let uniqueBaseURLs = baseURLs.filter { seenBases.insert($0.absoluteString).inserted }
        let now = ProcessInfo.processInfo.systemUptime
        var triggered = 0
        for dir in offline {
            let key = dir.standardizedFileURL.path
            var candidates: [URL] = []
            if let raw = remounts[key], let saved = URL(string: raw) {
                candidates.append(saved)
            } else if dir.path.hasPrefix("/Volumes/"), !dir.lastPathComponent.isEmpty {
                for base in uniqueBaseURLs {
                    candidates.append(base.appendingPathComponent(dir.lastPathComponent))
                }
            }
            guard !candidates.isEmpty else { continue }
            let allowed = remountLock.withLock { () -> Bool in
                if let last = lastRemountAttempt[key], now - last < 60 { return false }
                lastRemountAttempt[key] = now
                return true
            }
            guard allowed else { continue }
            triggered += 1
            DispatchQueue.global(qos: .utility).async {
                let openOptions = NSMutableDictionary(dictionary: [kNAUIOptionKey: kNAUIOptionNoUI])
                for shareURL in candidates {
                    var mountpoints: Unmanaged<CFArray>?
                    _ = NetFSMountURLSync(shareURL as CFURL, nil, nil, nil, openOptions, nil, &mountpoints)
                    mountpoints?.release()
                    if isNetworkDirectoryOnline(dir) {
                        captureRemountURL(for: dir)
                        DispatchQueue.main.async {
                            NotificationCenter.default.post(name: NSWorkspace.didMountNotification, object: nil, userInfo: [NSWorkspace.volumeURLUserInfoKey: dir])
                        }
                        break
                    }
                }
            }
        }
        return triggered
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
            return customDirectories
        }
    }

    /// 存储入口（测试注入临时库，生产用全局单例）。
    private let storeProvider: () -> ScreenMemoryStore

    init(storeProvider: @escaping () -> ScreenMemoryStore = { ScreenMemoryStore.shared }) {
        self.storeProvider = storeProvider
    }

    var store: ScreenMemoryStore { storeProvider() }

    private let scanLock = NSLock()
    private let priorityLock = NSLock()
    private var waitingRequests = 0
    // 只在 scanLock 内读写。手动扫描、范围变更和定时补漏不受空闲整理节流影响。
    private var idleSchedule = IdleSchedule()
    private var networkRootCursor = 0
    private var nextCleanup: (includeCode: Bool, due: TimeInterval)?
    private var imageRetries = FileRetryWindow()
    private var repairedPDFs = FileRetryWindow()
    let scanning = CurrentValueSubject<Bool, Never>(false)

    // MARK: - 扫描

    /// 增量扫描一轮，返回本次新写/更新的文件数。
    @discardableResult
    func scanIncremental(dirs: [URL]? = nil, limit: Int = 32, fullList: Bool = false, idlePass: Bool = false) throws -> Int {
        guard Self.isEnabled else { return 0 }
        // 自动扫描不堆积。显式请求和新加目录串行执行，避免同时解析同一份网络文档。
        let automatic = !fullList && dirs == nil
        if automatic {
            guard scanLock.try() else { return 0 }
        } else {
            priorityLock.withLock { waitingRequests += 1 }
            scanLock.lock()
            priorityLock.withLock { waitingRequests -= 1 }
        }
        defer { scanLock.unlock() }
        guard Self.isEnabled else { return 0 }
        try Task.checkCancellation()
        let shouldYield: (() -> Bool)? = automatic ? { [self] in
            priorityLock.withLock { waitingRequests > 0 }
        } : nil
        let now = ProcessInfo.processInfo.systemUptime
        var localRoots = dirs ?? Self.configuredDirectories
        let hasLocalScope = !localRoots.isEmpty
        if dirs == nil, let archiveDir = WebArchiveService.archiveDirectoryURL {
            let archivePath = archiveDir.standardizedFileURL.path
            if !localRoots.contains(where: { $0.standardizedFileURL.path == archivePath }) {
                localRoots.append(archiveDir)
            }
        }
        let configuredNetwork = dirs == nil ? Self.networkDirectories : []
        let useSpotlight = dirs == nil && Self.scopeMode == .fullHome
        let includeCode = Self.includeCodeFiles
        let scope = IdleSchedule.Scope(local: localRoots, network: configuredNetwork,
                                       spotlight: useSpotlight, includeCode: includeCode)
        let due = dirs == nil ? idleSchedule.due(scope: scope, now: now, idleOnly: automatic && idlePass)
                              : (local: true, network: false)
        guard due.local || due.network else { return 0 }
        scanning.send(true)
        defer { scanning.send(false) }
        let networkRoots = due.network ? configuredNetwork : []
        var local = due.local ? Self.collectCandidates(in: localRoots, preferSpotlight: useSpotlight,
                                                        shouldYield: shouldYield) : CandidateList()
        guard shouldYield?() != true else { return 0 }
        try Task.checkCancellation()
        var indexed = 0
        var imageCount = 0
        // 图片有独立的识别预算，先处理普通文档；重扫未变化的图片不占识别名额。
        let imageLimit = fullList ? 96 : min(24, max(1, limit / 3))
        var imageAttempts = 0
        var imagesPaused = false
        imageRetries.expire(at: now)
        repairedPDFs.expire(at: now)
        var seenContentHashes: Set<String> = []
        let needPDFRescan = !UserDefaults.standard.bool(forKey: Self.pdfRescanV2DefaultsKey)

        // 旧解压器可能只保存了部分页面。只记待修复的帧 ID，离线文件留到下一轮。
        let defaults = UserDefaults.standard
        var repairIDs = Set(defaults.stringArray(forKey: Self.pptxRepairKey) ?? [])
        if dirs == nil && defaults.object(forKey: Self.pptxRepairKey) == nil {
            repairIDs = try store.indexedPresentationIDs()
            defaults.set(Array(repairIDs), forKey: Self.pptxRepairKey)
        }
        // 按需读元数据。两个游标都指向原始数组，给网络目录留出名额后可原地继续。
        func indexBatch(_ batch: [Candidate], cursor: inout BatchCursor, until end: Int, imageEnd: Int) throws {
            func updateDocument(_ file: Candidate, previous: (time: Double, count: Int)?) throws {
                let path = file.path
                guard !Self.isRuntimeLog(path) else { return }
                let ext = file.ext
                let mtime = file.modified.timeIntervalSince1970
                guard mtime > 0 else { return }
                let repairPDF = needPDFRescan && ext == "pdf" && previous?.count == 16
                if !cursor.repairs.contains(path), let previous, abs(previous.time - mtime) < 1 {
                    guard repairPDF, !automatic || !repairedPDFs.shouldWait(path, modified: mtime) else { return }
                }
                let saved = try autoreleasepool { () throws -> Bool in
                    guard let text = Self.extractText(from: file.url), !text.isEmpty else { return false }
                    if text.count >= 200 {
                        let hash = SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
                        if !seenContentHashes.insert(hash).inserted { return false }
                    }
                    let maxChunks = Self.documentExtensions.contains(ext) ? Self.maxDocumentChunksPerFile : Self.maxCodeChunksPerFile
                    let chunks = Self.chunkText(text, maxChunks: maxChunks)
                    guard !chunks.isEmpty, Self.isEnabled else { return false }
                    try Task.checkCancellation()
                    return try store.saveFileChunks(
                        path: path,
                        fileName: file.url.lastPathComponent,
                        modifiedAt: mtime,
                        chunks: chunks,
                        snapshot: .init(modifiedAt: previous?.time)
                    )
                }
                guard saved else { return }
                // 恰好 16 块的 PDF 修复后仍会命中旧版条件，避免在相邻增量批次里反复解析。
                if repairPDF { repairedPDFs.record(path, modified: mtime, now: ProcessInfo.processInfo.systemUptime) }
                if cursor.repairs.contains(path) {
                    repairIDs.remove(ScreenMemoryStore.fileFrameID(path: path))
                    defaults.set(Array(repairIDs), forKey: Self.pptxRepairKey)
                }
                indexed += 1
            }
            while indexed < end, cursor.documents < batch.count {
                try Task.checkCancellation()
                guard Self.isEnabled, shouldYield?() != true else { throw CancellationError() }
                let slice = batch[cursor.documents...].prefix(400)
                let paths = slice.compactMap { $0.isImage ? nil : $0.path }
                if paths.isEmpty { cursor.documents = slice.endIndex; continue }
                let metadata = try store.indexedMetadata(paths: paths)
                var nextCursor = slice.endIndex
                var items: [Candidate] = []
                let remainingBudget = max(0, end - indexed)
                for idx in slice.indices {
                    let file = batch[idx]
                    guard !file.isImage, !Self.isRuntimeLog(file.path), file.modified.timeIntervalSince1970 > 0 else { continue }
                    let path = file.path
                    let ext = file.ext
                    let mtime = file.modified.timeIntervalSince1970
                    let previous = metadata[path]
                    let repairPDF = needPDFRescan && ext == "pdf" && previous?.count == 16
                    if !cursor.repairs.contains(path), let previous, abs(previous.time - mtime) < 1 {
                        guard repairPDF && (!automatic || !repairedPDFs.shouldWait(path, modified: mtime)) else { continue }
                    }
                    if items.count >= remainingBudget {
                        nextCursor = idx
                        break
                    }
                    items.append(file)
                }
                if !items.isEmpty {
                    var extracted = [String?](repeating: nil, count: items.count)
                    extracted.withUnsafeMutableBufferPointer { buffer in
                        DispatchQueue.concurrentPerform(iterations: items.count) { idx in
                            let file = items[idx]
                            buffer[idx] = autoreleasepool { Self.extractText(from: file.url) }
                        }
                    }
                    for (idx, file) in items.enumerated() {
                        if indexed >= end { break }
                        try Task.checkCancellation()
                        guard Self.isEnabled, let text = extracted[idx], !text.isEmpty else { continue }
                        if text.count >= 200 {
                            let hash = SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
                            if !seenContentHashes.insert(hash).inserted { continue }
                        }
                        let mtime = file.modified.timeIntervalSince1970
                        let previous = metadata[file.path]
                        let maxChunks = Self.documentExtensions.contains(file.ext) ? Self.maxDocumentChunksPerFile : Self.maxCodeChunksPerFile
                        let chunks = Self.chunkText(text, maxChunks: maxChunks)
                        guard !chunks.isEmpty else { continue }
                        let saved = try store.saveFileChunks(
                            path: file.path,
                            fileName: file.url.lastPathComponent,
                            modifiedAt: mtime,
                            chunks: chunks,
                            snapshot: .init(modifiedAt: previous?.time)
                        )
                        guard saved else { continue }
                        let repairPDF = needPDFRescan && file.ext == "pdf" && previous?.count == 16
                        if repairPDF { repairedPDFs.record(file.path, modified: mtime, now: ProcessInfo.processInfo.systemUptime) }
                        if cursor.repairs.contains(file.path) {
                            repairIDs.remove(ScreenMemoryStore.fileFrameID(path: file.path))
                            defaults.set(Array(repairIDs), forKey: Self.pptxRepairKey)
                        }
                        indexed += 1
                    }
                }
                cursor.documents = nextCursor
            }
            while imageAttempts < imageEnd, cursor.images < batch.count, !imagesPaused {
                try Task.checkCancellation()
                guard Self.isEnabled, shouldYield?() != true else { throw CancellationError() }
                let slice = batch[cursor.images...].prefix(400)
                let paths = slice.compactMap { $0.isImage ? $0.path : nil }
                if paths.isEmpty { cursor.images = slice.endIndex; continue }
                let metadata = try store.indexedMetadata(paths: paths)
                for file in slice {
                    if imageAttempts >= imageEnd { break }
                    cursor.images += 1
                    guard file.isImage else { continue }
                    try Task.checkCancellation()
                    let path = file.path
                    let time = file.modified.timeIntervalSince1970
                    guard time > 0, !Self.isRuntimeLog(path), metadata[path]?.time != time else { continue }
                    if automatic && imageRetries.shouldWait(path, modified: time) { continue }
                    guard canAnalyzeImages else { imagesPaused = true; break }
                    imageAttempts += 1
                    if try indexImage(file.url, modifiedAt: time, snapshot: .init(modifiedAt: metadata[path]?.time)) {
                        imageCount += 1
                    } else if !Task.isCancelled {
                        imageRetries.record(path, modified: time, now: ProcessInfo.processInfo.systemUptime)
                    }
                }
            }
        }

        // 本机先写入，给 NAS 留一半名额。只有清理或跨根去重需要路径集合。
        let localLimit = networkRoots.isEmpty ? limit : limit / 2
        var cursor = BatchCursor()
        func prioritizeRepairs(_ files: inout [Candidate], cursor: inout BatchCursor) {
            guard !repairIDs.isEmpty else { return }
            cursor.repairs = Set(files.compactMap { file in
                file.ext == "pptx" && repairIDs.contains(ScreenMemoryStore.fileFrameID(path: file.path)) ? file.path : nil
            })
            if !cursor.repairs.isEmpty {
                files = files.filter { cursor.repairs.contains($0.path) } + files.filter { !cursor.repairs.contains($0.path) }
            }
        }
        prioritizeRepairs(&local.files, cursor: &cursor)
        try indexBatch(local.files, cursor: &cursor, until: localLimit, imageEnd: networkRoots.isEmpty ? imageLimit : imageLimit / 2)
        try Task.checkCancellation()
        guard Self.isEnabled, shouldYield?() != true else { return indexed + imageCount }
        Self.attemptRemountOfflineNetworkDirectories()
        let onlineNetworkRoots = networkRoots.filter { Self.isNetworkDirectoryOnline($0) }
        for dir in onlineNetworkRoots { Self.captureRemountURL(for: dir) }
        let offlineNetworkPrefixes = Set(networkRoots.map(\.path)).subtracting(onlineNetworkRoots.map(\.path))
        let localOverlap = onlineNetworkRoots.contains { net in localRoots.contains { root in
            let left = root.standardizedFileURL.path + "/"
            let right = net.standardizedFileURL.path + "/"
            return left.hasPrefix(right) || right.hasPrefix(left)
        } }
        let networkOverlap = onlineNetworkRoots.enumerated().contains { idx, first in
            let left = first.standardizedFileURL.path + "/"
            return onlineNetworkRoots.dropFirst(idx + 1).contains { second in
                let right = second.standardizedFileURL.path + "/"
                return left.hasPrefix(right) || right.hasPrefix(left)
            }
        }
        let overlap = localOverlap || networkOverlap
        var scanNetworkRoots = onlineNetworkRoots
        if !fullList && scanNetworkRoots.count > 1 {
            let start = networkRootCursor % scanNetworkRoots.count
            scanNetworkRoots = Array(scanNetworkRoots[start...]) + Array(scanNetworkRoots[..<start])
            networkRootCursor = (start + 1) % scanNetworkRoots.count
        }
        let trackValidPaths = fullList || overlap
        var validPaths: Set<String> = trackValidPaths ? Set(local.files.map(\.path)) : []
        let localCount = local.files.count
        let localPending = cursor.documents < localCount || cursor.images < localCount
        if !localPending { local.files = [] }
        let beforeNetwork = (images: imageCount, attempts: imageAttempts)
        let localPaused = imagesPaused
        imagesPaused = false
        var batch: [Candidate] = []
        var networkBatchSize = min(256, max(32, limit))
        func flushNetwork() throws {
            guard !batch.isEmpty else { return }
            let beforeDocs = indexed
            let beforeAttempts = imageAttempts
            var next = BatchCursor()
            prioritizeRepairs(&batch, cursor: &next)
            try indexBatch(batch, cursor: &next, until: limit, imageEnd: imageLimit)
            batch.removeAll(keepingCapacity: true)
            if indexed == beforeDocs && imageAttempts == beforeAttempts {
                networkBatchSize = 256
            } else {
                networkBatchSize = min(256, max(32, limit))
            }
        }
        let complete = try Self.enumerateCandidates(in: scanNetworkRoots,
            maxCandidates: Self.maxNetworkCandidatesPerScan, shouldYield: shouldYield, network: true) { file in
            if trackValidPaths {
                guard validPaths.insert(file.path).inserted else { return true }
            }
            if imageAttempts >= imageLimit && file.isImage { return fullList || indexed < limit }
            if indexed < limit {
                batch.append(file)
                if batch.count >= networkBatchSize { try flushNetwork() }
            }
            return fullList || indexed < limit
        }
        guard shouldYield?() != true else { return indexed + imageCount }
        try flushNetwork()
        let networkDocsExhausted = indexed >= limit
        let networkPaused = imagesPaused
        imagesPaused = localPaused
        let networkImages = imageCount - beforeNetwork.images
        let networkAttempts = imageAttempts - beforeNetwork.attempts
        if localPending { try indexBatch(local.files, cursor: &cursor, until: limit, imageEnd: imageLimit) }
        try Task.checkCancellation()
        guard Self.isEnabled, shouldYield?() != true else { return indexed + imageCount }
        if needPDFRescan && fullList {
            UserDefaults.standard.set(true, forKey: Self.pdfRescanV2DefaultsKey)
        }

        // 被候选上限截断的清单不能用来推断文件已经删除。
        if fullList && dirs == nil && hasLocalScope && local.complete && complete && localCount < Self.maxCandidatesPerScan
            && includeCode == Self.includeCodeFiles && networkRoots == Self.networkDirectories
            && onlineNetworkRoots.allSatisfy(Self.isNetworkDirectoryOnline) {
            var preserved = offlineNetworkPrefixes
            if let archivePath = WebArchiveService.archiveDirectoryURL?.standardizedFileURL.path {
                preserved.insert(archivePath)
            }
            try store.pruneFileIndex(validPaths: validPaths, preservingPrefixes: preserved)
        }
        let finished = ProcessInfo.processInfo.systemUptime
        if fullList || nextCleanup?.includeCode != includeCode || finished >= (nextCleanup?.due ?? 0) {
            if (try? store.pruneExcludedFileFrames(includeCodeFiles: Self.includeCodeFiles,
                                                   documentExtensions: Self.documentExtensions)) != nil {
                nextCleanup = (includeCode, finished + 1800)
            }
        }
        if dirs == nil {
            // 网络卷离线或有积压时，不跟着重走已完成的本机目录；反向亦然。
            if due.local {
                let pendingDocs = cursor.documents < localCount
                let pendingImages = cursor.images < localCount && !imagesPaused && imageCount > networkImages
                idleSchedule.local = finished + Self.idleScanDelay(indexed: pendingDocs || pendingImages ? limit : 0, limit: limit,
                    images: imageCount - networkImages, attempts: imageAttempts - networkAttempts, imageLimit: imageLimit,
                    complete: local.complete && !imagesPaused && cursor.images >= localCount)
            }
            if due.network {
                let remainingImages = max(1, imageLimit - beforeNetwork.attempts)
                idleSchedule.network = finished + Self.idleScanDelay(indexed: networkDocsExhausted ? limit : 0, limit: limit,
                    images: networkImages, attempts: networkAttempts, imageLimit: remainingImages,
                    complete: complete && offlineNetworkPrefixes.isEmpty && !networkPaused)
            }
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

    /// 流式分块计算大文件 SHA-256，避免将 24 MB～100 MB 原图整份读入内存。
    private static func streamingFileDigest(url: URL, expectedSize: Int) -> Data? {
        guard let fileHandle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? fileHandle.close() }
        var hasher = SHA256()
        var totalBytes = 0
        while true {
            let chunk: Data? = autoreleasepool {
                try? fileHandle.read(upToCount: 65_536)
            }
            guard let chunk, !chunk.isEmpty else { break }
            totalBytes += chunk.count
            if totalBytes > expectedSize { return nil }
            hasher.update(data: chunk)
        }
        guard totalBytes == expectedSize else { return nil }
        return Data(hasher.finalize())
    }

    /// 扫描、FSEvents 和 Finder 共用单通道，不在内存中排队保留解码图。
    func indexImage(_ file: URL, modifiedAt: TimeInterval, snapshot: ScreenMemoryStore.FileIndexSnapshot? = nil) throws -> Bool {
        guard canAnalyzeImages, imageLock.try() else { return false }
        defer { imageLock.unlock() }
        return try autoreleasepool {
            let path = file.path
            guard !Self.shouldExcludeFile(url: file), !Self.isRuntimeLog(path),
                  let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey]),
                  values.isRegularFile == true, values.isSymbolicLink != true,
                  values.ubiquitousItemDownloadingStatus != .notDownloaded,
                  let size = values.fileSize, size > 0, size <= ScreenMemoryImageIndex.maxFileSizeBytes else { return false }
            let digest: Data
            let existing: String?
            let payload: Data
            if size <= ScreenMemoryImageIndex.byteLimit {
                guard let fileHandle = try? FileHandle(forReadingFrom: file) else { return false }
                defer { try? fileHandle.close() }
                guard let data = try? fileHandle.read(upToCount: size + 1), data.count == size else { return false }
                digest = Data(SHA256.hash(data: data))
                existing = try store.indexedImageText(digest: digest)
                payload = data
            } else {
                guard let fileDigest = Self.streamingFileDigest(url: file, expectedSize: size) else { return false }
                digest = fileDigest
                existing = try store.indexedImageText(digest: digest)
                if existing != nil {
                    payload = Data()
                } else {
                    guard let downsampled = ScreenMemoryImageIndex.downsampledPayload(for: file) else { return false }
                    payload = downsampled
                }
            }
            guard let text = existing ?? (try? ScreenMemoryVisionOCR.analyzer.analyze(payload)), canAnalyzeImages else { return false }
            return try store.saveFileChunks(path: path, fileName: file.lastPathComponent, modifiedAt: modifiedAt,
                                            chunks: [text], imageDigest: digest, snapshot: snapshot)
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

    /// 路径过滤和周期扫描的决策都只依赖本轮快照，不持久化文件清单。
    struct IdleSchedule {
        struct Scope: Equatable {
            let local: [URL]
            let network: [URL]
            let spotlight: Bool
            let includeCode: Bool
        }
        private var scope: Scope?
        var local: TimeInterval = 0
        var network: TimeInterval = 0

        mutating func due(scope: Scope, now: TimeInterval, idleOnly: Bool) -> (local: Bool, network: Bool) {
            if !idleOnly || scope != self.scope {
                self.scope = scope
                local = 0
                network = 0
            }
            return (now >= local, now >= network && !scope.network.isEmpty)
        }
    }

    private struct BatchCursor {
        var documents = 0
        var images = 0
        var repairs = Set<String>()
    }

    /// 记录本轮无需重复处理的文件。文件修改、手动重扫和实时事件无需等待。
    struct FileRetryWindow {
        private var entries: [String: (modified: TimeInterval, until: TimeInterval)] = [:]

        mutating func expire(at now: TimeInterval) {
            entries = entries.filter { $0.value.until > now }
        }

        func shouldWait(_ path: String, modified: TimeInterval) -> Bool {
            entries[path]?.modified == modified
        }

        mutating func record(_ path: String, modified: TimeInterval, now: TimeInterval) {
            if entries.count >= 512, entries[path] == nil,
               let oldest = entries.min(by: { $0.value.until < $1.value.until }) {
                entries.removeValue(forKey: oldest.key)
            }
            entries[path] = (modified, now + 1800)
        }
    }

    static func idleScanDelay(indexed: Int, limit: Int, images: Int, attempts: Int,
                              imageLimit: Int, complete: Bool) -> TimeInterval {
        if indexed >= limit || (attempts >= imageLimit && images > 0) { return 0 }
        if !complete || (attempts > 0 && images == 0) { return 60 }
        return 1800
    }

    /// 自选根和独立路径检查完整祖先链。遍历时只从已核对的直接父目录继承规则。
    struct DirectoryRules {
        private(set) var path: String
        private(set) var excluded = false
        private(set) var skipImages = false
        private(set) var dataFolder = false
        private var resourcesFolder = false

        // 整目录标记按分量查集合，保留原规则中不带前导 / 的后缀匹配。
        private static let folders = excludedFolderNames
            .union(excludedPathMarkers.filter { $0.hasPrefix("/") }.map { String($0.dropFirst().dropLast()) })
            .union(["dist", "out", "target"])
        private static let suffixes = excludedPathMarkers.filter { !$0.hasPrefix("/") }.map { String($0.dropLast()) }

        init(_ path: String) {
            self.path = path
            for part in path.lowercased().split(separator: "/") {
                apply(String(part))
                if excluded { break }
            }
        }

        init(directory path: String, parent: DirectoryRules?) {
            guard let parent, let slash = path.lastIndex(of: "/"), parent.path == path[...slash] else {
                self = DirectoryRules(path + "/")
                return
            }
            self = parent
            self.path = path + "/"
            if !excluded { apply(path[path.index(after: slash)...].lowercased()) }
        }

        private mutating func apply(_ name: String) {
            if Self.folders.contains(name) || Self.suffixes.contains(where: name.hasSuffix)
                || (resourcesFolder && name == "scripts")
                || (dataFolder && name.hasPrefix("document.js")) {
                excluded = true
                return
            }
            if name == ".thumbnails" || name == "thumbnails" || name == "__snapshots__"
                || name.hasSuffix(".xcassets") || name.hasSuffix(".imageset") || name.hasSuffix(".appiconset") {
                skipImages = true
            }
            dataFolder = name == "data"
            resourcesFolder = name == "resources"
        }

        func excludes(name: String, ext: String) -> Bool {
            if excluded || (skipImages && ScreenMemoryImageIndex.extensions.contains(ext)) { return true }
            if name.hasPrefix(".") || excludedFileNames.contains(name) || excludedFileExtensions.contains(ext) { return true }
            if name.contains("recovery") || name.contains("mnemonic") { return true }
            if (name.contains("-") || name.contains("_")) && excludedFileNameKeywords.contains(where: name.contains) { return true }
            if ext == "log" || (dataFolder && name.hasPrefix("document.js")) { return true }
            if name == "package-lock.json" || name == "yarn.lock" || name == "pnpm-lock.yaml" { return true }
            return [".min.js", ".min.css", ".bundle.js", ".chunk.js", ".temp.js", ".map", ".d.ts"].contains(where: name.hasSuffix)
        }
    }

    /// 自动任务跳过轮转日志，保留已存档记录和 Finder 手动导入能力。
    static func isRuntimeLog(_ path: String) -> Bool {
        let lower = path.lowercased()
        return lower.contains("/logs/") || lower.contains("/log/") || lower.hasSuffix(".log.txt")
            || (lower.hasSuffix(".txt") && lower.split(separator: "/").last?.contains(".debug") == true)
    }

    /// 文件监听、Spotlight 和枚举共用相同的目录及文件规则。
    static func shouldExcludeFile(url: URL) -> Bool {
        var rules: DirectoryRules?
        return shouldExcludeFile(url: url, previous: &rules)
    }

    static func shouldExcludeFile(url: URL, previous: inout DirectoryRules?) -> Bool {
        let parent = url.deletingLastPathComponent().path + "/"
        if previous?.path != parent { previous = DirectoryRules(parent) }
        return previous?.excludes(name: url.lastPathComponent.lowercased(), ext: url.pathExtension.lowercased()) ?? true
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

    /// 枚举器 URL 持有预取资源。跨批次只保存路径、时间，真正读文件时才还原 URL。
    struct Candidate {
        let path: String
        let modified: Date
        let ext: String
        var url: URL { URL(fileURLWithPath: path, isDirectory: false) }
        var isImage: Bool { ScreenMemoryImageIndex.extensions.contains(ext) }
    }

    struct CandidateList {
        var files: [Candidate] = []
        var complete = true
    }

    /// 合并目录与 Spotlight 结果，只排序一次。被截断或有读取错误的结果不能用于清理缺失文件。
    static func collectCandidates(in roots: [URL], preferSpotlight: Bool = false,
                                  shouldYield: (() -> Bool)? = nil) -> CandidateList {
        var result = CandidateList()
        var seen = Set<String>()
        let orderedRoots = expandPrioritizedRoots(roots)
        let complete = enumerateCandidates(in: orderedRoots, maxCandidates: maxCandidatesPerScan, shouldYield: shouldYield) { file in
            if seen.insert(file.path).inserted { result.files.append(file) }
            return true
        }
        result.complete = complete
        if preferSpotlight && isEnabled && !Task.isCancelled && shouldYield?() != true {
            appendSpotlight(in: roots, seen: &seen, result: &result)
        }
        result.files.sort { $0.modified > $1.modified }
        return result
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
                    if let url = fm.urls(for: kind, in: .userDomainMask).first, fm.fileExists(atPath: url.path),
                       seen.insert(url.standardizedFileURL.path).inserted {
                        ordered.append(url)
                    }
                }
                // 仍枚举主目录本层，避免漏掉直接保存在这里的图片和文稿。
                if seen.insert(std).inserted { ordered.append(root) }
            } else if seen.insert(std).inserted {
                ordered.append(root)
            }
        }
        return ordered
    }

    /// Spotlight 快速发现：按扩展名在主目录下查近期文档，毫秒级、避免全盘递归。
    private static func appendSpotlight(in roots: [URL], seen: inout Set<String>, result: inout CandidateList) {
        guard FileManager.default.fileExists(atPath: "/usr/bin/mdfind") else { return }
        let allowed = activeSupportedExtensions.subtracting(ScreenMemoryImageIndex.extensions)
        let extExpr = allowed.sorted().map { "kMDItemFSName == '*.\($0)'c" }.joined(separator: " || ")
        var count = 0
        var previous: DirectoryRules?
        for root in roots {
            guard isEnabled, !Task.isCancelled, FileManager.default.fileExists(atPath: root.path) else {
                result.complete = false
                continue
            }
            let search = ProcessRunner.run(
                executablePath: "/usr/bin/mdfind",
                arguments: ["-0", "-onlyin", root.path, extExpr],
                timeout: 12
            )
            guard !search.timedOut, search.exitCode == 0 else {
                result.complete = false
                continue
            }
            // 文件名可带换行；按 NUL 边界流式遍历，避免复制整份输出和拆分数组。
            var lines = search.stdoutData[...]
            while let end = lines.firstIndex(of: 0) {
                if count >= maxCandidatesPerScan || Task.isCancelled || !isEnabled { result.complete = false; return }
                let path = String(decoding: lines[..<end], as: UTF8.self)
                lines = lines[lines.index(after: end)...]
                guard !path.isEmpty, !seen.contains(path) else { continue }
                autoreleasepool {
                    let url = URL(fileURLWithPath: path, isDirectory: false)
                    guard allowed.contains(url.pathExtension.lowercased()), !shouldExcludeFile(url: url, previous: &previous),
                          let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .contentModificationDateKey, .fileSizeKey]),
                          values.isDirectory == false, let size = values.fileSize,
                          size > 0, size <= maxFileSizeBytes else { return }
                    let canonical = url.standardizedFileURL.path
                    guard seen.insert(canonical).inserted else { return }
                    result.files.append(Candidate(path: canonical, modified: values.contentModificationDate ?? .distantPast, ext: url.pathExtension.lowercased()))
                    count += 1
                }
            }
        }
    }

    /// 仅用于后台目录遍历。按当前线程消耗的 CPU 时间计费，网络阻塞本身就能抵扣间隔。
    /// 单次最多让出 80 ms，不为慢解析累积欠账。显式请求在下一批前可接管扫描锁。
    struct ScanBudget {
        let fraction: Double
        private var cpu = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
        private var wall = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)

        init(network: Bool) {
            fraction = network ? 0.05 : 0.18
        }

        func delay(cpuSeconds: Double, elapsed: Double) -> TimeInterval {
            min(0.08, max(0, cpuSeconds / fraction - elapsed))
        }

        mutating func pace() {
            let now = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
            let elapsed = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - wall
            let wait = delay(cpuSeconds: Double(now - cpu) / 1e9, elapsed: Double(elapsed) / 1e9)
            if wait > 0.001 { Thread.sleep(forTimeInterval: wait) }
            cpu = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
            wall = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        }
    }

    private static func enumerateCandidates(in roots: [URL], maxCandidates: Int,
        shouldYield: (() -> Bool)? = nil, network: Bool = false,
        visit: (Candidate) throws -> Bool) rethrows -> Bool {
        var count = 0
        var images = 0
        var complete = true
        let allowed = activeSupportedExtensions
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .contentModificationDateKey, .fileSizeKey]
        var budget = ScanBudget(network: network)
        let batchSize = network && shouldYield != nil ? 16 : 128
        var scannedRoots = Set<String>()
        let roots = roots.map(\.standardizedFileURL)
        let requested = Set(roots.map(\.path))
        for root in roots {
            guard scannedRoots.insert(root.path).inserted else { continue }
            if Task.isCancelled { return false }
            guard FileManager.default.fileExists(atPath: root.path) else { complete = false; continue }
            let enumerator = FileManager.default.enumerator(
                at: root,
                includingPropertiesForKeys: Array(keys),
                options: [.skipsHiddenFiles, .skipsPackageDescendants],
                errorHandler: { _, _ in complete = false; return true }
            )
            guard let enumerator else { complete = false; continue }
            // level 1 的父目录是本次根。跳层、路径别名或超出栈上限时按完整路径判断。
            var previous = DirectoryRules(root.path == "/" ? "/" : root.path + "/")
            var ancestors = [previous]
            var finished = false
            while !finished {
                guard isEnabled, !Task.isCancelled, shouldYield?() != true else { return false }
                // 限制 Foundation 预取的文件属性和临时 URL 生命周期，尤其是长时间运行的 NAS 扫描。
                let keepGoing = try autoreleasepool { () throws -> Bool in
                    for _ in 0..<batchSize {
                        if Task.isCancelled || count >= maxCandidates { return false }
                        guard let item = enumerator.nextObject() as? URL else { finished = true; break }
                        guard let values = try? item.resourceValues(forKeys: keys) else { complete = false; continue }
                        if values.isDirectory == true {
                            let path = item.path
                            let level = enumerator.level
                            if level > 0 && level < ancestors.count {
                                ancestors.removeLast(ancestors.count - level)
                            }
                            let rules = DirectoryRules(directory: path, parent: level == ancestors.count ? ancestors.last : nil)
                            // 嵌套根单独枚举一次，保留明确选择隐藏目录和包内目录的行为。
                            let nested = requested.count > 1 && (requested.contains(path)
                                || (path.hasPrefix("/private/") && requested.contains(item.standardizedFileURL.path)))
                            if rules.excluded || nested { enumerator.skipDescendants() }
                            else {
                                if level == ancestors.count && level < 64 { ancestors.append(rules) }
                                previous = rules
                            }
                            continue
                        }
                        let ext = item.pathExtension.lowercased()
                        guard allowed.contains(ext), let size = values.fileSize, size > 0, size <= maxFileSizeBytes else { continue }
                        let path = item.path
                        guard let slash = path.lastIndex(of: "/") else { continue }
                        let directory = path[...slash]
                        if previous.path != directory {
                            let parent = enumerator.level - 1
                            previous = ancestors.indices.contains(parent) && ancestors[parent].path == directory
                                ? ancestors[parent] : DirectoryRules(String(directory))
                        }
                        guard !previous.excludes(name: item.lastPathComponent.lowercased(), ext: ext) else { continue }
                        if ScreenMemoryImageIndex.extensions.contains(ext) {
                            guard images < maxCandidates else { complete = false; continue }
                            guard size <= ScreenMemoryImageIndex.maxFileSizeBytes else { continue }
                            images += 1
                        } else { count += 1 }
                        if try !visit(Candidate(path: path, modified: values.contentModificationDate ?? .distantPast, ext: ext)) { return false }
                    }
                    return true
                }
                if !keepGoing { return false }
                if shouldYield != nil { budget.pace() }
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
    var watchRecovery = WatchRecovery()

    /// 根据当前 `scopeMode` 启动热点目录 FSEvents 监听，刚保存的文档几秒内自动增量入库。
}
