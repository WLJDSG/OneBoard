import AppKit
import Combine
import SwiftUI
import WebKit

/// 网页离线双模阅读器窗口管理器（纯净阅读 / 原始快照，全离线禁网渲染）。
@MainActor
final class WebArchiveReaderWindowManager: NSObject, NSWindowDelegate {
    static let shared = WebArchiveReaderWindowManager()

    private var window: NSWindow?
    private let viewModel = WebArchiveReaderViewModel()

    private override init() {
        super.init()
    }

    func open(indexFileURL: URL) {
        viewModel.load(indexFileURL: indexFileURL)

        let targetWindow = ensureWindow()
        targetWindow.title = viewModel.title.isEmpty ? L10n.tr("离线阅读器") : viewModel.title
        PluginAuxiliaryWindowFocus.beginPresentation(window: targetWindow, role: .persistent, activateApp: true)
    }

    private func ensureWindow() -> NSWindow {
        if let existing = window {
            return existing
        }
        let created = PluginManagedWindow(
            contentRect: NSRect(x: 0, y: 0, width: 920, height: 720),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        created.minSize = NSSize(width: 640, height: 460)
        created.isReleasedWhenClosed = false
        created.delegate = self
        created.titlebarAppearsTransparent = true
        created.center()
        created.contentView = NSHostingView(rootView: WebArchiveReaderRootView(viewModel: viewModel))
        self.window = created
        PluginAuxiliaryWindowFocus.registerWindow(created, role: .persistent, windowID: "WebArchiveReaderWindow")
        return created
    }

    func windowWillClose(_ notification: Notification) {
        guard let closed = notification.object as? NSWindow, closed === window else { return }
        PluginAuxiliaryWindowFocus.endPresentation(window: closed, restoreFocus: true)
    }
}

private enum WebArchiveReaderMode: String, CaseIterable, Identifiable {
    case clean
    case snapshot

    var id: String { rawValue }
}

@MainActor
private final class WebArchiveReaderViewModel: ObservableObject {
    @Published var mode: WebArchiveReaderMode = .clean
    @Published var title: String = ""
    @Published var domain: String = ""
    @Published var author: String = ""
    @Published var archivedDateText: String = ""
    @Published var originalURL: URL?
    @Published var indexFileURL: URL?
    @Published var snapshotFileURL: URL?
    @Published var cleanHTML: String = ""
    @Published var loadError: String?
    @Published var reloadToken = UUID()

    var hasSnapshot: Bool { snapshotFileURL != nil }

    func load(indexFileURL: URL) {
        self.indexFileURL = indexFileURL
        self.loadError = nil

        guard let rawMarkdown = try? String(contentsOf: indexFileURL, encoding: .utf8) else {
            self.title = indexFileURL.deletingPathExtension().lastPathComponent
            self.domain = ""
            self.author = ""
            self.archivedDateText = ""
            self.originalURL = nil
            self.snapshotFileURL = nil
            self.cleanHTML = ""
            self.loadError = L10n.tr("无法读取归档文件")
            self.reloadToken = UUID()
            return
        }

        let fm = WebArchiveService.parseFrontmatter(from: rawMarkdown)
        let bundleURL = indexFileURL.deletingLastPathComponent()
        let snapshotURL = WebArchiveService.snapshotFileURL(forIndexFileURL: indexFileURL)

        self.title = (fm?.title.isEmpty == false ? fm?.title : nil) ?? indexFileURL.deletingLastPathComponent().lastPathComponent
        self.domain = fm?.domain ?? ""
        self.author = fm?.author ?? ""
        self.archivedDateText = Self.formatArchivedDate(fm?.updatedAt ?? fm?.archivedAt)
        self.originalURL = fm.flatMap { URL(string: $0.url) }
        self.snapshotFileURL = snapshotURL
        if snapshotURL == nil && self.mode == .snapshot {
            self.mode = .clean
        }

        let bodyMarkdown = WebArchiveService.stripFrontmatter(from: rawMarkdown)
        self.cleanHTML = WebArchiveMarkdownRenderer.renderDocument(
            markdown: bodyMarkdown,
            bundleURL: bundleURL,
            metaTitle: self.title,
            metaDomain: self.domain,
            metaAuthor: self.author,
            metaDate: self.archivedDateText
        )
        self.reloadToken = UUID()
    }

    private static func formatArchivedDate(_ iso: String?) -> String {
        guard let iso, !iso.isEmpty else { return "" }
        if let date = WebArchiveService.isoFormatter.date(from: iso) {
            return date.formatted(date: .abbreviated, time: .shortened)
        }
        return String(iso.prefix(10))
    }
}

private struct WebArchiveReaderRootView: View {
    @ObservedObject var viewModel: WebArchiveReaderViewModel

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider().opacity(0.5)
            contentArea
        }
        .frame(minWidth: 640, minHeight: 460)
    }

    private var toolbar: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(viewModel.title)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                let metaParts = [viewModel.domain, viewModel.author, viewModel.archivedDateText].filter { !$0.isEmpty }
                if !metaParts.isEmpty {
                    Text(metaParts.joined(separator: " · "))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if viewModel.hasSnapshot {
                Picker("", selection: $viewModel.mode) {
                    Text(L10n.tr("纯净阅读")).tag(WebArchiveReaderMode.clean)
                    Text(L10n.tr("原始快照")).tag(WebArchiveReaderMode.snapshot)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 176)
                .controlSize(.small)
            }

            HStack(spacing: 4) {
                if let originalURL = viewModel.originalURL {
                    Button(L10n.tr("原网页")) {
                        NSWorkspace.shared.open(originalURL)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                if let indexURL = viewModel.indexFileURL {
                    Button {
                        NSWorkspace.shared.activateFileViewerSelecting([indexURL])
                    } label: {
                        Image(systemName: "folder")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help(L10n.tr("在 Finder 中显示"))

                    Button {
                        NSWorkspace.shared.open(indexURL)
                    } label: {
                        Image(systemName: "arrow.up.forward.app")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help(L10n.tr("外部打开"))
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.bar)
    }

    @ViewBuilder
    private var contentArea: some View {
        if let error = viewModel.loadError {
            VStack(spacing: 8) {
                Image(systemName: "doc.text.magnifyingglass")
                    .font(.system(size: 28))
                    .foregroundStyle(.secondary)
                Text(error)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            OfflineArchiveWebView(
                mode: viewModel.mode,
                cleanHTML: viewModel.cleanHTML,
                snapshotFileURL: viewModel.snapshotFileURL,
                bundleURL: viewModel.indexFileURL?.deletingLastPathComponent(),
                reloadToken: viewModel.reloadToken
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// 禁网离线 WKWebView：拦截外链点击交由默认浏览器打开，屏蔽一切外部网络请求。
private struct OfflineArchiveWebView: NSViewRepresentable {
    let mode: WebArchiveReaderMode
    let cleanHTML: String
    let snapshotFileURL: URL?
    let bundleURL: URL?
    let reloadToken: UUID

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.mediaTypesRequiringUserActionForPlayback = .all

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.setValue(false, forKey: "drawsBackground")

        Task { @MainActor in
            if let ruleList = await WebArchiveService.compileBlockAllRuleList() {
                webView.configuration.userContentController.add(ruleList)
            }
            context.coordinator.applyContent(
                to: webView,
                mode: mode,
                cleanHTML: cleanHTML,
                snapshotFileURL: snapshotFileURL,
                bundleURL: bundleURL,
                reloadToken: reloadToken
            )
        }
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        context.coordinator.applyContent(
            to: webView,
            mode: mode,
            cleanHTML: cleanHTML,
            snapshotFileURL: snapshotFileURL,
            bundleURL: bundleURL,
            reloadToken: reloadToken
        )
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate {
        private var lastRenderedKey: String = ""

        func applyContent(
            to webView: WKWebView,
            mode: WebArchiveReaderMode,
            cleanHTML: String,
            snapshotFileURL: URL?,
            bundleURL: URL?,
            reloadToken: UUID
        ) {
            let key = "\(mode.rawValue)-\(reloadToken.uuidString)-\(snapshotFileURL?.path ?? "")"
            guard key != lastRenderedKey else { return }
            lastRenderedKey = key

            switch mode {
            case .snapshot:
                if let snapshotFileURL, let bundleURL {
                    webView.loadFileURL(snapshotFileURL, allowingReadAccessTo: bundleURL)
                    return
                }
                webView.loadHTMLString(cleanHTML, baseURL: nil)
            case .clean:
                webView.loadHTMLString(cleanHTML, baseURL: nil)
            }
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            if navigationAction.navigationType == .linkActivated,
               let url = navigationAction.request.url,
               let scheme = url.scheme?.lowercased(),
               scheme == "http" || scheme == "https" {
                NSWorkspace.shared.open(url)
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }
    }
}

// MARK: - 轻量离线 Markdown → HTML 渲染器（内联本地 ./assets/ 图片）

private enum WebArchiveMarkdownRenderer {
    static func renderDocument(
        markdown: String,
        bundleURL: URL,
        metaTitle: String,
        metaDomain: String,
        metaAuthor: String,
        metaDate: String
    ) -> String {
        let bodyHTML = convertMarkdownToHTML(markdown, bundleURL: bundleURL)
        let metaLine = [metaDomain, metaAuthor, metaDate]
            .filter { !$0.isEmpty }
            .map(escapeHTML)
            .joined(separator: " · ")

        return """
        <!doctype html>
        <html>
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <title>\(escapeHTML(metaTitle))</title>
        <style>
        :root {
            color-scheme: light dark;
            --bg: #ffffff;
            --fg: #1d1d1f;
            --muted: #6e6e73;
            --border: rgba(0,0,0,0.10);
            --code-bg: #f5f5f7;
            --accent: #0a84ff;
        }
        @media (prefers-color-scheme: dark) {
            :root {
                --bg: #1c1c1e;
                --fg: #f2f2f7;
                --muted: #98989d;
                --border: rgba(255,255,255,0.12);
                --code-bg: #2c2c2e;
                --accent: #409cff;
            }
        }
        * { box-sizing: border-box; }
        body {
            margin: 0;
            padding: 28px 24px 56px;
            background: var(--bg);
            color: var(--fg);
            font: 15px/1.75 -apple-system, BlinkMacSystemFont, "PingFang SC", "Helvetica Neue", sans-serif;
            -webkit-font-smoothing: antialiased;
        }
        main { max-width: 740px; margin: 0 auto; }
        .meta-bar {
            font-size: 12px;
            color: var(--muted);
            margin-bottom: 16px;
            padding-bottom: 10px;
            border-bottom: 1px solid var(--border);
        }
        h1, h2, h3, h4, h5, h6 {
            line-height: 1.35;
            margin: 1.4em 0 0.6em;
            font-weight: 600;
        }
        h1 { font-size: 24px; margin-top: 0; }
        h2 { font-size: 19px; padding-bottom: 4px; border-bottom: 1px solid var(--border); }
        h3 { font-size: 16px; }
        p { margin: 0.75em 0; }
        a { color: var(--accent); text-decoration: none; }
        a:hover { text-decoration: underline; }
        img {
            max-width: 100%;
            height: auto;
            border-radius: 8px;
            margin: 12px 0;
            display: block;
        }
        pre {
            background: var(--code-bg);
            border: 1px solid var(--border);
            border-radius: 8px;
            padding: 12px 14px;
            overflow-x: auto;
            font: 12.5px/1.6 ui-monospace, SFMono-Regular, Menlo, Monaco, monospace;
            margin: 14px 0;
        }
        code {
            background: var(--code-bg);
            padding: 2px 5px;
            border-radius: 4px;
            font: 12.5px ui-monospace, SFMono-Regular, Menlo, Monaco, monospace;
        }
        pre code { background: transparent; padding: 0; border-radius: 0; }
        blockquote {
            margin: 12px 0;
            padding: 6px 14px;
            border-left: 3px solid var(--accent);
            color: var(--muted);
            background: var(--code-bg);
            border-radius: 0 6px 6px 0;
        }
        ul, ol { padding-left: 22px; margin: 0.75em 0; }
        li { margin: 4px 0; }
        hr { border: none; border-top: 1px solid var(--border); margin: 20px 0; }
        table {
            border-collapse: collapse;
            width: 100%;
            margin: 14px 0;
            font-size: 13px;
        }
        th, td {
            border: 1px solid var(--border);
            padding: 7px 10px;
            text-align: left;
        }
        th { background: var(--code-bg); font-weight: 600; }
        </style>
        </head>
        <body>
        <main>
        \(metaLine.isEmpty ? "" : "<div class=\"meta-bar\">\(metaLine)</div>")
        \(bodyHTML)
        </main>
        </body>
        </html>
        """
    }

    private static func convertMarkdownToHTML(_ markdown: String, bundleURL: URL) -> String {
        let lines = markdown.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var out: [String] = []
        var i = 0

        while i < lines.count {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.isEmpty {
                i += 1
                continue
            }

            // 围栏代码块
            if trimmed.hasPrefix("```") {
                let lang = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                var codeLines: [String] = []
                i += 1
                while i < lines.count && !lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                    codeLines.append(lines[i])
                    i += 1
                }
                if i < lines.count { i += 1 }
                let cls = lang.isEmpty ? "" : " class=\"language-\(escapeHTML(lang))\""
                out.append("<pre><code\(cls)>\(escapeHTML(codeLines.joined(separator: "\n")))</code></pre>")
                continue
            }

            // 分隔线
            if trimmed == "---" || trimmed == "***" || trimmed == "___" {
                out.append("<hr>")
                i += 1
                continue
            }

            // 标题
            if let headingMatch = matchHeading(trimmed) {
                let level = min(max(headingMatch.level, 1), 6)
                out.append("<h\(level)>\(renderInline(headingMatch.text, bundleURL: bundleURL))</h\(level)>")
                i += 1
                continue
            }

            // 引用块
            if trimmed.hasPrefix(">") {
                var quoteLines: [String] = []
                while i < lines.count {
                    let qt = lines[i].trimmingCharacters(in: .whitespaces)
                    guard qt.hasPrefix(">") else { break }
                    let content = qt.dropFirst().trimmingCharacters(in: .whitespaces)
                    quoteLines.append(renderInline(content, bundleURL: bundleURL))
                    i += 1
                }
                out.append("<blockquote><p>\(quoteLines.joined(separator: "<br>"))</p></blockquote>")
                continue
            }

            // Markdown 表格
            if trimmed.hasPrefix("|") && i + 1 < lines.count && isTableSeparator(lines[i + 1]) {
                let headers = parseTableRow(trimmed)
                i += 2
                var bodyRows: [[String]] = []
                while i < lines.count && lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("|") {
                    bodyRows.append(parseTableRow(lines[i]))
                    i += 1
                }
                var tableHTML = "<table><thead><tr>"
                for h in headers {
                    tableHTML += "<th>\(renderInline(h, bundleURL: bundleURL))</th>"
                }
                tableHTML += "</tr></thead><tbody>"
                for row in bodyRows {
                    tableHTML += "<tr>"
                    for cell in row {
                        tableHTML += "<td>\(renderInline(cell, bundleURL: bundleURL))</td>"
                    }
                    tableHTML += "</tr>"
                }
                tableHTML += "</tbody></table>"
                out.append(tableHTML)
                continue
            }

            // 无序列表
            if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
                var items: [String] = []
                while i < lines.count {
                    let lt = lines[i].trimmingCharacters(in: .whitespaces)
                    guard lt.hasPrefix("- ") || lt.hasPrefix("* ") else { break }
                    items.append("<li>\(renderInline(String(lt.dropFirst(2)), bundleURL: bundleURL))</li>")
                    i += 1
                }
                out.append("<ul>\(items.joined())</ul>")
                continue
            }

            // 有序列表
            if matchOrderedItem(trimmed) != nil {
                var items: [String] = []
                while i < lines.count, let itemText = matchOrderedItem(lines[i].trimmingCharacters(in: .whitespaces)) {
                    items.append("<li>\(renderInline(itemText, bundleURL: bundleURL))</li>")
                    i += 1
                }
                out.append("<ol>\(items.joined())</ol>")
                continue
            }

            // 普通段落
            var paraLines: [String] = []
            while i < lines.count {
                let pt = lines[i].trimmingCharacters(in: .whitespaces)
                if pt.isEmpty || pt.hasPrefix("```") || pt.hasPrefix(">") || pt.hasPrefix("- ") || pt.hasPrefix("* ") || matchHeading(pt) != nil || matchOrderedItem(pt) != nil {
                    break
                }
                paraLines.append(renderInline(pt, bundleURL: bundleURL))
                i += 1
            }
            if !paraLines.isEmpty {
                out.append("<p>\(paraLines.joined(separator: "<br>"))</p>")
            }
        }

        return out.joined(separator: "\n")
    }

    private static func matchHeading(_ line: String) -> (level: Int, text: String)? {
        var count = 0
        for ch in line {
            if ch == "#" { count += 1 } else { break }
        }
        guard (1...6).contains(count), line.count > count else { return nil }
        let rest = line.dropFirst(count)
        guard rest.first == " " else { return nil }
        return (count, String(rest.dropFirst()).trimmingCharacters(in: .whitespaces))
    }

    private static func matchOrderedItem(_ line: String) -> String? {
        guard let dot = line.firstIndex(of: ".") else { return nil }
        let prefix = line[..<dot]
        guard !prefix.isEmpty, prefix.allSatisfy(\.isNumber) else { return nil }
        let after = line[line.index(after: dot)...]
        guard after.first == " " else { return nil }
        return String(after.dropFirst())
    }

    private static func isTableSeparator(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        return trimmed.hasPrefix("|") && trimmed.contains("---")
    }

    private static func parseTableRow(_ line: String) -> [String] {
        var trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("|") { trimmed.removeFirst() }
        if trimmed.hasSuffix("|") { trimmed.removeLast() }
        return trimmed.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
    }

    private static func renderInline(_ text: String, bundleURL: URL) -> String {
        var s = escapeHTML(text)

        // 图片 ![alt](src) — 本地 ./assets/ 自动内联为 base64 data URI，保证 100% 离线可见
        if let imgRegex = try? NSRegularExpression(pattern: "!\\[([^\\]]*)\\]\\(([^\\)]+)\\)") {
            let matches = imgRegex.matches(in: s, range: NSRange(s.startIndex..., in: s)).reversed()
            for m in matches {
                guard let fullRange = Range(m.range, in: s),
                      let altRange = Range(m.range(at: 1), in: s),
                      let srcRange = Range(m.range(at: 2), in: s) else { continue }
                let alt = String(s[altRange])
                let rawSrc = String(s[srcRange]).replacingOccurrences(of: "&amp;", with: "&")
                let resolvedSrc = resolveImageDataURI(rawSrc, bundleURL: bundleURL) ?? escapeHTML(rawSrc)
                s.replaceSubrange(fullRange, with: "<img src=\"\(resolvedSrc)\" alt=\"\(alt)\">")
            }
        }

        // 链接 [label](url)
        if let linkRegex = try? NSRegularExpression(pattern: "\\[([^\\]]+)\\]\\((https?://[^\\)]+)\\)") {
            let range = NSRange(s.startIndex..., in: s)
            s = linkRegex.stringByReplacingMatches(
                in: s,
                range: range,
                withTemplate: "<a href=\"$2\">$1</a>"
            )
        }

        // 行内代码 `code`
        if let codeRegex = try? NSRegularExpression(pattern: "`([^`]+)`") {
            let range = NSRange(s.startIndex..., in: s)
            s = codeRegex.stringByReplacingMatches(in: s, range: range, withTemplate: "<code>$1</code>")
        }

        // 粗体 **text**
        if let boldRegex = try? NSRegularExpression(pattern: "\\*\\*([^*]+)\\*\\*") {
            let range = NSRange(s.startIndex..., in: s)
            s = boldRegex.stringByReplacingMatches(in: s, range: range, withTemplate: "<strong>$1</strong>")
        }

        // 斜体 *text*
        if let italicRegex = try? NSRegularExpression(pattern: "(?<!\\*)\\*([^*]+)\\*(?!\\*)") {
            let range = NSRange(s.startIndex..., in: s)
            s = italicRegex.stringByReplacingMatches(in: s, range: range, withTemplate: "<em>$1</em>")
        }

        // 删除线 ~~text~~
        if let delRegex = try? NSRegularExpression(pattern: "~~([^~]+)~~") {
            let range = NSRange(s.startIndex..., in: s)
            s = delRegex.stringByReplacingMatches(in: s, range: range, withTemplate: "<del>$1</del>")
        }

        return s
    }

    private static func resolveImageDataURI(_ rawSrc: String, bundleURL: URL) -> String? {
        guard rawSrc.hasPrefix("./assets/") || rawSrc.hasPrefix("assets/") else { return nil }
        let cleaned = rawSrc.hasPrefix("./") ? String(rawSrc.dropFirst(2)) : rawSrc
        let fileURL = bundleURL.appendingPathComponent(cleaned)
        guard let data = try? Data(contentsOf: fileURL), !data.isEmpty else { return nil }
        let ext = fileURL.pathExtension.lowercased()
        let mime = (ext == "png") ? "image/png" : (ext == "webp" ? "image/webp" : "image/jpeg")
        return "data:\(mime);base64,\(data.base64EncodedString())"
    }

    private static func escapeHTML(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}
