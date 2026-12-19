import AppKit
import Foundation
import PDFKit

extension ScreenMemoryFileIndexer {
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

    /// 按扩展名分发解析，抽不出文本或命中压缩代码特征返回 nil（不索引）。
    static func extractText(from url: URL) -> String? {
        let ext = url.pathExtension.lowercased()
        let limit = documentExtensions.contains(ext) ? maxDocumentTextLength : maxCodeTextLength
        switch ext {
        case "txt", "csv", "tsv", "json", "jsonl", "yaml", "yml", "toml", "xml",
             "ini", "conf", "sql", "html", "htm", "rst", "org",
             "swift", "py", "js", "ts", "tsx", "jsx", "go", "rs", "java", "sh":
            return extractPlainText(url, ext: ext, limit: limit)
        case "md", "markdown":
            return extractMarkdown(url, limit: limit)
        case "rtf":
            return extractRTF(url, limit: limit)
        case "pdf":
            return extractPDF(url, limit: limit)
        case "docx":
            return extractDocx(url, limit: limit)
        case "xlsx":
            return extractXlsx(url, limit: limit)
        case "pptx":
            return extractPptx(url, limit: limit)
        default:
            return nil
        }
    }

    private static func extractMarkdown(_ url: URL, limit: Int = maxDocumentTextLength) -> String? {
        guard let raw = extractPlainText(url, ext: "md", limit: limit) else { return nil }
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
        return stripped.isEmpty ? nil : String(stripped.prefix(limit))
    }

    private static func extractPlainText(_ url: URL, ext: String = "", limit: Int = maxDocumentTextLength) -> String? {
        // 网络卷（SMB/NFS/WebDAV）禁用 mmap，避免网络波动断连触发 SIGBUS。
        let options: Data.ReadingOptions = isNetworkPath(url.path) ? [] : .mappedIfSafe
        guard let data = try? Data(contentsOf: url, options: options), !data.isEmpty else { return nil }
        let probe = data.prefix(4096)
        if probe.contains(0) { return nil }
        let gb18030 = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
        guard let text = String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: .utf16)
            ?? String(data: data, encoding: gb18030) else { return nil }
        let effectiveExt = ext.isEmpty ? url.pathExtension.lowercased() : ext
        if isLikelyMinifiedContent(text, ext: effectiveExt) { return nil }
        return normalizeExtractedText(text, limit: limit)
    }

    private static func extractRTF(_ url: URL, limit: Int = maxDocumentTextLength) -> String? {
        guard let attr = try? NSAttributedString(
            url: url,
            options: [:],
            documentAttributes: nil
        ) else { return nil }
        return normalizeExtractedText(attr.string, limit: limit)
    }

    private static func extractPDF(_ url: URL, limit: Int = maxDocumentTextLength) -> String? {
        guard let doc = PDFDocument(url: url) else { return nil }
        var chunks: [String] = []
        var totalChars = 0
        for i in 0..<min(doc.pageCount, maxPDFPages) {
            guard let page = doc.page(at: i), let raw = page.string, !raw.isEmpty else { continue }
            let cleanedPage = cleanTOCLeaderDots(raw)
            guard !cleanedPage.isEmpty else { continue }
            chunks.append(cleanedPage)
            totalChars += cleanedPage.count + 1
            if totalChars >= limit { break }
        }
        let merged = normalizeExtractedText(chunks.joined(separator: "\n"), limit: limit)
        return merged.isEmpty ? nil : merged
    }

    static func extractDocx(_ url: URL, limit: Int = maxDocumentTextLength) -> String? {
        guard let xml = unzipEntry(entry: "word/document.xml", from: url) else { return nil }
        let paragraphs = xml.replacingOccurrences(of: "</w:p>", with: "\n")
        return normalizeExtractedText(stripXMLTags(paragraphs), limit: limit)
    }

    static func extractXlsx(_ url: URL, limit: Int = maxDocumentTextLength) -> String? {
        guard let xml = unzipEntry(entry: "xl/sharedStrings.xml", from: url) else { return nil }
        var texts: [String] = []
        let scanner = Scanner(string: xml)
        while scanner.scanUpToString("<t") != nil {
            guard let open = scanner.scanUpToString(">"), open.hasSuffix("<t") || open.hasPrefix("<t"),
                  scanner.scanString(">") != nil,
                  let content = scanner.scanUpToString("</t>") else { break }
            texts.append(content)
        }
        return normalizeExtractedText(texts.joined(separator: "\n"), limit: limit)
    }

    private static func unzipEntry(entry: String, from url: URL) -> String? {
        guard FileManager.default.fileExists(atPath: "/usr/bin/unzip") else { return nil }
        let result = ProcessRunner.run(
            executablePath: "/usr/bin/unzip",
            arguments: ["-p", url.path, entry],
            timeout: 10
        )
        guard !result.timedOut, result.exitCode == 0, !result.stdoutData.isEmpty else { return nil }
        return result.stdoutString
    }

    private static func stripXMLTags(_ xml: String) -> String {
        var text = xml
        for (entity, char) in [("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&apos;", "'")] {
            text = text.replacingOccurrences(of: entity, with: char)
        }
        return text.replacingOccurrences(of: #"<[^>]*>"#, with: "", options: .regularExpression)
    }

    /// 清洗目录引导点线（`.....` / `……` / `-----`）并压缩空白，避免长 PDF 被目录耗尽字数配额。
    static func cleanTOCLeaderDots(_ text: String) -> String {
        let patterns = [
            #"\.{4,}"#,
            #"…{2,}"#,
            #"·{4,}"#,
            #"-{6,}"#,
            #"_{6,}"#,
        ]
        var result = text
        for pattern in patterns {
            result = result.replacingOccurrences(of: pattern, with: " ", options: .regularExpression)
        }
        return result
    }

    static func normalizeExtractedText(_ text: String, limit: Int = maxDocumentTextLength) -> String {
        let withoutDots = cleanTOCLeaderDots(text)
        let collapsed = withoutDots
            .components(separatedBy: .newlines)
            .map { line in
                line.trimmingCharacters(in: .whitespaces)
                    .replacingOccurrences(of: #"[ \t]{2,}"#, with: " ", options: .regularExpression)
            }
            .filter { line in
                guard !line.isEmpty else { return false }
                let stripped = line.trimmingCharacters(in: CharacterSet(charactersIn: ".…·-_=* "))
                return !stripped.isEmpty
            }
            .joined(separator: "\n")
        return String(collapsed.prefix(limit))
    }

    private static func clean(_ text: String) -> String {
        normalizeExtractedText(text, limit: maxDocumentTextLength)
    }

    /// pptx：列出 `ppt/slides/slide*.xml` 并抽取每页幻灯片正文文本。
    static func extractPptx(_ url: URL, limit: Int = maxDocumentTextLength) -> String? {
        guard FileManager.default.fileExists(atPath: "/usr/bin/unzip") else { return nil }
        let listResult = ProcessRunner.run(
            executablePath: "/usr/bin/unzip",
            arguments: ["-Z1", url.path],
            timeout: 10
        )
        guard !listResult.timedOut, listResult.exitCode == 0 else { return nil }
        // unzip 按归档顺序输出，先对照目录分离页面，再按数字页码还原顺序。
        let entries = listResult.stdoutString.components(separatedBy: .newlines)
            .filter { $0.range(of: #"^ppt/slides/slide[0-9]+\.xml$"#, options: .regularExpression) != nil }
        let ordered = entries.sorted { $0.localizedStandardCompare($1) == .orderedAscending }.prefix(120)
        guard !ordered.isEmpty else { return nil }
        let selected = Set(ordered)
        let archiveOrder = entries.filter { selected.contains($0) }
        guard archiveOrder.count == selected.count else { return nil }
        let result = ProcessRunner.run(executablePath: "/usr/bin/unzip",
                                       arguments: ["-p", url.path] + Array(ordered), timeout: 10)
        guard !result.timedOut, result.exitCode == 0 else { return nil }
        let parts = result.stdoutString.components(separatedBy: "</p:sld>")
        let byEntry = Dictionary(uniqueKeysWithValues: zip(archiveOrder, parts))
        var slidesText: [String] = []
        var totalChars = 0
        for entry in ordered {
            guard !Task.isCancelled else { return nil }
            // 非标准命名空间的文件无法用 p:sld 分页，沿用单页解析。
            let page = parts.count == archiveOrder.count + 1 ? byEntry[entry] : unzipEntry(entry: entry, from: url)
            guard let page else { return nil }
            let stripped = stripXMLTags(page.replacingOccurrences(of: "</a:p>", with: "\n"))
            if !stripped.isEmpty {
                slidesText.append(stripped)
                totalChars += stripped.count + 1
            }
            if totalChars >= limit { break }
        }
        let merged = normalizeExtractedText(slidesText.joined(separator: "\n"), limit: limit)
        return merged.isEmpty ? nil : merged
    }
}
