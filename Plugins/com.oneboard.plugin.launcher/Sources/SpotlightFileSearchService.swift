import AppKit
import Foundation

/// 解析后的本机文件搜索查询。
struct ParsedFileQuery: Equatable, Sendable {
    let isPureFileMode: Bool
    let rawTerms: [String]
    let nameTerms: [String]
    let extensionFilters: [String]
    let shouldSearch: Bool
}

/// 基于 macOS 原生 Spotlight 索引（`NSMetadataQuery`）的本机文件与文件夹搜索服务。
@MainActor
final class SpotlightFileSearchService {
    nonisolated private static let knownExtensions: Set<String> = [
        "pdf", "md", "markdown", "txt", "rtf",
        "doc", "docx", "xls", "xlsx", "ppt", "pptx",
        "pages", "numbers", "key",
        "png", "jpg", "jpeg", "gif", "webp", "svg", "heic", "tiff",
        "mp4", "mov", "mkv", "avi", "mp3", "wav", "aac", "flac", "m4a",
        "zip", "tar", "gz", "7z", "rar", "dmg", "pkg",
        "json", "yaml", "yml", "xml", "csv", "toml", "ini",
        "swift", "py", "ts", "js", "tsx", "jsx", "rs", "go", "html", "css", "sh", "sql",
        "sketch", "fig", "psd", "ai", "xd"
    ]

    nonisolated private static let excludedDirectoryNames: Set<String> = [
        "node_modules", ".git", ".build", "DerivedData", "Pods",
        "target", "__pycache__", "venv", ".venv", ".cache", ".Trash"
    ]

    nonisolated private static let imageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "gif", "webp", "svg", "heic", "tiff"
    ]

    private let queryQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "com.oneboard.launcher.spotlight"
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .userInitiated
        return queue
    }()

    private let iconCache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 300
        cache.totalCostLimit = 12 * 1024 * 1024
        return cache
    }()

    private var activeQuery: NSMetadataQuery?
    private var activeObserver: NSObjectProtocol?
    private var generation: UInt64 = 0

    func cancel() {
        generation &+= 1
        teardownActiveQuery()
    }

    func search(
        parsed: ParsedFileQuery,
        scopes: [URL],
        limit: Int,
        completion: @escaping @MainActor ([SpotlightFileEntry]) -> Void
    ) {
        cancel()
        guard parsed.shouldSearch, !scopes.isEmpty else {
            completion([])
            return
        }

        guard let predicate = Self.buildPredicate(for: parsed) else {
            completion([])
            return
        }

        generation &+= 1
        let currentGeneration = generation

        let query = NSMetadataQuery()
        query.predicate = predicate
        query.searchScopes = scopes
        query.sortDescriptors = [
            NSSortDescriptor(key: NSMetadataItemLastUsedDateKey, ascending: false),
            NSSortDescriptor(key: NSMetadataItemFSContentChangeDateKey, ascending: false)
        ]
        query.operationQueue = queryQueue

        let homePath = FileManager.default.homeDirectoryForCurrentUser.path
        let nameQuery = parsed.nameTerms.joined(separator: " ")
        final class SendableQueryBox: @unchecked Sendable {
            let query: NSMetadataQuery
            init(_ query: NSMetadataQuery) { self.query = query }
        }
        let queryBox = SendableQueryBox(query)

        let observer = NotificationCenter.default.addObserver(
            forName: .NSMetadataQueryDidFinishGathering,
            object: query,
            queue: queryQueue
        ) { [weak self] _ in
            let q = queryBox.query
            q.disableUpdates()
            q.stop()

            let rawCount = min(q.resultCount, 80)
            var candidates: [(entry: SpotlightFileEntry, score: Double)] = []
            candidates.reserveCapacity(min(rawCount, limit))

            let now = Date()
            for index in 0..<rawCount {
                guard let item = q.result(at: index) as? NSMetadataItem,
                      let path = item.value(forAttribute: NSMetadataItemPathKey) as? String else {
                    continue
                }
                let url = URL(fileURLWithPath: path)
                if Self.shouldExclude(url: url, homePath: homePath) {
                    continue
                }

                let contentType = item.value(forAttribute: NSMetadataItemContentTypeKey) as? String
                let isDirectory = contentType == "public.folder" || (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
                let displayName = (item.value(forAttribute: NSMetadataItemDisplayNameKey) as? String)
                    ?? url.lastPathComponent
                let lastUsed = item.value(forAttribute: NSMetadataItemLastUsedDateKey) as? Date
                let modified = item.value(forAttribute: NSMetadataItemFSContentChangeDateKey) as? Date

                let entry = SpotlightFileEntry(
                    url: url,
                    displayName: displayName,
                    relativePath: Self.formatRelativeParentPath(for: url, homePath: homePath),
                    isDirectory: isDirectory,
                    typeBadge: Self.typeBadge(for: url, isDirectory: isDirectory),
                    lastUsedDate: lastUsed,
                    contentModificationDate: modified
                )

                let score = Self.scoreEntry(
                    entry,
                    nameQuery: nameQuery,
                    homePath: homePath,
                    now: now
                )
                candidates.append((entry, score))
            }

            candidates.sort { lhs, rhs in
                if lhs.score != rhs.score { return lhs.score > rhs.score }
                return lhs.entry.displayName.localizedCaseInsensitiveCompare(rhs.entry.displayName) == .orderedAscending
            }
            let topResults = Array(candidates.prefix(limit).map(\.entry))

            Task { @MainActor [weak self] in
                guard let self, self.generation == currentGeneration else { return }
                self.teardownActiveQuery()
                completion(topResults)
            }
        }

        activeQuery = query
        activeObserver = observer
        queryQueue.addOperation {
            queryBox.query.start()
        }
    }

    func icon(for entry: SpotlightFileEntry) -> NSImage {
        let key: String
        if entry.isDirectory {
            key = "dir:\(entry.url.path)"
        } else {
            let ext = entry.url.pathExtension.lowercased()
            key = ext.isEmpty ? "file:\(entry.url.path)" : "ext:\(ext)"
        }
        if let cached = iconCache.object(forKey: key as NSString) {
            return cached
        }
        let image = NSWorkspace.shared.icon(forFile: entry.url.path)
        image.size = NSSize(width: 64, height: 64)
        iconCache.setObject(image, forKey: key as NSString, cost: 64 * 64 * 4)
        return image
    }

    private func teardownActiveQuery() {
        if let observer = activeObserver {
            NotificationCenter.default.removeObserver(observer)
            activeObserver = nil
        }
        if let query = activeQuery {
            activeQuery = nil
            nonisolated(unsafe) let detachedQuery = query
            queryQueue.addOperation {
                if detachedQuery.isStarted {
                    detachedQuery.stop()
                }
            }
        }
    }

    // MARK: - Pure Testable Helpers

    nonisolated static func parseFileQuery(_ rawQuery: String) -> ParsedFileQuery {
        let leadingTrimmed = String(rawQuery.drop(while: { $0.isWhitespace || $0.isNewline }))
        let trimmed = leadingTrimmed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return ParsedFileQuery(isPureFileMode: false, rawTerms: [], nameTerms: [], extensionFilters: [], shouldSearch: false)
        }

        let leadingLower = leadingTrimmed.lowercased()
        let lower = trimmed.lowercased()
        let isPureFileMode: Bool
        let effectiveBody: String
        if leadingLower.hasPrefix("file ") {
            isPureFileMode = true
            effectiveBody = String(leadingTrimmed.dropFirst(5)).trimmingCharacters(in: .whitespacesAndNewlines)
        } else if leadingLower.hasPrefix("f ") {
            isPureFileMode = true
            effectiveBody = String(leadingTrimmed.dropFirst(2)).trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            isPureFileMode = false
            effectiveBody = trimmed
        }

        if isPureFileMode {
            guard !effectiveBody.isEmpty else {
                return ParsedFileQuery(isPureFileMode: true, rawTerms: [], nameTerms: [], extensionFilters: [], shouldSearch: false)
            }
        } else {
            if trimmed.count < 2 {
                return ParsedFileQuery(isPureFileMode: false, rawTerms: [], nameTerms: [], extensionFilters: [], shouldSearch: false)
            }
            if lower.hasPrefix("todo ") || trimmed.hasPrefix("待办 ") || lower.hasPrefix("cb ") || lower == "cb"
                || lower.hasPrefix("ai ") || lower == "ai" || lower.hasPrefix("gw ") || lower == "gw" {
                return ParsedFileQuery(isPureFileMode: false, rawTerms: [], nameTerms: [], extensionFilters: [], shouldSearch: false)
            }
            if !InlineToolEvaluator.evaluate(trimmed).isEmpty {
                return ParsedFileQuery(isPureFileMode: false, rawTerms: [], nameTerms: [], extensionFilters: [], shouldSearch: false)
            }
        }

        let tokens = effectiveBody
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
        guard !tokens.isEmpty else {
            return ParsedFileQuery(isPureFileMode: isPureFileMode, rawTerms: [], nameTerms: [], extensionFilters: [], shouldSearch: false)
        }

        var nameTerms: [String] = []
        var extensionFilters: [String] = []

        for token in tokens {
            let tokenLower = token.lowercased()
            if tokenLower.hasPrefix("."), tokenLower.count >= 2 {
                let ext = String(tokenLower.dropFirst())
                if !ext.isEmpty, !extensionFilters.contains(ext) {
                    extensionFilters.append(ext)
                }
            } else if (tokens.count >= 2 || isPureFileMode), knownExtensions.contains(tokenLower) {
                if !extensionFilters.contains(tokenLower) {
                    extensionFilters.append(tokenLower)
                }
            } else {
                nameTerms.append(token)
            }
        }

        let shouldSearch = !nameTerms.isEmpty || !extensionFilters.isEmpty
        return ParsedFileQuery(
            isPureFileMode: isPureFileMode,
            rawTerms: tokens,
            nameTerms: nameTerms,
            extensionFilters: extensionFilters,
            shouldSearch: shouldSearch
        )
    }

    nonisolated static func resolveSearchScopes(
        mode: FileSearchScopeMode,
        customPaths: [String],
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        fileManager: FileManager = .default
    ) -> [URL] {
        switch mode {
        case .home:
            return [homeDirectory]
        case .commonFolders:
            let candidates = [
                homeDirectory.appendingPathComponent("Desktop", isDirectory: true),
                homeDirectory.appendingPathComponent("Documents", isDirectory: true),
                homeDirectory.appendingPathComponent("Downloads", isDirectory: true),
                homeDirectory.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
            ]
            let existing = candidates.filter { isExistingDirectory($0, fileManager: fileManager) }
            return existing.isEmpty ? [homeDirectory] : existing
        case .custom:
            let resolved = customPaths.compactMap { raw -> URL? in
                let expanded = NSString(string: raw).expandingTildeInPath
                guard !expanded.isEmpty else { return nil }
                let url = URL(fileURLWithPath: expanded, isDirectory: true)
                return isExistingDirectory(url, fileManager: fileManager) ? url : nil
            }
            return resolved.isEmpty ? [homeDirectory] : resolved
        }
    }

    nonisolated static func shouldExclude(
        url: URL,
        homePath: String = FileManager.default.homeDirectoryForCurrentUser.path
    ) -> Bool {
        let path = url.standardizedFileURL.path
        let normalizedHome = URL(fileURLWithPath: homePath).standardizedFileURL.path

        if url.pathExtension.lowercased() == "app" {
            return true
        }

        let libraryRoot = normalizedHome + "/Library"
        let iCloudRoot = normalizedHome + "/Library/Mobile Documents/com~apple~CloudDocs"
        if (path == libraryRoot || path.hasPrefix(libraryRoot + "/"))
            && !(path == iCloudRoot || path.hasPrefix(iCloudRoot + "/")) {
            return true
        }

        let relative: String
        if path.hasPrefix(normalizedHome + "/") {
            relative = String(path.dropFirst(normalizedHome.count + 1))
        } else {
            relative = path
        }

        let components = relative.split(separator: "/", omittingEmptySubsequences: true)
        for segment in components {
            let name = String(segment)
            if name.hasPrefix(".") {
                return true
            }
            if name.lowercased().hasSuffix(".app") {
                return true
            }
            if excludedDirectoryNames.contains(name) {
                return true
            }
        }
        return false
    }

    nonisolated static func formatRelativeParentPath(
        for url: URL,
        homePath: String = FileManager.default.homeDirectoryForCurrentUser.path
    ) -> String {
        let parentPath = url.deletingLastPathComponent().standardizedFileURL.path
        let normalizedHome = URL(fileURLWithPath: homePath).standardizedFileURL.path
        if parentPath == normalizedHome {
            return "~"
        }
        if parentPath.hasPrefix(normalizedHome + "/") {
            return "~/" + String(parentPath.dropFirst(normalizedHome.count + 1))
        }
        return parentPath
    }

    nonisolated static func typeBadge(for url: URL, isDirectory: Bool) -> String {
        if isDirectory {
            return L10n.tr("文件夹")
        }
        let ext = url.pathExtension.lowercased()
        switch ext {
        case "pdf":
            return "PDF"
        case "md", "markdown":
            return "Markdown"
        case "doc", "docx":
            return "Word"
        case "xls", "xlsx":
            return "Excel"
        case "ppt", "pptx":
            return "PPT"
        case "zip", "tar", "gz", "7z", "rar", "dmg":
            return L10n.tr("归档")
        case _ where imageExtensions.contains(ext):
            return ext.uppercased()
        case _ where !ext.isEmpty && ext.count <= 6:
            return ext.uppercased()
        default:
            return L10n.tr("文件")
        }
    }

    nonisolated private static func buildPredicate(for parsed: ParsedFileQuery) -> NSPredicate? {
        var subpredicates: [NSPredicate] = []
        for term in parsed.nameTerms {
            let pattern = "*\(term)*"
            let namePredicate = NSPredicate(
                format: "%K LIKE[cd] %@ OR %K LIKE[cd] %@",
                NSMetadataItemDisplayNameKey, pattern,
                NSMetadataItemFSNameKey, pattern
            )
            subpredicates.append(namePredicate)
        }
        for ext in parsed.extensionFilters {
            let extPredicate = NSPredicate(
                format: "%K LIKE[cd] %@",
                NSMetadataItemFSNameKey, "*.\(ext)"
            )
            subpredicates.append(extPredicate)
        }
        guard !subpredicates.isEmpty else { return nil }
        return subpredicates.count == 1
            ? subpredicates[0]
            : NSCompoundPredicate(andPredicateWithSubpredicates: subpredicates)
    }

    nonisolated private static func scoreEntry(
        _ entry: SpotlightFileEntry,
        nameQuery: String,
        homePath: String,
        now: Date
    ) -> Double {
        let nameScore: Double
        if nameQuery.isEmpty {
            nameScore = 80
        } else {
            let nameIndex = SearchIndexEntry(text: entry.displayName)
            let raw = FuzzyPinyinMatcher.matchScore(query: nameQuery, against: [nameIndex])
            nameScore = raw > 0 ? raw : 60
        }

        let referenceDate = entry.lastUsedDate ?? entry.contentModificationDate
        let recencyBonus: Double
        if let referenceDate {
            let hours = max(0, now.timeIntervalSince(referenceDate) / 3600.0)
            if hours < 24 { recencyBonus = 12 }
            else if hours < 24 * 7 { recencyBonus = 8 }
            else if hours < 24 * 30 { recencyBonus = 4 }
            else { recencyBonus = 0 }
        } else {
            recencyBonus = 0
        }

        let depth = max(0, entry.relativePath.split(separator: "/").count - 1)
        let depthPenalty = min(8.0, Double(depth) * 1.2)
        return nameScore + recencyBonus - depthPenalty
    }

    nonisolated private static func isExistingDirectory(_ url: URL, fileManager: FileManager) -> Bool {
        var isDir: ObjCBool = false
        return fileManager.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
    }
}
