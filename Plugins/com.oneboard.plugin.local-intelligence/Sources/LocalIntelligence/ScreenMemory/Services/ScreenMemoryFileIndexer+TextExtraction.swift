import AppKit
import Foundation
import PDFKit

extension ScreenMemoryFileIndexer {
    /// 扫描型 / 无文字 PDF 单文件最多执行 Vision OCR 的页数上限，避免超大扫描书拖垮后台。
    static let maxPDFOCRPages = 20

    // MARK: - 标题感知长文档分块

    /// 识别文档标题行并返回层级（1..6）与去符号标题文本。
    static func parseHeading(_ line: String) -> (level: Int, title: String)? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 80 else { return nil }

        // 1. Markdown 标题：# .. ######
        if let mdRange = trimmed.range(of: #"^(#{1,6})\s+(.+)$"#, options: .regularExpression) {
            let prefixHashes = trimmed[mdRange].prefix { $0 == "#" }
            let level = min(6, max(1, prefixHashes.count))
            let title = trimmed.dropFirst(level).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { return nil }
            return (level, title)
        }

        // 2. 中文章节：第X章 / 第X节 / 第X篇 / 第X部
        if trimmed.range(of: #"^第[0-9零一二三四五六七八九十百千]+章(?:\s|$|[：:、])"#, options: .regularExpression) != nil {
            return (1, trimmed)
        }
        if trimmed.range(of: #"^第[0-9零一二三四五六七八九十百千]+[节篇部](?:\s|$|[：:、])"#, options: .regularExpression) != nil {
            return (2, trimmed)
        }

        // 3. 数字编号标题（如 `1. 概述` / `2.1 架构设计` / `2.1.3 缓存`），排除以句号结尾的正文列表句。
        if trimmed.count <= 60,
           !trimmed.hasSuffix("。"),
           !trimmed.hasSuffix("；"),
           !trimmed.hasSuffix(";"),
           let numRange = trimmed.range(of: #"^(\d+(?:\.\d+){0,2})[\.、\s]+\S"#, options: .regularExpression) {
            let matchedPrefix = String(trimmed[numRange])
            let numberPart = matchedPrefix.prefix { $0.isNumber || $0 == "." }
            let trimmedNumber = numberPart.trimmingCharacters(in: CharacterSet(charactersIn: "."))
            let depth = trimmedNumber.split(separator: ".").count
            guard depth >= 1, depth <= 3 else { return nil }
            // 纯数字编号后面如果是常见日期或金额特征，不做标题。
            if trimmed.contains("元") && trimmed.contains("月") { return nil }
            return (depth, trimmed)
        }

        return nil
    }

    /// 组装简洁的章节面包屑前缀（限 120 字符）。
    private static func formatBreadcrumb(_ stack: [(level: Int, title: String)]) -> String {
        guard !stack.isEmpty else { return "" }
        let path = stack.map { String($0.title.prefix(32)) }.joined(separator: " > ")
        let clipped = String(path.prefix(110))
        return "[章节：\(clipped)]"
    }

    /// 将长文档按段落与标题边界切分为若干语义完整的块，并为跨章节子块注入面包屑前缀。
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
        var bufferBreadcrumb = ""
        var headingStack: [(level: Int, title: String)] = []

        func flushBuffer(keepOverlap: Bool) {
            guard !buffer.isEmpty else { return }
            let finalText: String
            if !bufferBreadcrumb.isEmpty {
                let firstLine = buffer.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: true).first.map(String.init) ?? ""
                let lastTitle = headingStack.last?.title ?? ""
                let alreadyHasHeading = (!lastTitle.isEmpty && firstLine.contains(lastTitle)) || firstLine.hasPrefix("[章节：")
                if alreadyHasHeading {
                    finalText = buffer
                } else {
                    let prefix = bufferBreadcrumb + "\n"
                    let budget = max(120, maxChunkChars - prefix.count)
                    finalText = prefix + String(buffer.prefix(budget))
                }
            } else {
                finalText = buffer
            }
            chunks.append(finalText)
            if keepOverlap && overlapChars > 0 {
                let tail = String(buffer.suffix(overlapChars))
                buffer = tail
            } else {
                buffer = ""
            }
            bufferBreadcrumb = formatBreadcrumb(headingStack)
        }

        for para in paragraphs {
            if let heading = parseHeading(para) {
                // 遇到大标题（level <= 2）且已有一定正文内容时，在标题边界提前切块，避免跨章节粘连。
                if heading.level <= 2 && buffer.count >= maxChunkChars / 3 {
                    flushBuffer(keepOverlap: false)
                    if chunks.count >= maxChunks { return chunks }
                }
                headingStack.removeAll { $0.level >= heading.level }
                headingStack.append(heading)
                if buffer.isEmpty {
                    bufferBreadcrumb = formatBreadcrumb(headingStack)
                }
            }

            if buffer.isEmpty {
                if bufferBreadcrumb.isEmpty {
                    bufferBreadcrumb = formatBreadcrumb(headingStack)
                }
                buffer = para
            } else if buffer.count + 1 + para.count <= maxChunkChars {
                buffer += "\n" + para
            } else {
                let savedBreadcrumb = formatBreadcrumb(headingStack)
                flushBuffer(keepOverlap: true)
                if chunks.count >= maxChunks { return chunks }
                bufferBreadcrumb = savedBreadcrumb
                buffer = buffer.isEmpty ? para : (buffer + "\n" + para)
            }

            while buffer.count > maxChunkChars {
                let prefix = bufferBreadcrumb.isEmpty ? "" : (bufferBreadcrumb + "\n")
                let stepLimit = max(200, maxChunkChars - prefix.count)
                let splitIdx = buffer.index(buffer.startIndex, offsetBy: min(stepLimit, buffer.count))
                let head = String(buffer[..<splitIdx])
                let emitted = (!prefix.isEmpty && !head.hasPrefix("[章节：")) ? (prefix + head) : head
                chunks.append(emitted)
                if chunks.count >= maxChunks { return chunks }
                let overlapStep = min(overlapChars, stepLimit / 4)
                let restStart = buffer.index(splitIdx, offsetBy: -overlapStep, limitedBy: buffer.startIndex) ?? splitIdx
                buffer = String(buffer[restStart...])
                bufferBreadcrumb = formatBreadcrumb(headingStack)
            }
        }
        if !buffer.isEmpty && chunks.count < maxChunks {
            flushBuffer(keepOverlap: false)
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

    /// 保留 Markdown `#` 标题层级与表格结构，供标题感知切片和文档大纲提取使用。
    static func extractMarkdown(_ url: URL, limit: Int = maxDocumentTextLength) -> String? {
        guard let raw = extractPlainText(url, ext: "md", limit: limit) else { return nil }
        let cleaned = raw
            .components(separatedBy: .newlines)
            .map { line -> String in
                var l = line
                if l.hasPrefix("#") {
                    // 规范化标题空格，保留层级 `#`..`######`。
                    let hashes = l.prefix { $0 == "#" }
                    let rest = l.dropFirst(hashes.count).trimmingCharacters(in: .whitespaces)
                    return rest.isEmpty ? "" : "\(hashes) \(rest)"
                }
                l = l.replacingOccurrences(of: "**", with: "")
                l = l.replacingOccurrences(of: "`", with: "")
                return l
            }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
        return cleaned.isEmpty ? nil : String(cleaned.prefix(limit))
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
        var ocrPagesUsed = 0
        let processInfo = ProcessInfo.processInfo
        let allowOCR = !processInfo.isLowPowerModeEnabled
            && processInfo.thermalState.rawValue < ProcessInfo.ThermalState.serious.rawValue

        for i in 0..<min(doc.pageCount, maxPDFPages) {
            if Task.isCancelled { break }
            guard let page = doc.page(at: i) else { continue }
            var pageText = cleanTOCLeaderDots(page.string ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            // 扫描页或纯图片页：字符过少时尝试用本地 Vision OCR 补齐文字。
            if pageText.count < 20 && allowOCR && ocrPagesUsed < maxPDFOCRPages {
                if let ocrText = recognizePDFPage(page), !ocrText.isEmpty {
                    pageText = pageText.isEmpty ? ocrText : (pageText + "\n" + ocrText)
                    ocrPagesUsed += 1
                }
            }
            guard !pageText.isEmpty else { continue }
            chunks.append(pageText)
            totalChars += pageText.count + 1
            if totalChars >= limit { break }
        }
        let merged = normalizeExtractedText(chunks.joined(separator: "\n"), limit: limit)
        return merged.isEmpty ? nil : merged
    }

    /// 将单个 PDF 页面渲染为白底位图（最大边 ≤ 1600px）并复用独立 Vision OCR 通道识别文字。
    private static func recognizePDFPage(_ page: PDFPage) -> String? {
        autoreleasepool {
            let bounds = page.bounds(for: .mediaBox)
            guard bounds.width > 1, bounds.height > 1 else { return nil }
            let maxSide: CGFloat = 1600
            let scale = min(2.0, maxSide / max(bounds.width, bounds.height))
            let width = max(1, Int((bounds.width * scale).rounded()))
            let height = max(1, Int((bounds.height * scale).rounded()))
            guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
                  let ctx = CGContext(
                    data: nil,
                    width: width,
                    height: height,
                    bitsPerComponent: 8,
                    bytesPerRow: 0,
                    space: colorSpace,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                  ) else {
                return nil
            }
            ctx.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
            ctx.scaleBy(x: scale, y: scale)
            ctx.translateBy(x: -bounds.origin.x, y: -bounds.origin.y)
            page.draw(with: .mediaBox, to: ctx)
            guard let cgImage = ctx.makeImage() else { return nil }
            let recognized = try? ScreenMemoryVisionOCR.analyzer.recognizeFrame(cgImage)
            return recognized?.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    /// 解析 DOCX `word/document.xml`，保留标题层级（`#`..`###`）与表格单元格分隔（` | `）。
    static func parseDocxXML(_ xml: String, limit: Int = maxDocumentTextLength) -> String {
        // 先将表格行/单元格标记转为显式分隔符，防止表格文字粘连成一团。
        var structured = xml
            .replacingOccurrences(of: "</w:tc>", with: "\u{001F} | \u{001F}")
            .replacingOccurrences(of: "</w:tr>", with: "\n")

        // 逐段提取 <w:p ...>...</w:p> 中的标题样式与正文。
        var outputLines: [String] = []
        let paragraphPattern = try? NSRegularExpression(pattern: #"<w:p(?:\s[^>]*)?>([\s\S]*?)</w:p>"#)
        let stylePattern = try? NSRegularExpression(pattern: #"<w:pStyle\b[^>]*w:val="([^"]+)""#)

        let nsStructured = structured as NSString
        let fullRange = NSRange(location: 0, length: nsStructured.length)

        if let matches = paragraphPattern?.matches(in: structured, range: fullRange), !matches.isEmpty {
            var lastEnd = 0
            for match in matches {
                let gapRange = NSRange(location: lastEnd, length: max(0, match.range.location - lastEnd))
                if gapRange.length > 0 {
                    let gap = nsStructured.substring(with: gapRange)
                    // 先判断是否跨表格单元格（XML 源文件中 `</w:tc>` 与 `<w:tc>` 之间常带缩进换行）。
                    if gap.contains("\u{001F} | \u{001F}") {
                        outputLines.append(" | ")
                    } else if gap.contains("\n") {
                        outputLines.append("\n")
                    }
                }
                let pBody = nsStructured.substring(with: match.range(at: 1))
                var headingLevel: Int?
                if let sMatch = stylePattern?.firstMatch(in: pBody, range: NSRange(location: 0, length: (pBody as NSString).length)) {
                    let rawStyle = (pBody as NSString).substring(with: sMatch.range(at: 1)).lowercased()
                    headingLevel = docxHeadingLevel(from: rawStyle)
                }
                let text = stripXMLTags(pBody.replacingOccurrences(of: "\u{001F}", with: ""))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty {
                    if let level = headingLevel {
                        outputLines.append(String(repeating: "#", count: min(6, level)) + " " + text + "\n")
                    } else {
                        outputLines.append(text)
                        // 普通段落后补换行；表格单元格内由后面的 ` | ` 连接。
                        let endPos = match.range.location + match.range.length
                        let lookaheadLen = min(24, nsStructured.length - endPos)
                        let tail = lookaheadLen > 0 ? nsStructured.substring(with: NSRange(location: endPos, length: lookaheadLen)) : ""
                        if !tail.contains("\u{001F} | \u{001F}") {
                            outputLines.append("\n")
                        }
                    }
                }
                lastEnd = match.range.location + match.range.length
            }
            let merged = outputLines.joined()
                .replacingOccurrences(of: " | \n", with: "\n")
                .replacingOccurrences(of: "\n | ", with: "\n")
            return normalizeExtractedText(merged, limit: limit)
        }

        structured = structured
            .replacingOccurrences(of: "</w:p>", with: "\n")
            .replacingOccurrences(of: "\u{001F}", with: "")
        return normalizeExtractedText(stripXMLTags(structured), limit: limit)
    }

    private static func docxHeadingLevel(from lowerStyle: String) -> Int? {
        if lowerStyle == "title" { return 1 }
        if lowerStyle == "subtitle" { return 2 }
        if lowerStyle.hasPrefix("heading") {
            let digits = lowerStyle.dropFirst("heading".count).trimmingCharacters(in: .whitespaces)
            if let num = Int(digits), (1...6).contains(num) { return num }
        }
        if lowerStyle.hasPrefix("标题") {
            let digits = lowerStyle.dropFirst("标题".count).trimmingCharacters(in: .whitespaces)
            if let num = Int(digits), (1...6).contains(num) { return num }
        }
        if let num = Int(lowerStyle), (1...6).contains(num) { return num }
        return nil
    }

    static func extractDocx(_ url: URL, limit: Int = maxDocumentTextLength) -> String? {
        guard let xml = unzipEntry(entry: "word/document.xml", from: url) else { return nil }
        let parsed = parseDocxXML(xml, limit: limit)
        return parsed.isEmpty ? nil : parsed
    }

    /// 解析 XLSX `xl/sharedStrings.xml`，按 `<si>` 合并富文本片段并解码 XML 实体。
    static func parseXlsxSharedStrings(_ xml: String) -> [String] {
        var strings: [String] = []
        guard let siRegex = try? NSRegularExpression(pattern: #"<si(?:\s[^>]*)?>([\s\S]*?)</si>"#),
              let tRegex = try? NSRegularExpression(pattern: #"<t(?:\s[^>]*)?>([\s\S]*?)</t>"#) else {
            return strings
        }
        let nsXML = xml as NSString
        for siMatch in siRegex.matches(in: xml, range: NSRange(location: 0, length: nsXML.length)) {
            let siBody = nsXML.substring(with: siMatch.range(at: 1))
            let nsSi = siBody as NSString
            var parts: [String] = []
            for tMatch in tRegex.matches(in: siBody, range: NSRange(location: 0, length: nsSi.length)) {
                parts.append(decodeXMLEntities(nsSi.substring(with: tMatch.range(at: 1))))
            }
            strings.append(parts.joined())
        }
        return strings
    }

    /// 解析单个 XLSX 工作表 XML，将表格行序列化为 `表头: 值 | ...` 结构化文本。
    static func parseXlsxSheetXML(_ xml: String, sharedStrings: [String], sheetTitle: String) -> String {
        guard let rowRegex = try? NSRegularExpression(pattern: #"<row\b[^>]*>([\s\S]*?)</row>"#),
              let cellRegex = try? NSRegularExpression(pattern: #"<c\b([^>]*?)(?:/>|>([\s\S]*?)</c>)"#),
              let valueRegex = try? NSRegularExpression(pattern: #"<v(?:\s[^>]*)?>([\s\S]*?)</v>"#),
              let inlineTRegex = try? NSRegularExpression(pattern: #"<t(?:\s[^>]*)?>([\s\S]*?)</t>"#),
              let typeAttrRegex = try? NSRegularExpression(pattern: #"\bt="([^"]+)""#),
              let refAttrRegex = try? NSRegularExpression(pattern: #"\br="([A-Z]+)\d+""#) else {
            return ""
        }

        func columnIndex(from letters: String) -> Int {
            var col = 0
            for scalar in letters.uppercased().unicodeScalars {
                guard scalar.value >= 65 && scalar.value <= 90 else { break }
                col = col * 26 + Int(scalar.value - 64)
            }
            return max(0, col - 1)
        }

        var rows: [[(col: Int, value: String)]] = []
        let nsXML = xml as NSString
        for rowMatch in rowRegex.matches(in: xml, range: NSRange(location: 0, length: nsXML.length)) {
            let rowBody = nsXML.substring(with: rowMatch.range(at: 1))
            let nsRow = rowBody as NSString
            var cells: [(col: Int, value: String)] = []
            var fallbackCol = 0

            for cellMatch in cellRegex.matches(in: rowBody, range: NSRange(location: 0, length: nsRow.length)) {
                let attrs = nsRow.substring(with: cellMatch.range(at: 1))
                let nsAttrs = attrs as NSString
                let cellBodyRange = cellMatch.range(at: 2)
                guard cellBodyRange.location != NSNotFound else {
                    fallbackCol += 1
                    continue
                }
                let cellBody = nsRow.substring(with: cellBodyRange)
                let nsBody = cellBody as NSString

                var colIdx = fallbackCol
                if let rMatch = refAttrRegex.firstMatch(in: attrs, range: NSRange(location: 0, length: nsAttrs.length)) {
                    colIdx = columnIndex(from: nsAttrs.substring(with: rMatch.range(at: 1)))
                }
                fallbackCol = colIdx + 1

                var cellType = ""
                if let tMatch = typeAttrRegex.firstMatch(in: attrs, range: NSRange(location: 0, length: nsAttrs.length)) {
                    cellType = nsAttrs.substring(with: tMatch.range(at: 1))
                }

                var text = ""
                if cellType == "s",
                   let vMatch = valueRegex.firstMatch(in: cellBody, range: NSRange(location: 0, length: nsBody.length)),
                   let idx = Int(nsBody.substring(with: vMatch.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)),
                   sharedStrings.indices.contains(idx) {
                    text = sharedStrings[idx]
                } else if cellType == "inlineStr" {
                    var parts: [String] = []
                    for tMatch in inlineTRegex.matches(in: cellBody, range: NSRange(location: 0, length: nsBody.length)) {
                        parts.append(decodeXMLEntities(nsBody.substring(with: tMatch.range(at: 1))))
                    }
                    text = parts.joined()
                } else if let vMatch = valueRegex.firstMatch(in: cellBody, range: NSRange(location: 0, length: nsBody.length)) {
                    text = decodeXMLEntities(nsBody.substring(with: vMatch.range(at: 1)))
                }
                let cleaned = text.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleaned.isEmpty {
                    cells.append((col: colIdx, value: cleaned))
                }
            }
            if !cells.isEmpty {
                rows.append(cells)
            }
        }

        guard !rows.isEmpty else { return "" }

        // 判断首行是否像表头：列数 2..24 且大部分非纯数字。
        let firstRow = rows[0]
        let nonNumericCount = firstRow.filter { Double($0.value) == nil }.count
        let hasHeader = firstRow.count >= 2 && firstRow.count <= 24 && nonNumericCount * 2 >= firstRow.count
        var headerMap: [Int: String] = [:]
        var dataRows = rows
        if hasHeader {
            for cell in firstRow {
                headerMap[cell.col] = cell.value
            }
            dataRows = Array(rows.dropFirst())
        }

        var lines: [String] = ["## \(sheetTitle)"]
        if hasHeader {
            lines.append(firstRow.map(\.value).joined(separator: " | "))
        }
        for row in dataRows {
            let formatted = row.map { cell -> String in
                if let header = headerMap[cell.col], !header.isEmpty {
                    return "\(header): \(cell.value)"
                }
                return cell.value
            }.joined(separator: " | ")
            if !formatted.isEmpty {
                lines.append(formatted)
            }
        }
        return lines.joined(separator: "\n")
    }

    static func extractXlsx(_ url: URL, limit: Int = maxDocumentTextLength) -> String? {
        guard FileManager.default.fileExists(atPath: "/usr/bin/unzip") else { return nil }
        let sharedStrings: [String]
        if let ssXML = unzipEntry(entry: "xl/sharedStrings.xml", from: url) {
            sharedStrings = parseXlsxSharedStrings(ssXML)
        } else {
            sharedStrings = []
        }

        let listResult = ProcessRunner.run(
            executablePath: "/usr/bin/unzip",
            arguments: ["-Z1", url.path],
            timeout: 10
        )
        if !listResult.timedOut, listResult.exitCode == 0 {
            let sheetEntries = listResult.stdoutString
                .components(separatedBy: .newlines)
                .filter { $0.range(of: #"^xl/worksheets/sheet[0-9]+\.xml$"#, options: .regularExpression) != nil }
                .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
                .prefix(20)
            if !sheetEntries.isEmpty {
                var sections: [String] = []
                var totalChars = 0
                for (idx, entry) in sheetEntries.enumerated() {
                    if Task.isCancelled { break }
                    guard let sheetXML = unzipEntry(entry: entry, from: url) else { continue }
                    let section = parseXlsxSheetXML(sheetXML, sharedStrings: sharedStrings, sheetTitle: "工作表 \(idx + 1)")
                    if !section.isEmpty {
                        sections.append(section)
                        totalChars += section.count + 1
                    }
                    if totalChars >= limit { break }
                }
                let merged = normalizeExtractedText(sections.joined(separator: "\n\n"), limit: limit)
                if !merged.isEmpty { return merged }
            }
        }

        // 回退：无法列出工作表时沿用 sharedStrings 列表提取。
        guard !sharedStrings.isEmpty else { return nil }
        return normalizeExtractedText(sharedStrings.joined(separator: "\n"), limit: limit)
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

    private static func decodeXMLEntities(_ text: String) -> String {
        var result = text
        for (entity, char) in [("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&apos;", "'")] {
            result = result.replacingOccurrences(of: entity, with: char)
        }
        return result
    }

    private static func stripXMLTags(_ xml: String) -> String {
        let stripped = xml.replacingOccurrences(of: #"<[^>]*>"#, with: "", options: .regularExpression)
        return decodeXMLEntities(stripped)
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
