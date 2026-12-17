import AppKit
import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers
import WebKit

/// 网页归档采集通道。
enum WebArchiveCaptureChannel: String, Sendable {
    case browserDOM
    case urlFetch
    case headlessSPA
    case clipboardURL
}

/// 网页归档 Frontmatter 元数据。
struct WebArchiveFrontmatter: Sendable, Equatable {
    let title: String
    let url: String
    let domain: String
    let archivedAt: String
    let updatedAt: String?
    let images: Int
    let source: String
    let author: String?
    let publishedAt: String?
    let excerpt: String?
    let hasSnapshot: Bool

    init(
        title: String,
        url: String,
        domain: String,
        archivedAt: String,
        updatedAt: String? = nil,
        images: Int,
        source: String = "oneboard-web-archive",
        author: String? = nil,
        publishedAt: String? = nil,
        excerpt: String? = nil,
        hasSnapshot: Bool = false
    ) {
        self.title = title
        self.url = url
        self.domain = domain
        self.archivedAt = archivedAt
        self.updatedAt = updatedAt
        self.images = images
        self.source = source
        self.author = author
        self.publishedAt = publishedAt
        self.excerpt = excerpt
        self.hasSnapshot = hasSnapshot
    }
}

/// 单篇网页归档结果。
struct WebArchiveResult: Sendable, Equatable {
    let title: String
    let url: String
    let domain: String
    let bundleURL: URL
    let indexFileURL: URL
    let snapshotFileURL: URL?
    let wordCount: Int
    let imageCount: Int
    let channel: WebArchiveCaptureChannel
    let isUpdate: Bool

    init(
        title: String,
        url: String,
        domain: String,
        bundleURL: URL,
        indexFileURL: URL,
        snapshotFileURL: URL? = nil,
        wordCount: Int,
        imageCount: Int,
        channel: WebArchiveCaptureChannel,
        isUpdate: Bool
    ) {
        self.title = title
        self.url = url
        self.domain = domain
        self.bundleURL = bundleURL
        self.indexFileURL = indexFileURL
        self.snapshotFileURL = snapshotFileURL
        self.wordCount = wordCount
        self.imageCount = imageCount
        self.channel = channel
        self.isUpdate = isUpdate
    }
}

/// 网页归档错误类型。
enum WebArchiveError: LocalizedError, Equatable {
    case unconfiguredDirectory
    case directoryNotWritable(String)
    case noTargetURL
    case privateWindowRequiresConfirmation(title: String, url: String)
    case fetchFailed(String)
    case extractionFailed(String)
    case timedOut

    var errorDescription: String? {
        switch self {
        case .unconfiguredDirectory:
            return L10n.tr("请先选择网页归档目录")
        case .directoryNotWritable(let path):
            return L10n.format("归档目录不可写：%@", path)
        case .noTargetURL:
            return L10n.tr("未检测到可归档的网页地址")
        case .privateWindowRequiresConfirmation:
            return L10n.tr("当前为隐私或无痕窗口，需确认后归档")
        case .fetchFailed(let reason):
            return L10n.format("抓取网页失败：%@", reason)
        case .extractionFailed(let reason):
            return L10n.format("提取正文失败：%@", reason)
        case .timedOut:
            return L10n.tr("网页归档超时")
        }
    }
}

/// 网页双轨离线归档服务：三级采集、禁网 WKWebView 提取、配图本地化、自包含 HTML 快照与本地知识库入库。
final class WebArchiveService: @unchecked Sendable {
    static let shared = WebArchiveService()

    static let maxBodyBytes = 512_000
    static let maxSnapshotBytes = 4 * 1024 * 1024
    static let maxImagesPerPage = 40
    static let maxSingleImageBytes = 10 * 1024 * 1024
    static let maxImageLongEdge: CGFloat = 1600
    static let imageDownloadTimeout: TimeInterval = 8
    static let maxConcurrentImageDownloads = 4
    static let taskTimeout: TimeInterval = 15

    private static let trackingQueryKeys: Set<String> = [
        "spm", "fbclid", "gclid", "ref", "from"
    ]

    static let isoFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = .current
        return formatter
    }()

    private init() {}

    // MARK: - 目录配置与校验

    static var archiveDirectoryURL: URL? {
        guard let raw = UserDefaults.standard.string(forKey: Constants.UserDefaultsKeys.webArchiveDirectoryPath)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            return nil
        }
        return URL(fileURLWithPath: raw).standardizedFileURL
    }

    static func setArchiveDirectory(_ url: URL) {
        UserDefaults.standard.set(url.standardizedFileURL.path, forKey: Constants.UserDefaultsKeys.webArchiveDirectoryPath)
    }

    static func isArchivedFilePath(_ path: String) -> Bool {
        guard let root = archiveDirectoryURL else { return false }
        let normalizedRoot = root.path.hasSuffix("/") ? root.path : root.path + "/"
        let normalizedPath = URL(fileURLWithPath: path).standardizedFileURL.path
        return normalizedPath.hasPrefix(normalizedRoot)
    }

    static func snapshotFileURL(forIndexFileURL indexFileURL: URL) -> URL? {
        let candidate = indexFileURL.deletingLastPathComponent().appendingPathComponent("snapshot.html")
        return FileManager.default.fileExists(atPath: candidate.path) ? candidate : nil
    }

    static func validateWritableDirectory(_ url: URL) throws {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else {
            throw WebArchiveError.directoryNotWritable(url.path)
        }
        guard fm.isWritableFile(atPath: url.path) else {
            throw WebArchiveError.directoryNotWritable(url.path)
        }
    }

    // MARK: - URL 规范化、哈希与目录命名

    static func normalizeURLString(_ rawURL: String) -> String {
        let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var components = URLComponents(string: trimmed) else { return trimmed }
        if let scheme = components.scheme?.lowercased() {
            components.scheme = scheme
        }
        if let host = components.host?.lowercased() {
            components.host = host
        }
        if let queryItems = components.queryItems {
            let filtered = queryItems.filter { item in
                let lower = item.name.lowercased()
                if lower.hasPrefix("utm_") { return false }
                return !trackingQueryKeys.contains(lower)
            }
            components.queryItems = filtered.isEmpty ? nil : filtered
        }
        if components.fragment?.isEmpty == true {
            components.fragment = nil
        }
        return components.string ?? trimmed
    }

    static func shortURLHash(_ normalizedURL: String) -> String {
        let digest = SHA256.hash(data: Data(normalizedURL.utf8))
        return digest.prefix(3).map { String(format: "%02x", $0) }.joined()
    }

    static func slugify(_ title: String, maxLength: Int = 48) -> String {
        let lower = title.lowercased()
        var result = ""
        var lastWasHyphen = false
        for scalar in lower.unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar), scalar.isASCII {
                result.unicodeScalars.append(scalar)
                lastWasHyphen = false
            } else if !lastWasHyphen && !result.isEmpty {
                result.append("-")
                lastWasHyphen = true
            }
            if result.count >= maxLength { break }
        }
        let trimmed = result.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return trimmed.isEmpty ? "page" : trimmed
    }

    // MARK: - YAML Frontmatter

    static func buildFrontmatter(_ fm: WebArchiveFrontmatter) -> String {
        var lines = [
            "---",
            "title: \"\(escapeYAML(fm.title))\"",
            "url: \"\(escapeYAML(fm.url))\"",
            "domain: \"\(escapeYAML(fm.domain))\"",
            "archived_at: \"\(escapeYAML(fm.archivedAt))\""
        ]
        if let updatedAt = fm.updatedAt, !updatedAt.isEmpty {
            lines.append("updated_at: \"\(escapeYAML(updatedAt))\"")
        }
        if let author = fm.author, !author.isEmpty {
            lines.append("author: \"\(escapeYAML(author))\"")
        }
        if let publishedAt = fm.publishedAt, !publishedAt.isEmpty {
            lines.append("published_at: \"\(escapeYAML(publishedAt))\"")
        }
        if let excerpt = fm.excerpt, !excerpt.isEmpty {
            lines.append("excerpt: \"\(escapeYAML(excerpt))\"")
        }
        lines.append("images: \(fm.images)")
        if fm.hasSnapshot {
            lines.append("snapshot: \"snapshot.html\"")
        }
        lines.append("source: \"\(escapeYAML(fm.source))\"")
        lines.append("---")
        return lines.joined(separator: "\n")
    }

    static func parseFrontmatter(from markdown: String) -> WebArchiveFrontmatter? {
        let normalized = markdown.replacingOccurrences(of: "\r\n", with: "\n")
        guard normalized.hasPrefix("---\n") else { return nil }
        let bodyStart = normalized.index(normalized.startIndex, offsetBy: 4)
        guard let endRange = normalized.range(of: "\n---", range: bodyStart..<normalized.endIndex) else {
            return nil
        }
        let header = String(normalized[bodyStart..<endRange.lowerBound])
        var dict: [String: String] = [:]
        for line in header.split(separator: "\n", omittingEmptySubsequences: true) {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = String(line[..<colon]).trimmingCharacters(in: .whitespaces)
            var value = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            if value.hasPrefix("\"") && value.hasSuffix("\"") && value.count >= 2 {
                value = String(value.dropFirst().dropLast())
                    .replacingOccurrences(of: "\\\"", with: "\"")
                    .replacingOccurrences(of: "\\\\", with: "\\")
            }
            dict[key] = value
        }
        guard let url = dict["url"], !url.isEmpty else { return nil }
        return WebArchiveFrontmatter(
            title: dict["title"] ?? "",
            url: url,
            domain: dict["domain"] ?? (URL(string: url)?.host ?? ""),
            archivedAt: dict["archived_at"] ?? "",
            updatedAt: dict["updated_at"],
            images: Int(dict["images"] ?? "0") ?? 0,
            source: dict["source"] ?? "oneboard-web-archive",
            author: dict["author"],
            publishedAt: dict["published_at"],
            excerpt: dict["excerpt"],
            hasSnapshot: !(dict["snapshot"] ?? "").isEmpty
        )
    }

    static func stripFrontmatter(from markdown: String) -> String {
        let normalized = markdown.replacingOccurrences(of: "\r\n", with: "\n")
        guard normalized.hasPrefix("---\n") else { return normalized }
        let bodyStart = normalized.index(normalized.startIndex, offsetBy: 4)
        guard let endRange = normalized.range(of: "\n---", range: bodyStart..<normalized.endIndex) else {
            return normalized
        }
        let afterFence = normalized[endRange.upperBound...]
        return String(afterFence).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func escapeYAML(_ text: String) -> String {
        text
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: " ")
    }

    // MARK: - 主归档入口

    func archiveCurrentOrURL(
        explicitURL: String? = nil,
        explicitTitle: String? = nil,
        directoryOverride: URL? = nil,
        allowPrivateWindow: Bool = false,
        indexToKnowledgeBase: Bool = true
    ) async throws -> WebArchiveResult {
        guard let rootDir = directoryOverride ?? Self.archiveDirectoryURL else {
            throw WebArchiveError.unconfiguredDirectory
        }
        try Self.validateWritableDirectory(rootDir)

        let captured = try await captureTarget(
            explicitURL: explicitURL,
            explicitTitle: explicitTitle,
            allowPrivateWindow: allowPrivateWindow
        )

        return try await archiveHTML(
            captured.html,
            urlString: captured.url,
            fallbackTitle: captured.title,
            channel: captured.channel,
            rootDirectory: rootDir,
            indexToKnowledgeBase: indexToKnowledgeBase
        )
    }

    /// 对给定 HTML 与 URL 执行去噪、配图本地化、双轨落盘（`index.md` + `snapshot.html`）并入库。
    func archiveHTML(
        _ html: String,
        urlString: String,
        fallbackTitle: String = "",
        channel: WebArchiveCaptureChannel = .urlFetch,
        rootDirectory: URL,
        indexToKnowledgeBase: Bool = true
    ) async throws -> WebArchiveResult {
        try Self.validateWritableDirectory(rootDirectory)
        let normalizedURL = Self.normalizeURLString(urlString)
        guard let parsedURL = URL(string: normalizedURL), let host = parsedURL.host, !host.isEmpty else {
            throw WebArchiveError.noTargetURL
        }

        let extracted = try await Self.extractMarkdownInSandboxedWebView(html: html, baseURL: parsedURL)
        let finalTitle = extracted.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? (fallbackTitle.isEmpty ? host : fallbackTitle)
            : extracted.title.trimmingCharacters(in: .whitespacesAndNewlines)

        var markdownBody = extracted.markdown
        if markdownBody.utf8.count > Self.maxBodyBytes {
            markdownBody = Self.truncateUTF8(markdownBody, maxBytes: Self.maxBodyBytes)
        }

        let hash6 = Self.shortURLHash(normalizedURL)
        let existingBundle = Self.findExistingBundle(hash6: hash6, normalizedURL: normalizedURL, in: rootDirectory)
        let now = Date()
        let nowISO = Self.isoFormatter.string(from: now)

        let bundleURL: URL
        let archivedAt: String
        let updatedAt: String?
        let isUpdate: Bool

        if let existing = existingBundle {
            bundleURL = existing.bundleURL
            archivedAt = existing.archivedAt.isEmpty ? nowISO : existing.archivedAt
            updatedAt = nowISO
            isUpdate = true
        } else {
            let monthDir = rootDirectory.appendingPathComponent(Self.monthFolderName(for: now), isDirectory: true)
            let dayPrefix = Self.dayStamp(for: now)
            let slug = Self.slugify(finalTitle)
            bundleURL = monthDir.appendingPathComponent("\(dayPrefix)-\(slug)-\(hash6)", isDirectory: true)
            archivedAt = nowISO
            updatedAt = nil
            isUpdate = false
        }

        let assetsDir = bundleURL.appendingPathComponent("assets", isDirectory: true)
        let fm = FileManager.default
        if isUpdate && fm.fileExists(atPath: assetsDir.path) {
            try? fm.removeItem(at: assetsDir)
        }
        try fm.createDirectory(at: bundleURL, withIntermediateDirectories: true)

        let imageResult = await Self.localizeImages(
            extracted.images,
            pageURL: parsedURL,
            assetsDir: assetsDir,
            markdown: markdownBody
        )
        markdownBody = imageResult.markdown

        // 轨二：生成离线自包含原始快照 snapshot.html（复用已下载的本地 assets/，不重复占空间）
        var snapshotURL: URL?
        let snapshotHTML = Self.buildOfflineSnapshotHTML(
            rawHTML: html,
            pageURL: parsedURL,
            title: finalTitle,
            localizedImageMap: imageResult.urlMap
        )
        if !snapshotHTML.isEmpty {
            let candidateSnapshotURL = bundleURL.appendingPathComponent("snapshot.html")
            do {
                try snapshotHTML.write(to: candidateSnapshotURL, atomically: true, encoding: .utf8)
                snapshotURL = candidateSnapshotURL
            } catch {
                AppLogger.shared.info("[WebArchive] 写入离线快照 snapshot.html 失败: \(error.localizedDescription)")
            }
        }

        // 轨一：写入去噪干净 Markdown（供知识库 FTS5/向量检索 + 纯净阅读）
        let frontmatter = WebArchiveFrontmatter(
            title: finalTitle,
            url: normalizedURL,
            domain: host,
            archivedAt: archivedAt,
            updatedAt: updatedAt,
            images: imageResult.savedCount,
            author: extracted.author.isEmpty ? nil : extracted.author,
            publishedAt: extracted.publishedAt.isEmpty ? nil : extracted.publishedAt,
            excerpt: extracted.excerpt.isEmpty ? nil : extracted.excerpt,
            hasSnapshot: snapshotURL != nil
        )
        let normalizedBody = markdownBody.trimmingCharacters(in: .whitespacesAndNewlines)
        let titleHeading = "# \(finalTitle)"
        let bodyWithTitle: String
        if normalizedBody == titleHeading || normalizedBody.hasPrefix(titleHeading + "\n") {
            bodyWithTitle = normalizedBody
        } else {
            bodyWithTitle = titleHeading + "\n\n" + normalizedBody
        }
        let fullMarkdown = Self.buildFrontmatter(frontmatter) + "\n\n" + bodyWithTitle + "\n"
        let indexFileURL = bundleURL.appendingPathComponent("index.md")
        try fullMarkdown.write(to: indexFileURL, atomically: true, encoding: .utf8)

        if indexToKnowledgeBase {
            do {
                _ = try ScreenMemoryFileIndexer.shared.indexSingleFile(indexFileURL)
            } catch {
                AppLogger.shared.error("[WebArchive] 网页归档写入知识库索引失败: \(error.localizedDescription)")
            }
        }

        let wordCount = extracted.textLength
        AppLogger.shared.info("[WebArchive] 网页双轨归档完成: \(finalTitle) (\(wordCount) 字, \(imageResult.savedCount) 图, snapshot=\(snapshotURL != nil), channel=\(channel.rawValue))")

        return WebArchiveResult(
            title: finalTitle,
            url: normalizedURL,
            domain: host,
            bundleURL: bundleURL,
            indexFileURL: indexFileURL,
            snapshotFileURL: snapshotURL,
            wordCount: wordCount,
            imageCount: imageResult.savedCount,
            channel: channel,
            isUpdate: isUpdate
        )
    }

    func undoArchive(_ result: WebArchiveResult) throws {
        if FileManager.default.fileExists(atPath: result.bundleURL.path) {
            try FileManager.default.removeItem(at: result.bundleURL)
        }
        try ScreenMemoryStore.shared.deleteFileIndex(path: result.indexFileURL.standardizedFileURL.path)
        AppLogger.shared.info("[WebArchive] 已撤销网页归档: \(result.title)")
    }
}
