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

    struct ExtractedImageToken: Sendable {
        let placeholder: String
        let url: String
    }

    struct ExtractedContent: Sendable {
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

    static func localizeImages(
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
