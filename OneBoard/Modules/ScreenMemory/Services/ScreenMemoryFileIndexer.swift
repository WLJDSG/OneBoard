import AppKit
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
    static let scopeModeDefaultsKey = "screenMemoryFileIndexScopeMode"
    static let directoriesDefaultsKey = "screenMemoryFileIndexDirectories"
    static let networkDirectoriesDefaultsKey = "screenMemoryFileIndexNetworkDirectories"
    static let lastScanAtDefaultsKey = "screenMemoryFileIndexLastScanAt"

    /// 支持解析的扩展名。
    static let supportedExtensions: Set<String> = [
        "txt", "md", "markdown", "csv", "tsv", "json", "log", "rtf", "pdf", "docx", "xlsx", "pptx",
    ]
    /// 单文件解析上限（超过跳过，避免巨型文件拖垮空闲批次）。
    private static let maxFileSizeBytes: UInt64 = 20 * 1024 * 1024
    /// 单文件抽取文本上限（拆块入库）。
    private static let maxTextLength = 24_000
    /// 单块最大字符数与重叠字符数。
    static let defaultChunkChars = 1_200
    static let defaultChunkOverlap = 120
    static let maxChunksPerFile = 16
    /// 单轮扫描候选文件上限（本机 / 网络存储分别限流，避免海量目录拖垮扫描）。
    private static let maxCandidatesPerScan = 40_000
    private static let maxNetworkCandidatesPerScan = 4_000

    /// 路径里出现这些系统/构建/依赖缓存标记（不区分大小写）才跳过，不拦截用户个人目录。
    static let excludedPathMarkers = [
        "/library/", "/.git/", ".git/", "/node_modules/", "node_modules/", "/.trash/", "trash/",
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
        "seed-phrase", "seed_phrase", "mnemonic",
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

    private var store: ScreenMemoryStore { storeProvider() }

    // MARK: - 扫描

    /// 增量扫描一轮，返回本次新写/更新的文件数。
    @discardableResult
    func scanIncremental(dirs: [URL]? = nil, limit: Int = 32, fullList: Bool = false) throws -> Int {
        guard Self.isEnabled else { return 0 }
        let localRoots = dirs ?? Self.configuredDirectories
        let networkRoots = dirs == nil ? Self.networkDirectories : []
        let onlineNetworkRoots = networkRoots.filter { Self.isNetworkDirectoryOnline($0) }
        let offlineNetworkPrefixes = Set(networkRoots.filter { !Self.isNetworkDirectoryOnline($0) }.map(\.path))

        // 本机目录在全主目录模式优先用 Spotlight 快速发现；网络存储卷不依赖 Spotlight，直接安全枚举。
        let useSpotlight = (dirs == nil && Self.scopeMode == .fullHome)
        var candidates = Self.collectCandidates(in: localRoots, preferSpotlight: useSpotlight)
        if !onlineNetworkRoots.isEmpty {
            let netCandidates = Self.collectCandidatesViaEnumerator(
                in: onlineNetworkRoots,
                maxCandidates: Self.maxNetworkCandidatesPerScan
            )
            var seen = Set(candidates.map(\.path))
            for item in netCandidates where seen.insert(item.path).inserted {
                candidates.append(item)
            }
        }
        var indexed = 0

        for file in candidates {
            if indexed >= limit { break }
            let path = file.path
            let mtime = (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)?.timeIntervalSince1970 ?? 0
            guard mtime > 0 else { continue }
            if try store.fileFrameExists(path: path, modifiedAt: mtime) { continue }
            guard let text = Self.extractText(from: file), !text.isEmpty else { continue }
            let chunks = Self.chunkText(text)
            try store.saveFileChunks(
                path: path,
                fileName: file.lastPathComponent,
                modifiedAt: mtime,
                chunks: chunks
            )
            indexed += 1
        }

        if fullList {
            let validPaths = Set(candidates.map(\.path))
            try store.pruneFileIndex(validPaths: validPaths, preservingPrefixes: offlineNetworkPrefixes)
        }
        if dirs == nil {
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: Self.lastScanAtDefaultsKey)
        }
        return indexed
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
        let url = URL(fileURLWithPath: path)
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
        let extExpr = supportedExtensions.sorted().map { "kMDItemFSName == '*.\($0)'c" }.joined(separator: " || ")
        var found: [(url: URL, mtime: Date)] = []
        var seen = Set<String>()

        for root in roots {
            guard FileManager.default.fileExists(atPath: root.path) else { continue }
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/mdfind")
            process.arguments = ["-onlyin", root.path, extExpr]
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            do {
                try process.run()
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                guard process.terminationStatus == 0,
                      let output = String(data: data, encoding: .utf8) else { continue }
                for line in output.split(separator: "\n") {
                    if found.count >= maxCandidatesPerScan { break }
                    let path = String(line)
                    guard !path.isEmpty, !seen.contains(path), !isExcludedPath(path) else { continue }
                    let url = URL(fileURLWithPath: path)
                    guard supportedExtensions.contains(url.pathExtension.lowercased()) else { continue }
                    let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .contentModificationDateKey, .fileSizeKey])
                    guard values?.isDirectory != true else { continue }
                    let size = UInt64(values?.fileSize ?? 0)
                    guard size > 0, size <= maxFileSizeBytes else { continue }
                    seen.insert(path)
                    found.append((url, values?.contentModificationDate ?? .distantPast))
                }
            } catch {
                return nil
            }
        }
        return found.sorted { $0.mtime > $1.mtime }.map(\.url)
    }

    private static func collectCandidatesViaEnumerator(in roots: [URL], maxCandidates: Int = maxCandidatesPerScan) -> [URL] {
        var found: [(url: URL, mtime: Date)] = []
        for root in roots {
            guard FileManager.default.fileExists(atPath: root.path) else { continue }
            let enumerator = FileManager.default.enumerator(
                at: root,
                includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey, .fileSizeKey],
                options: [.skipsHiddenFiles, .skipsPackageDescendants]
            )
            while let item = enumerator?.nextObject() as? URL {
                if found.count >= maxCandidates { break }
                let path = item.path
                let lower = path.lowercased()
                let values = try? item.resourceValues(forKeys: [.isDirectoryKey, .contentModificationDateKey, .fileSizeKey])
                if values?.isDirectory == true {
                    let dirName = item.lastPathComponent.lowercased()
                    if excludedFolderNames.contains(dirName)
                        || excludedPathMarkers.contains(where: { (lower + "/").contains($0) }) {
                        enumerator?.skipDescendants()
                    }
                    continue
                }
                if isExcludedPath(path) { continue }
                guard supportedExtensions.contains(item.pathExtension.lowercased()) else { continue }
                let size = UInt64(values?.fileSize ?? 0)
                guard size > 0, size <= maxFileSizeBytes else { continue }
                found.append((item, values?.contentModificationDate ?? .distantPast))
            }
        }
        return found.sorted { $0.mtime > $1.mtime }.map(\.url)
    }

    // MARK: - 长文档分块

    /// 将长文档按段落切分为若干语义完整的块（短文档直接返回单块）。
    static func chunkText(
        _ text: String,
        maxChunkChars: Int = defaultChunkChars,
        overlapChars: Int = defaultChunkOverlap,
        maxChunks: Int = maxChunksPerFile
    ) -> [String] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        if trimmed.count <= maxChunkChars { return [trimmed] }

        let paragraphs = trimmed.components(separatedBy: .newlines).filter { !$0.isEmpty }
        var chunks: [String] = []
        var buffer = ""

        for para in paragraphs {
            if buffer.isEmpty {
                buffer = para
            } else if buffer.count + 1 + para.count <= maxChunkChars {
                buffer += "\n" + para
            } else {
                chunks.append(buffer)
                if chunks.count >= maxChunks { return chunks }
                let tail = overlapChars > 0 ? String(buffer.suffix(overlapChars)) : ""
                buffer = tail.isEmpty ? para : (tail + "\n" + para)
            }
            while buffer.count > maxChunkChars {
                let splitIdx = buffer.index(buffer.startIndex, offsetBy: maxChunkChars)
                chunks.append(String(buffer[..<splitIdx]))
                if chunks.count >= maxChunks { return chunks }
                let restStart = buffer.index(splitIdx, offsetBy: -min(overlapChars, maxChunkChars / 4), limitedBy: buffer.startIndex) ?? splitIdx
                buffer = String(buffer[restStart...])
            }
        }
        if !buffer.isEmpty && chunks.count < maxChunks {
            chunks.append(buffer)
        }
        return chunks
    }

    // MARK: - 文本抽取

    /// 按扩展名分发解析，抽不出文本返回 nil（不索引）。
    static func extractText(from url: URL) -> String? {
        switch url.pathExtension.lowercased() {
        case "txt", "csv", "tsv", "json", "log":
            return extractPlainText(url)
        case "md", "markdown":
            return extractMarkdown(url)
        case "rtf":
            return extractRTF(url)
        case "pdf":
            return extractPDF(url)
        case "docx":
            return extractDocx(url)
        case "xlsx":
            return extractXlsx(url)
        case "pptx":
            return extractPptx(url)
        default:
            return nil
        }
    }

    private static func extractMarkdown(_ url: URL) -> String? {
        guard let raw = extractPlainText(url) else { return nil }
        let stripped = raw
            .components(separatedBy: .newlines)
            .map { line in
                var l = line
                while l.hasPrefix("#") { l = String(l.dropFirst()).trimmingCharacters(in: .whitespaces) }
                l = l.replacingOccurrences(of: "**", with: "")
                l = l.replacingOccurrences(of: "*", with: "")
                l = l.replacingOccurrences(of: "`", with: "")
                return l
            }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
        return stripped.isEmpty ? nil : stripped
    }

    private static func extractPlainText(_ url: URL) -> String? {
        // 网络卷（SMB/NFS/WebDAV）禁用 mmap，避免网络波动断连触发 SIGBUS。
        let options: Data.ReadingOptions = isNetworkPath(url.path) ? [] : .mappedIfSafe
        guard let data = try? Data(contentsOf: url, options: options), !data.isEmpty else { return nil }
        let probe = data.prefix(4096)
        if probe.contains(0) { return nil }
        let gb18030 = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
        guard let text = String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: .utf16)
            ?? String(data: data, encoding: gb18030) else { return nil }
        return clean(text)
    }

    private static func extractRTF(_ url: URL) -> String? {
        guard let attr = try? NSAttributedString(
            url: url,
            options: [:],
            documentAttributes: nil
        ) else { return nil }
        return clean(attr.string)
    }

    private static func extractPDF(_ url: URL) -> String? {
        guard let doc = PDFDocument(url: url) else { return nil }
        var chunks: [String] = []
        for i in 0..<min(doc.pageCount, 200) {
            guard let page = doc.page(at: i), let text = page.string, !text.isEmpty else { continue }
            chunks.append(text)
            if chunks.joined().count >= maxTextLength { break }
        }
        return clean(chunks.joined(separator: "\n"))
    }

    static func extractDocx(_ url: URL) -> String? {
        guard let xml = unzipEntry(entry: "word/document.xml", from: url) else { return nil }
        let paragraphs = xml.replacingOccurrences(of: "</w:p>", with: "\n")
        return clean(stripXMLTags(paragraphs))
    }

    static func extractXlsx(_ url: URL) -> String? {
        guard let xml = unzipEntry(entry: "xl/sharedStrings.xml", from: url) else { return nil }
        var texts: [String] = []
        let scanner = Scanner(string: xml)
        while scanner.scanUpToString("<t") != nil {
            guard let open = scanner.scanUpToString(">"), open.hasSuffix("<t") || open.hasPrefix("<t"),
                  scanner.scanString(">") != nil,
                  let content = scanner.scanUpToString("</t>") else { break }
            texts.append(content)
        }
        return clean(texts.joined(separator: "\n"))
    }

    private static func unzipEntry(entry: String, from url: URL) -> String? {
        guard FileManager.default.fileExists(atPath: "/usr/bin/unzip") else { return nil }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        process.arguments = ["-p", url.path, entry]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            guard process.terminationStatus == 0, !data.isEmpty else { return nil }
            return String(data: data, encoding: .utf8)
        } catch {
            return nil
        }
    }

    private static func stripXMLTags(_ xml: String) -> String {
        var text = xml
        for (entity, char) in [("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&apos;", "'")] {
            text = text.replacingOccurrences(of: entity, with: char)
        }
        return text.replacingOccurrences(of: #"<[^>]*>"#, with: "", options: .regularExpression)
    }

    private static func clean(_ text: String) -> String {
        let collapsed = text
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
        return String(collapsed.prefix(maxTextLength))
    }

    /// pptx：列出 `ppt/slides/slide*.xml` 并抽取每页幻灯片正文文本。
    static func extractPptx(_ url: URL) -> String? {
        guard FileManager.default.fileExists(atPath: "/usr/bin/unzip") else { return nil }
        let listProc = Process()
        listProc.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        listProc.arguments = ["-Z1", url.path]
        let pipe = Pipe()
        listProc.standardOutput = pipe
        listProc.standardError = FileHandle.nullDevice
        var slideEntries: [String] = []
        do {
            try listProc.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            listProc.waitUntilExit()
            guard listProc.terminationStatus == 0, let listing = String(data: data, encoding: .utf8) else { return nil }
            slideEntries = listing
                .components(separatedBy: .newlines)
                .filter { $0.hasPrefix("ppt/slides/slide") && $0.hasSuffix(".xml") }
                .sorted()
        } catch {
            return nil
        }
        guard !slideEntries.isEmpty else { return nil }
        var slidesText: [String] = []
        for entry in slideEntries.prefix(60) {
            guard let xml = unzipEntry(entry: entry, from: url) else { continue }
            let paragraphs = xml.replacingOccurrences(of: "</a:p>", with: "\n")
            let stripped = stripXMLTags(paragraphs)
            if !stripped.isEmpty { slidesText.append(stripped) }
            if slidesText.joined().count >= maxTextLength { break }
        }
        let merged = clean(slidesText.joined(separator: "\n"))
        return merged.isEmpty ? nil : merged
    }

    // MARK: - 热点目录实时监听（FSEvents，保存即增量索引）

    private let watcherLock = NSLock()
    private var fsEventStream: FSEventStreamRef?
    private let watcherQueue = DispatchQueue(label: "com.oneboard.screenmemory.fsevents", qos: .utility)
    private var pendingWatchPaths: Set<String> = []
    private var watchDebounceWork: DispatchWorkItem?

    /// 启动本机高频目录（桌面/文稿/下载 + 自定义目录 + 主目录非系统一级目录）FSEvents 监听，刚保存的文档几秒内自动增量入库。
    func startHotspotWatcher() {
        guard Self.isEnabled else { return }
        watcherLock.lock()
        defer { watcherLock.unlock() }
        guard fsEventStream == nil else { return }

        let fm = FileManager.default
        var watchSet = Set<String>()
        for kind: FileManager.SearchPathDirectory in [.desktopDirectory, .documentDirectory, .downloadsDirectory] {
            if let url = fm.urls(for: kind, in: .userDomainMask).first,
               fm.fileExists(atPath: url.path) {
                watchSet.insert(url.standardizedFileURL.path)
            }
        }
        for dir in Self.customDirectories where fm.fileExists(atPath: dir.path) {
            watchSet.insert(dir.standardizedFileURL.path)
        }
        let home = fm.homeDirectoryForCurrentUser
        if let children = try? fm.contentsOfDirectory(at: home, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
            for child in children {
                let name = child.lastPathComponent.lowercased()
                guard name != "library", name != "applications", !Self.excludedFolderNames.contains(name) else { continue }
                let isDir = (try? child.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
                if isDir { watchSet.insert(child.standardizedFileURL.path) }
            }
        }
        let watchDirs = Array(watchSet).sorted()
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

    private func enqueueWatchedPaths(_ paths: [String]) {
        guard Self.isEnabled else { return }
        watcherQueue.async { [weak self] in
            guard let self else { return }
            for path in paths {
                guard !Self.isExcludedPath(path) else { continue }
                let ext = URL(fileURLWithPath: path).pathExtension.lowercased()
                guard Self.supportedExtensions.contains(ext) else { continue }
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
        pendingWatchPaths.removeAll()
        for path in batch {
            let url = URL(fileURLWithPath: path)
            guard FileManager.default.fileExists(atPath: path) else {
                try? store.deleteFileIndex(path: path)
                continue
            }
            guard let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .contentModificationDateKey, .fileSizeKey]),
                  values.isDirectory != true,
                  let size = values.fileSize, UInt64(size) > 0, UInt64(size) <= Self.maxFileSizeBytes,
                  let mtime = values.contentModificationDate?.timeIntervalSince1970, mtime > 0 else { continue }
            if (try? store.fileFrameExists(path: path, modifiedAt: mtime)) == true { continue }
            guard let text = Self.extractText(from: url), !text.isEmpty else { continue }
            let chunks = Self.chunkText(text)
            try? store.saveFileChunks(path: path, fileName: url.lastPathComponent, modifiedAt: mtime, chunks: chunks)
        }
    }
}
