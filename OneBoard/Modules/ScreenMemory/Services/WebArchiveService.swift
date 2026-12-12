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

    init(
        title: String,
        url: String,
        domain: String,
        archivedAt: String,
        updatedAt: String? = nil,
        images: Int,
        source: String = "oneboard-web-archive"
    ) {
        self.title = title
        self.url = url
        self.domain = domain
        self.archivedAt = archivedAt
        self.updatedAt = updatedAt
        self.images = images
        self.source = source
    }
}

/// 单篇网页归档结果。
struct WebArchiveResult: Sendable, Equatable {
    let title: String
    let url: String
    let domain: String
    let bundleURL: URL
    let indexFileURL: URL
    let wordCount: Int
    let imageCount: Int
    let channel: WebArchiveCaptureChannel
    let isUpdate: Bool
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

/// 网页去噪离线归档服务：三级采集、禁网 WKWebView 提取、配图本地化与本地知识库入库。
final class WebArchiveService: @unchecked Sendable {
    static let shared = WebArchiveService()

    static let maxBodyBytes = 512_000
    static let maxImagesPerPage = 40
    static let maxSingleImageBytes = 10 * 1024 * 1024
    static let maxImageLongEdge: CGFloat = 1600
    static let imageDownloadTimeout: TimeInterval = 8
    static let maxConcurrentImageDownloads = 4
    static let taskTimeout: TimeInterval = 15

    private static let trackingQueryKeys: Set<String> = [
        "spm", "fbclid", "gclid", "ref", "from"
    ]

    private static let isoFormatter: ISO8601DateFormatter = {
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
        lines.append("images: \(fm.images)")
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
            source: dict["source"] ?? "oneboard-web-archive"
        )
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

    /// 对给定 HTML 与 URL 执行去噪、配图本地化、落盘并入库（供主流程与测试复用）。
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

        let frontmatter = WebArchiveFrontmatter(
            title: finalTitle,
            url: normalizedURL,
            domain: host,
            archivedAt: archivedAt,
            updatedAt: updatedAt,
            images: imageResult.savedCount
        )
        let fullMarkdown = Self.buildFrontmatter(frontmatter) + "\n\n# \(finalTitle)\n\n" + markdownBody + "\n"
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
        AppLogger.shared.info("[WebArchive] 网页归档完成: \(finalTitle) (\(wordCount) 字, \(imageResult.savedCount) 图, channel=\(channel.rawValue))")

        return WebArchiveResult(
            title: finalTitle,
            url: normalizedURL,
            domain: host,
            bundleURL: bundleURL,
            indexFileURL: indexFileURL,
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

    // MARK: - 三级网页采集

    private struct CapturedPage: Sendable {
        let url: String
        let title: String
        let html: String
        let channel: WebArchiveCaptureChannel
    }

    private func captureTarget(
        explicitURL: String?,
        explicitTitle: String?,
        allowPrivateWindow: Bool
    ) async throws -> CapturedPage {
        if let explicitURL, !explicitURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return try await fetchViaChannelB(
                urlString: explicitURL,
                fallbackTitle: explicitTitle ?? "",
                channel: .urlFetch
            )
        }

        let frontmostApp = await MainActor.run { NSWorkspace.shared.frontmostApplication }
        if let bundleID = frontmostApp?.bundleIdentifier,
           let browser = SupportedBrowser.allCases.first(where: { $0.bundleIdentifier == bundleID }) {
            let meta = await fetchActiveBrowserMetadata(browser: browser)
            if let meta {
                let isPrivate = meta.isPrivate || ScreenMemoryCaptureScheduler.shouldSkipCapture(
                    bundleID: bundleID,
                    windowTitle: meta.title,
                    isSecureInput: false
                )
                if isPrivate && !allowPrivateWindow {
                    throw WebArchiveError.privateWindowRequiresConfirmation(title: meta.title, url: meta.url)
                }
                if let domHTML = meta.html, !domHTML.isEmpty {
                    return CapturedPage(
                        url: meta.url,
                        title: meta.title,
                        html: domHTML,
                        channel: .browserDOM
                    )
                }
                if !meta.url.isEmpty {
                    return try await fetchViaChannelB(
                        urlString: meta.url,
                        fallbackTitle: meta.title,
                        channel: .urlFetch
                    )
                }
            }
        }

        // 通道 C：剪贴板 URL 兜底
        let clipboardText = await MainActor.run {
            NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let clipboardText,
           let parsed = URL(string: clipboardText),
           let scheme = parsed.scheme?.lowercased(),
           scheme == "http" || scheme == "https" {
            return try await fetchViaChannelB(
                urlString: clipboardText,
                fallbackTitle: "",
                channel: .clipboardURL
            )
        }

        throw WebArchiveError.noTargetURL
    }

    private struct BrowserActiveMetadata: Sendable {
        let url: String
        let title: String
        let html: String?
        let isPrivate: Bool
    }

    private func fetchActiveBrowserMetadata(browser: SupportedBrowser) async -> BrowserActiveMetadata? {
        let script: String
        let sep = "<<<ONEBOARD_SEP>>>"
        let js = "document.documentElement ? document.documentElement.outerHTML : ''"

        switch browser {
        case .safari:
            script = """
            tell application id "\(browser.bundleIdentifier)"
                if (count of windows) is 0 then return ""
                set w to front window
                set t to current tab of w
                set u to URL of t
                set ttl to name of t
                set htmlStr to ""
                try
                    set htmlStr to do JavaScript "\(js)" in t
                end try
                return u & "\(sep)" & ttl & "\(sep)" & "0" & "\(sep)" & htmlStr
            end tell
            """
        case .chrome, .edge, .brave, .vivaldi:
            script = """
            tell application id "\(browser.bundleIdentifier)"
                if (count of windows) is 0 then return ""
                set w to front window
                set t to active tab of w
                set u to URL of t
                set ttl to title of t
                set priv to "0"
                try
                    if mode of w is "incognito" then set priv to "1"
                end try
                set htmlStr to ""
                try
                    set htmlStr to execute t javascript "\(js)"
                end try
                return u & "\(sep)" & ttl & "\(sep)" & priv & "\(sep)" & htmlStr
            end tell
            """
        case .arc:
            script = """
            tell application id "\(browser.bundleIdentifier)"
                if (count of windows) is 0 then return ""
                set w to front window
                set t to active tab of w
                set u to URL of t
                set ttl to title of t
                set priv to "0"
                try
                    if incognito of w then set priv to "1"
                end try
                set htmlStr to ""
                try
                    set htmlStr to execute t javascript "\(js)"
                end try
                return u & "\(sep)" & ttl & "\(sep)" & priv & "\(sep)" & htmlStr
            end tell
            """
        }

        let result = await Task.detached(priority: .userInitiated) {
            ProcessRunner.run(
                executablePath: "/usr/bin/osascript",
                arguments: ["-e", script],
                timeout: 6
            )
        }.value
        guard result.exitCode == 0 else { return nil }
        let raw = result.stdoutString
        let parts = raw.components(separatedBy: sep)
        guard parts.count >= 3 else { return nil }
        let url = parts[0].trimmingCharacters(in: .whitespacesAndNewlines)
        let title = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
        let isPrivate = parts[2].trimmingCharacters(in: .whitespacesAndNewlines) == "1"
        let html = parts.count >= 4 ? parts[3...].joined(separator: sep) : nil
        guard !url.isEmpty else { return nil }
        return BrowserActiveMetadata(url: url, title: title, html: html, isPrivate: isPrivate)
    }

    private func fetchViaChannelB(
        urlString: String,
        fallbackTitle: String,
        channel: WebArchiveCaptureChannel
    ) async throws -> CapturedPage {
        guard let url = URL(string: urlString),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            throw WebArchiveError.noTargetURL
        }

        var request = URLRequest(url: url, timeoutInterval: 10)
        request.setValue(Self.desktopUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8", forHTTPHeaderField: "Accept")

        let htmlFromSession: String?
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            if let http = response as? HTTPURLResponse, !(200...399).contains(http.statusCode) {
                htmlFromSession = nil
            } else {
                htmlFromSession = Self.decodeHTML(data: data, response: response)
            }
        } catch {
            htmlFromSession = nil
        }

        if let html = htmlFromSession, !html.isEmpty {
            let probe = try? await Self.extractMarkdownInSandboxedWebView(html: html, baseURL: url)
            if let probe, probe.textLength >= 120 {
                return CapturedPage(
                    url: urlString,
                    title: probe.title.isEmpty ? fallbackTitle : probe.title,
                    html: html,
                    channel: channel
                )
            }
        }

        // SPA 渲染兜底（离屏非持久化 WKWebView，2s 稳定超时）
        if let spaHTML = try await Self.renderPageInOffscreenWebView(url: url) {
            return CapturedPage(
                url: urlString,
                title: fallbackTitle,
                html: spaHTML,
                channel: .headlessSPA
            )
        }

        if let html = htmlFromSession, !html.isEmpty {
            return CapturedPage(url: urlString, title: fallbackTitle, html: html, channel: channel)
        }
        throw WebArchiveError.fetchFailed(urlString)
    }

    // MARK: - 离屏 WKWebView 提取与 SPA 渲染

    private struct ExtractedImageToken: Sendable {
        let placeholder: String
        let url: String
    }

    private struct ExtractedContent: Sendable {
        let title: String
        let markdown: String
        let textLength: Int
        let images: [ExtractedImageToken]
    }

    @MainActor
    private final class OffscreenNavigationDelegate: NSObject, WKNavigationDelegate {
        private var continuation: CheckedContinuation<Void, Error>?
        private var finished = false

        func waitForFinish(timeout: TimeInterval) async throws {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
                if self.finished {
                    cont.resume()
                    return
                }
                self.continuation = cont
                Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .seconds(timeout))
                    guard let self, let pending = self.continuation else { return }
                    self.continuation = nil
                    pending.resume(throwing: WebArchiveError.timedOut)
                }
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            finished = true
            if let pending = continuation {
                continuation = nil
                pending.resume()
            }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            finished = true
            if let pending = continuation {
                continuation = nil
                pending.resume(throwing: error)
            }
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            finished = true
            if let pending = continuation {
                continuation = nil
                pending.resume(throwing: error)
            }
        }
    }

    @MainActor
    private static func compileBlockAllRuleList() async -> WKContentRuleList? {
        let rules = """
        [
          {
            "trigger": { "url-filter": "^https?://" },
            "action": { "type": "block" }
          }
        ]
        """
        return await withCheckedContinuation { cont in
            WKContentRuleListStore.default().compileContentRuleList(
                forIdentifier: "oneboard-web-archive-block-external",
                encodedContentRuleList: rules
            ) { list, _ in
                cont.resume(returning: list)
            }
        }
    }

    @MainActor
    private static func extractMarkdownInSandboxedWebView(html: String, baseURL: URL) async throws -> ExtractedContent {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.mediaTypesRequiringUserActionForPlayback = .all
        if let blockList = await compileBlockAllRuleList() {
            config.userContentController.add(blockList)
        }

        var webView: WKWebView? = WKWebView(frame: NSRect(x: 0, y: 0, width: 1024, height: 768), configuration: config)
        let delegate = OffscreenNavigationDelegate()
        webView?.navigationDelegate = delegate
        defer {
            webView?.stopLoading()
            webView?.navigationDelegate = nil
            webView = nil
        }

        _ = webView?.loadHTMLString(html, baseURL: baseURL)
        try await delegate.waitForFinish(timeout: 5)

        guard let activeWebView = webView else {
            throw WebArchiveError.extractionFailed("WebView 已释放")
        }
        let rawResult = try await activeWebView.evaluateJavaScript(Self.extractionScript)
        guard let dict = rawResult as? [String: Any] else {
            throw WebArchiveError.extractionFailed("脚本未返回结构化结果")
        }

        let title = (dict["title"] as? String) ?? ""
        let markdown = (dict["markdown"] as? String) ?? ""
        let textLength = (dict["textLength"] as? Int) ?? markdown.count
        let rawImages = (dict["images"] as? [[String: Any]]) ?? []
        let images = rawImages.compactMap { item -> ExtractedImageToken? in
            guard let placeholder = item["placeholder"] as? String,
                  let url = item["url"] as? String,
                  !url.isEmpty else {
                return nil
            }
            return ExtractedImageToken(placeholder: placeholder, url: url)
        }

        return ExtractedContent(
            title: title,
            markdown: markdown,
            textLength: textLength,
            images: images
        )
    }

    @MainActor
    private static func renderPageInOffscreenWebView(url: URL) async throws -> String? {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.mediaTypesRequiringUserActionForPlayback = .all

        var webView: WKWebView? = WKWebView(frame: NSRect(x: 0, y: 0, width: 1280, height: 800), configuration: config)
        let delegate = OffscreenNavigationDelegate()
        webView?.navigationDelegate = delegate
        defer {
            webView?.stopLoading()
            webView?.navigationDelegate = nil
            webView = nil
        }

        var request = URLRequest(url: url, timeoutInterval: 8)
        request.setValue(Self.desktopUserAgent, forHTTPHeaderField: "User-Agent")
        _ = webView?.load(request)
        try await delegate.waitForFinish(timeout: 6)
        try? await Task.sleep(for: .seconds(2))

        guard let activeWebView = webView else { return nil }
        return try await activeWebView.evaluateJavaScript("document.documentElement ? document.documentElement.outerHTML : ''") as? String
    }

    // MARK: - 配图离线本地化

    private static func localizeImages(
        _ tokens: [ExtractedImageToken],
        pageURL: URL,
        assetsDir: URL,
        markdown: String
    ) async -> (markdown: String, savedCount: Int) {
        guard !tokens.isEmpty else { return (markdown, 0) }
        let limited = Array(tokens.prefix(maxImagesPerPage))

        struct DownloadOutcome: Sendable {
            let placeholder: String
            let originalURL: String
            let relativePath: String?
        }

        var outcomes: [DownloadOutcome] = []
        let fm = FileManager.default
        try? fm.createDirectory(at: assetsDir, withIntermediateDirectories: true)

        var nextIndex = 0
        await withTaskGroup(of: (Int, Data?, String?).self) { group in
            func enqueue(_ idx: Int) {
                let token = limited[idx]
                group.addTask {
                    let result = await downloadImageData(urlString: token.url, referer: pageURL)
                    return (idx, result.data, result.mime)
                }
            }

            let initialCount = min(maxConcurrentImageDownloads, limited.count)
            while nextIndex < initialCount {
                enqueue(nextIndex)
                nextIndex += 1
            }

            var resultsByIndex: [Int: (Data?, String?)] = [:]
            for await (idx, data, mime) in group {
                resultsByIndex[idx] = (data, mime)
                if nextIndex < limited.count {
                    enqueue(nextIndex)
                    nextIndex += 1
                }
            }

            var fileCounter = 1
            for idx in 0..<limited.count {
                let token = limited[idx]
                guard let (data, _) = resultsByIndex[idx], let data else {
                    outcomes.append(DownloadOutcome(placeholder: token.placeholder, originalURL: token.url, relativePath: nil))
                    continue
                }
                if let processed = resizeAndCompressImage(data: data, maxLongEdge: maxImageLongEdge) {
                    let fileName = String(format: "%02d.%@", fileCounter, processed.ext)
                    let fileURL = assetsDir.appendingPathComponent(fileName)
                    do {
                        try processed.data.write(to: fileURL, options: .atomic)
                        fileCounter += 1
                        outcomes.append(DownloadOutcome(
                            placeholder: token.placeholder,
                            originalURL: token.url,
                            relativePath: "./assets/\(fileName)"
                        ))
                        continue
                    } catch {
                        AppLogger.shared.info("[WebArchive] 保存离线配图失败: \(error.localizedDescription)")
                    }
                }
                outcomes.append(DownloadOutcome(placeholder: token.placeholder, originalURL: token.url, relativePath: nil))
            }
        }

        var updatedMarkdown = markdown
        var savedCount = 0
        for outcome in outcomes {
            if let rel = outcome.relativePath {
                updatedMarkdown = updatedMarkdown.replacingOccurrences(of: outcome.placeholder, with: rel)
                savedCount += 1
            } else {
                updatedMarkdown = updatedMarkdown.replacingOccurrences(of: outcome.placeholder, with: outcome.originalURL)
            }
        }
        if savedCount == 0 {
            try? fm.removeItem(at: assetsDir)
        }
        return (updatedMarkdown, savedCount)
    }

    private static func downloadImageData(urlString: String, referer: URL) async -> (data: Data?, mime: String?) {
        guard let url = URL(string: urlString),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            return (nil, nil)
        }
        var request = URLRequest(url: url, timeoutInterval: imageDownloadTimeout)
        request.setValue(referer.absoluteString, forHTTPHeaderField: "Referer")
        request.setValue(desktopUserAgent, forHTTPHeaderField: "User-Agent")

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                return (nil, nil)
            }
            guard !data.isEmpty, data.count <= maxSingleImageBytes else {
                return (nil, nil)
            }
            return (data, response.mimeType)
        } catch {
            AppLogger.shared.info("[WebArchive] 下载网页配图失败 (\(urlString)): \(error.localizedDescription)")
            return (nil, nil)
        }
    }

    private static func resizeAndCompressImage(data: Data, maxLongEdge: CGFloat) -> (data: Data, ext: String)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return nil
        }

        let width = cgImage.width
        let height = cgImage.height
        // 过滤 1x1 追踪像素与极小装饰图标
        if width < 32 || height < 32 {
            return nil
        }

        let hasAlpha: Bool = {
            switch cgImage.alphaInfo {
            case .first, .last, .premultipliedFirst, .premultipliedLast:
                return true
            default:
                return false
            }
        }()

        let longEdge = max(width, height)
        let targetImage: CGImage
        if CGFloat(longEdge) > maxLongEdge {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: Int(maxLongEdge),
                kCGImageSourceCreateThumbnailWithTransform: true
            ]
            targetImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) ?? cgImage
        } else {
            targetImage = cgImage
        }

        let outData = NSMutableData()
        let utType: UTType = hasAlpha ? .png : .jpeg
        guard let dest = CGImageDestinationCreateWithData(outData, utType.identifier as CFString, 1, nil) else {
            return nil
        }
        let destProps: [CFString: Any] = hasAlpha ? [:] : [kCGImageDestinationLossyCompressionQuality: 0.8]
        CGImageDestinationAddImage(dest, targetImage, destProps as CFDictionary)
        guard CGImageDestinationFinalize(dest) else {
            return nil
        }
        return (outData as Data, hasAlpha ? "png" : "jpg")
    }

    // MARK: - 辅助工具

    private static let desktopUserAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"

    private static func decodeHTML(data: Data, response: URLResponse) -> String? {
        if let encodingName = response.textEncodingName {
            let cfEncoding = CFStringConvertIANACharSetNameToEncoding(encodingName as CFString)
            if cfEncoding != kCFStringEncodingInvalidId {
                let nsEncoding = CFStringConvertEncodingToNSStringEncoding(cfEncoding)
                if let text = String(data: data, encoding: String.Encoding(rawValue: nsEncoding)) {
                    return text
                }
            }
        }
        return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1)
    }

    private static func truncateUTF8(_ string: String, maxBytes: Int) -> String {
        var bytes = 0
        var endIndex = string.startIndex
        for idx in string.indices {
            let charBytes = String(string[idx]).utf8.count
            if bytes + charBytes > maxBytes { break }
            bytes += charBytes
            endIndex = string.index(after: idx)
        }
        return String(string[..<endIndex])
    }

    private static func monthFolderName(for date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM"
        return formatter.string(from: date)
    }

    private static func dayStamp(for date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd"
        return formatter.string(from: date)
    }

    private static func findExistingBundle(
        hash6: String,
        normalizedURL: String,
        in rootDir: URL
    ) -> (bundleURL: URL, archivedAt: String)? {
        let fm = FileManager.default
        guard let monthDirs = try? fm.contentsOfDirectory(
            at: rootDir,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }
        let suffix = "-\(hash6)"
        for monthDir in monthDirs {
            guard let bundles = try? fm.contentsOfDirectory(
                at: monthDir,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) else {
                continue
            }
            for bundle in bundles where bundle.lastPathComponent.hasSuffix(suffix) {
                let indexURL = bundle.appendingPathComponent("index.md")
                if let content = try? String(contentsOf: indexURL, encoding: .utf8),
                   let fmMeta = parseFrontmatter(from: content),
                   normalizeURLString(fmMeta.url) == normalizedURL {
                    return (bundle, fmMeta.archivedAt)
                }
            }
        }
        return nil
    }

    // MARK: - 内嵌去噪与 DOM-to-Markdown 脚本

    private static let extractionScript: String = #"""
    (function() {
        const doc = document;
        const removeSelectors = [
            'script', 'style', 'noscript', 'iframe', 'svg', 'canvas', 'template',
            'nav', 'footer', 'aside',
            '.advertisement', '.ad-container', '.ads', '.sidebar', '.comment', '.comments',
            '#comments', '.recommend', '.related-posts', '.share-bar', '.toc-sidebar',
            '[aria-hidden="true"]'
        ];

        const rawTitle = (
            (doc.querySelector('meta[property="og:title"]')?.getAttribute('content')) ||
            doc.querySelector('h1')?.innerText ||
            doc.title ||
            ''
        ).trim();

        const prioritySelectors = [
            '#js_content',
            '.Post-RichText',
            '.markdown-body',
            'article',
            '[role="main"]',
            'main',
            '.post-content',
            '.article-content',
            '.entry-content'
        ];

        let root = null;
        for (const sel of prioritySelectors) {
            const el = doc.querySelector(sel);
            if (el && el.innerText && el.innerText.trim().length > 40) {
                root = el.cloneNode(true);
                break;
            }
        }

        if (!root && doc.body) {
            const clone = doc.body.cloneNode(true);
            for (const sel of removeSelectors) {
                clone.querySelectorAll(sel).forEach(n => n.remove());
            }
            let bestEl = clone;
            let bestScore = 0;
            const candidates = clone.querySelectorAll('div, section, article');
            candidates.forEach(c => {
                const pCount = c.querySelectorAll('p').length;
                const textLen = (c.innerText || '').trim().length;
                const score = textLen + pCount * 80;
                if (score > bestScore) {
                    bestScore = score;
                    bestEl = c;
                }
            });
            root = bestEl;
        } else if (root) {
            for (const sel of removeSelectors) {
                root.querySelectorAll(sel).forEach(n => n.remove());
            }
        }

        if (!root) {
            return { title: rawTitle, markdown: '', textLength: 0, images: [] };
        }

        const images = [];
        let imgCounter = 0;

        function resolveURL(raw) {
            if (!raw) return '';
            const trimmed = raw.trim();
            if (!trimmed || trimmed.startsWith('data:')) return '';
            try {
                return new URL(trimmed, doc.baseURI || window.location.href).href;
            } catch (_) {
                return trimmed;
            }
        }

        function cleanInline(text) {
            return text.replace(/\s+/g, ' ');
        }

        function nodeToMd(node, listDepth) {
            if (!node) return '';
            if (node.nodeType === Node.TEXT_NODE) {
                return node.nodeValue || '';
            }
            if (node.nodeType !== Node.ELEMENT_NODE) {
                return '';
            }

            const tag = node.tagName.toLowerCase();
            if (['script', 'style', 'noscript', 'svg', 'button'].includes(tag)) {
                return '';
            }

            if (tag === 'br') return '\n';
            if (tag === 'hr') return '\n---\n\n';

            if (tag === 'img') {
                const w = parseInt(node.getAttribute('width') || '0', 10);
                const h = parseInt(node.getAttribute('height') || '0', 10);
                if ((w > 0 && w < 32) || (h > 0 && h < 32)) return '';
                const src = resolveURL(
                    node.getAttribute('data-src') ||
                    node.getAttribute('data-original') ||
                    node.getAttribute('data-actualsrc') ||
                    node.getAttribute('src')
                );
                if (!src) return '';
                imgCounter += 1;
                const placeholder = `ONEBOARD_IMG_${imgCounter}_PLACEHOLDER`;
                images.push({ placeholder, url: src });
                const alt = (node.getAttribute('alt') || '').replace(/[\[\]\n]/g, ' ').trim();
                return `\n![${alt}](${placeholder})\n`;
            }

            if (tag === 'pre') {
                const codeEl = node.querySelector('code');
                const target = codeEl || node;
                const cls = (target.className || '') + ' ' + (node.className || '');
                const langMatch = cls.match(/(?:language-|lang-)([a-zA-Z0-9_+-]+)/);
                const lang = langMatch ? langMatch[1] : '';
                const codeText = (target.textContent || '').replace(/\n+$/, '');
                return `\n\`\`\`${lang}\n${codeText}\n\`\`\`\n\n`;
            }

            if (tag === 'code') {
                const txt = (node.textContent || '').trim();
                return txt ? `\`${txt}\`` : '';
            }

            if (tag === 'a') {
                const href = resolveURL(node.getAttribute('href'));
                const label = cleanInline(Array.from(node.childNodes).map(c => nodeToMd(c, listDepth)).join('')).trim();
                if (!href || !label) return label;
                return `[${label}](${href})`;
            }

            if (tag === 'strong' || tag === 'b') {
                const inner = cleanInline(Array.from(node.childNodes).map(c => nodeToMd(c, listDepth)).join('')).trim();
                return inner ? `**${inner}**` : '';
            }

            if (tag === 'em' || tag === 'i') {
                const inner = cleanInline(Array.from(node.childNodes).map(c => nodeToMd(c, listDepth)).join('')).trim();
                return inner ? `*${inner}*` : '';
            }

            if (/^h[1-6]$/.test(tag)) {
                const level = parseInt(tag.slice(1), 10);
                const inner = cleanInline(Array.from(node.childNodes).map(c => nodeToMd(c, listDepth)).join('')).trim();
                if (!inner) return '';
                return `\n${'#'.repeat(level)} ${inner}\n\n`;
            }

            if (tag === 'blockquote') {
                const inner = Array.from(node.childNodes).map(c => nodeToMd(c, listDepth)).join('').trim();
                if (!inner) return '';
                const quoted = inner.split('\n').map(l => `> ${l}`).join('\n');
                return `\n${quoted}\n\n`;
            }

            if (tag === 'ul' || tag === 'ol') {
                let out = '\n';
                let idx = 1;
                Array.from(node.children).forEach(li => {
                    if (li.tagName.toLowerCase() !== 'li') return;
                    const indent = '  '.repeat(listDepth);
                    const prefix = tag === 'ol' ? `${idx}. ` : '- ';
                    idx += 1;
                    const content = Array.from(li.childNodes).map(c => nodeToMd(c, listDepth + 1)).join('').trim().replace(/\n+/g, '\n' + indent + '  ');
                    if (content) {
                        out += `${indent}${prefix}${content}\n`;
                    }
                });
                return out + '\n';
            }

            if (tag === 'table') {
                const rows = Array.from(node.querySelectorAll('tr'));
                if (rows.length === 0) return '';
                const matrix = rows.map(tr =>
                    Array.from(tr.querySelectorAll('th, td')).map(cell =>
                        cleanInline((cell.innerText || cell.textContent || '').trim()).replace(/\|/g, '\\|')
                    )
                ).filter(r => r.length > 0);
                if (matrix.length === 0) return '';
                const colCount = Math.max(...matrix.map(r => r.length));
                const padRow = r => {
                    const copy = r.slice();
                    while (copy.length < colCount) copy.push('');
                    return `| ${copy.join(' | ')} |`;
                };
                const lines = [padRow(matrix[0]), `| ${Array(colCount).fill('---').join(' | ')} |`];
                for (let i = 1; i < matrix.length; i += 1) {
                    lines.push(padRow(matrix[i]));
                }
                return `\n${lines.join('\n')}\n\n`;
            }

            const inner = Array.from(node.childNodes).map(c => nodeToMd(c, listDepth)).join('');
            if (['p', 'div', 'section', 'article', 'figure', 'figcaption'].includes(tag)) {
                const trimmed = inner.trim();
                return trimmed ? `\n${trimmed}\n\n` : '';
            }
            return inner;
        }

        let md = nodeToMd(root, 0)
            .replace(/\n{3,}/g, '\n\n')
            .trim();
        const plainLen = (root.innerText || md).replace(/\s+/g, '').length;

        return {
            title: rawTitle,
            markdown: md,
            textLength: plainLen,
            images: images
        };
    })();
    """#
}
