import AppKit
import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers
import WebKit

extension WebArchiveService {
    private enum SupportedBrowser: String, CaseIterable, Sendable {
        case safari
        case chrome
        case edge
        case brave
        case vivaldi
        case arc

        var bundleIdentifier: String {
            switch self {
            case .safari: return "com.apple.Safari"
            case .chrome: return "com.google.Chrome"
            case .edge: return "com.microsoft.edgemac"
            case .brave: return "com.brave.browser"
            case .vivaldi: return "com.vivaldi.vivaldi"
            case .arc: return "company.thebrowser.Arc"
            }
        }
    }

    // MARK: - 三级网页采集

    struct CapturedPage: Sendable {
        let url: String
        let title: String
        let html: String
        let channel: WebArchiveCaptureChannel
    }

    func captureTarget(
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

        // SPA 渲染兜底（离屏非持久化 WKWebView，智能就绪检测 + 懒加载触发）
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

    struct ExtractedImageToken: Sendable {
        let placeholder: String
        let url: String
    }

    struct ExtractedContent: Sendable {
        let title: String
        let author: String
        let publishedAt: String
        let excerpt: String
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
    static func compileBlockAllRuleList() async -> WKContentRuleList? {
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
    static func extractMarkdownInSandboxedWebView(html: String, baseURL: URL) async throws -> ExtractedContent {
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
        let author = (dict["author"] as? String) ?? ""
        let publishedAt = (dict["publishedAt"] as? String) ?? ""
        let excerpt = (dict["excerpt"] as? String) ?? ""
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
            author: author,
            publishedAt: publishedAt,
            excerpt: excerpt,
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

        guard let activeWebView = webView else { return nil }

        // 智能等待 SPA 内容稳定（最多 3.2 秒，内容连续两次采样稳定且超过 200 字即提前结束）
        var lastLen = -1
        var stableTicks = 0
        for tick in 0..<8 {
            try? await Task.sleep(for: .milliseconds(400))
            let len = (try? await activeWebView.evaluateJavaScript(
                "(document.body && document.body.innerText) ? document.body.innerText.trim().length : 0"
            )) as? Int ?? 0
            if tick == 1 {
                // 轻触发一次懒加载图片（IntersectionObserver）
                _ = try? await activeWebView.evaluateJavaScript(
                    "window.scrollTo(0, Math.min(document.body ? document.body.scrollHeight : 0, 2400)); window.scrollTo(0, 0);"
                )
            }
            if len >= 200 && abs(len - lastLen) <= 16 {
                stableTicks += 1
                if stableTicks >= 2 { break }
            } else {
                stableTicks = 0
            }
            lastLen = len
        }

        return try await activeWebView.evaluateJavaScript("document.documentElement ? document.documentElement.outerHTML : ''") as? String
    }

    // MARK: - 离线自包含快照构建（snapshot.html）

    static func buildOfflineSnapshotHTML(
        rawHTML: String,
        pageURL: URL,
        title: String,
        localizedImageMap: [String: String]
    ) -> String {
        let trimmed = rawHTML.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }

        var html = trimmed
        // 1. 移除 script、noscript 与 meta refresh，避免离线打开时执行远程脚本或自动跳转
        let stripPatterns = [
            "(?is)<script\\b[^>]*>.*?</script>",
            "(?is)<noscript\\b[^>]*>.*?</noscript>",
            "(?i)<meta\\b[^>]*http-equiv\\s*=\\s*[\"']?refresh[\"']?[^>]*>",
            "(?i)<base\\b[^>]*>"
        ]
        for pattern in stripPatterns {
            if let regex = try? NSRegularExpression(pattern: pattern) {
                let range = NSRange(html.startIndex..., in: html)
                html = regex.stringByReplacingMatches(in: html, range: range, withTemplate: "")
            }
        }

        // 2. 将已本地化的图片 URL 替换为 ./assets/XX.jpg|png，复用同一份离线资源。
        //    页面原始 HTML 中常是相对路径（如 /images/a.png），而下载映射按绝对 URL 记录，
        //    因此同时替换绝对 URL、其路径形式与转义形式。
        if !localizedImageMap.isEmpty {
            let sortedPairs = localizedImageMap.sorted { $0.key.count > $1.key.count }
            for (originalURL, localRelPath) in sortedPairs {
                var candidates = Set<String>([originalURL])
                candidates.insert(originalURL.replacingOccurrences(of: "&", with: "&amp;"))
                if let url = URL(string: originalURL),
                   let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" {
                    let path = url.path
                    if path.count > 1 {
                        candidates.insert(path)
                        candidates.insert(path.replacingOccurrences(of: "&", with: "&amp;"))
                        let percentPath = url.path(percentEncoded: true)
                        if percentPath.count > 1 {
                            candidates.insert(percentPath)
                            candidates.insert(percentPath.replacingOccurrences(of: "&", with: "&amp;"))
                        }
                        if let query = url.query, !query.isEmpty {
                            candidates.insert("\(path)?\(query)")
                            candidates.insert("\(percentPath)?\(query)")
                        }
                    }
                }
                for candidate in candidates.sorted(by: { $0.count > $1.count }) where candidate.count > 1 {
                    html = html.replacingOccurrences(of: candidate, with: localRelPath)
                }
            }
            // 将常见的懒加载属性（data-src / data-original / data-actualsrc）提升为唯一 src，
            // 并移除本地图片上的 srcset（避免 WebKit 在离线状态下仍优先尝试远程 srcset）。
            func replacingMatches(_ text: String, pattern: String, with template: String) -> String {
                guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
                let range = NSRange(text.startIndex..., in: text)
                return regex.stringByReplacingMatches(in: text, range: range, withTemplate: template)
            }
            if let imgTagRegex = try? NSRegularExpression(pattern: "(?is)<img\\b[^>]*>") {
                let matches = imgTagRegex.matches(in: html, range: NSRange(html.startIndex..., in: html))
                for match in matches.reversed() {
                    guard let tagRange = Range(match.range, in: html) else { continue }
                    var tag = String(html[tagRange])
                    guard tag.contains("./assets/") else { continue }
                    tag = replacingMatches(tag, pattern: "(?i)\\s+srcset\\s*=\\s*([\"'])[^\"']*\\1", with: "")
                    if let lazyRegex = try? NSRegularExpression(
                        pattern: "(?i)\\bdata-(?:src|original|actualsrc|lazy-src)\\s*=\\s*([\"'])(\\./assets/[^\"']+)\\1"
                    ), let lazyMatch = lazyRegex.firstMatch(in: tag, range: NSRange(tag.startIndex..., in: tag)),
                       let localRange = Range(lazyMatch.range(at: 2), in: tag) {
                        let localPath = String(tag[localRange])
                        tag = replacingMatches(tag, pattern: "(?i)\\s+src\\s*=\\s*([\"'])[^\"']*\\1", with: "")
                        if let imgStart = tag.range(of: "<img", options: .caseInsensitive) {
                            tag.insert(contentsOf: " src=\"\(localPath)\"", at: imgStart.upperBound)
                        }
                    }
                    html.replaceSubrange(tagRange, with: tag)
                }
            }
        }

        // 3. 仅注入 charset 与来源标记；不注入远程 base href，
        //    否则本地相对路径的 ./assets/ 图片会被解析回原站 HTTP(S) 并遭断网拦截而裂图。
        let escapedBase = pageURL.absoluteString
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "\"", with: "&quot;")
        let headInjection = "<meta charset=\"utf-8\">\n<meta name=\"oneboard-archived-from\" content=\"\(escapedBase)\">\n"

        if let headRegex = try? NSRegularExpression(pattern: "(?i)<head\\b[^>]*>"),
           let match = headRegex.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
           let range = Range(match.range, in: html) {
            html.insert(contentsOf: "\n" + headInjection, at: range.upperBound)
        } else {
            let escapedTitle = title
                .replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
            html = """
            <!doctype html>
            <html>
            <head>
            \(headInjection)<title>\(escapedTitle)</title>
            </head>
            <body>
            \(html)
            </body>
            </html>
            """
        }

        if html.utf8.count > Self.maxSnapshotBytes {
            return ""
        }
        return html
    }

    // MARK: - 配图离线本地化

    static func localizeImages(
        _ tokens: [ExtractedImageToken],
        pageURL: URL,
        assetsDir: URL,
        markdown: String
    ) async -> (markdown: String, savedCount: Int, urlMap: [String: String]) {
        guard !tokens.isEmpty else { return (markdown, 0, [:]) }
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
        var urlMap: [String: String] = [:]
        for outcome in outcomes {
            if let rel = outcome.relativePath {
                updatedMarkdown = updatedMarkdown.replacingOccurrences(of: outcome.placeholder, with: rel)
                urlMap[outcome.originalURL] = rel
                savedCount += 1
            } else {
                updatedMarkdown = updatedMarkdown.replacingOccurrences(of: outcome.placeholder, with: outcome.originalURL)
            }
        }
        if savedCount == 0 {
            try? fm.removeItem(at: assetsDir)
        }
        return (updatedMarkdown, savedCount, urlMap)
    }

    private static func downloadImageData(urlString: String, referer: URL) async -> (data: Data?, mime: String?) {
        // 支持内联 data:image/...;base64,... 图片直接解码落盘
        if urlString.hasPrefix("data:image/"), let commaIdx = urlString.firstIndex(of: ",") {
            let header = String(urlString[..<commaIdx])
            let payload = String(urlString[urlString.index(after: commaIdx)...])
            if header.contains(";base64"),
               let decoded = Data(base64Encoded: payload, options: .ignoreUnknownCharacters),
               !decoded.isEmpty,
               decoded.count <= maxSingleImageBytes {
                return (decoded, nil)
            }
            return (nil, nil)
        }

        guard let url = URL(string: urlString),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            return (nil, nil)
        }
        var request = URLRequest(url: url, timeoutInterval: imageDownloadTimeout)
        request.setValue(referer.absoluteString, forHTTPHeaderField: "Referer")
        request.setValue(desktopUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("image/avif,image/webp,image/apng,image/*,*/*;q=0.8", forHTTPHeaderField: "Accept")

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

    static func truncateUTF8(_ string: String, maxBytes: Int) -> String {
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

    static func monthFolderName(for date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM"
        return formatter.string(from: date)
    }

    static func dayStamp(for date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd"
        return formatter.string(from: date)
    }

    static func findExistingBundle(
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
}
