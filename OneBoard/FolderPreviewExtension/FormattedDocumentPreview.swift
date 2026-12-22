import AppKit
import UniformTypeIdentifiers
import Foundation

enum FormattedDocumentKind: String, Sendable {
    case markdown
    case json
    case yaml
    case toml
    case xml
    case csv
    case tsv
    case html
    case code

    var badgeTitle: String {
        switch self {
        case .markdown: return "Markdown"
        case .json: return "JSON"
        case .yaml: return "YAML"
        case .toml: return "TOML"
        case .xml: return "XML"
        case .csv: return "CSV"
        case .tsv: return "TSV"
        case .html: return "HTML"
        case .code: return "Code"
        }
    }

    static func detect(url: URL) -> FormattedDocumentKind? {
        let ext = url.pathExtension.lowercased()
        let name = url.lastPathComponent.lowercased()
        switch ext {
        case "md", "markdown", "mdx": return .markdown
        case "json", "jsonc", "jsonl": return .json
        case "yaml", "yml": return .yaml
        case "toml": return .toml
        case "xml", "plist", "svg", "xcconfig", "entitlements": return .xml
        case "csv": return .csv
        case "tsv": return .tsv
        case "html", "htm": return .html
        case "swift", "ts", "tsx", "js", "jsx", "mjs", "cjs", "py", "go", "rs",
             "sh", "zsh", "bash", "sql", "css", "scss", "less", "java", "kt",
             "c", "h", "cpp", "hpp", "m", "mm", "rb", "php", "lua", "r", "dart":
            return .code
        default:
            if ["dockerfile", "makefile", "rakefile", "gemfile", "podfile"].contains(name) {
                return .code
            }
            return nil
        }
    }
}

enum FormattedDocumentRenderer {
    static let maxReadBytes = 2 * 1024 * 1024
    static let truncatedPreviewBytes = 512 * 1024

    struct LoadedDocument: Sendable {
        let url: URL
        let kind: FormattedDocumentKind
        let text: String
        let metaSummary: String
        let isTruncated: Bool
    }

    struct ThemePalette {
        let text: NSColor
        let muted: NSColor
        let surface: NSColor
        let border: NSColor
        let accent: NSColor
        let keyword: NSColor
        let string: NSColor
        let number: NSColor
        let key: NSColor
        let comment: NSColor
        let codeBackground: NSColor
        let quoteBar: NSColor

        @MainActor
        static func current(for appearance: NSAppearance) -> ThemePalette {
            var isDark = false
            appearance.performAsCurrentDrawingAppearance {
                isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            }
            if isDark {
                return ThemePalette(
                    text: NSColor(white: 0.94, alpha: 1),
                    muted: NSColor(white: 0.64, alpha: 1),
                    surface: NSColor(white: 0.19, alpha: 1),
                    border: NSColor.white.withAlphaComponent(0.14),
                    accent: NSColor(red: 0.38, green: 0.65, blue: 0.98, alpha: 1),
                    keyword: NSColor(red: 0.76, green: 0.54, blue: 0.98, alpha: 1),
                    string: NSColor(red: 0.25, green: 0.84, blue: 0.75, alpha: 1),
                    number: NSColor(red: 0.98, green: 0.75, blue: 0.26, alpha: 1),
                    key: NSColor(red: 0.42, green: 0.70, blue: 0.99, alpha: 1),
                    comment: NSColor(white: 0.56, alpha: 1),
                    codeBackground: NSColor(white: 0.16, alpha: 1),
                    quoteBar: NSColor(red: 0.38, green: 0.65, blue: 0.98, alpha: 0.55)
                )
            } else {
                return ThemePalette(
                    text: NSColor(white: 0.11, alpha: 1),
                    muted: NSColor(white: 0.43, alpha: 1),
                    surface: NSColor(white: 0.95, alpha: 1),
                    border: NSColor.black.withAlphaComponent(0.12),
                    accent: NSColor(red: 0.15, green: 0.39, blue: 0.92, alpha: 1),
                    keyword: NSColor(red: 0.58, green: 0.20, blue: 0.92, alpha: 1),
                    string: NSColor(red: 0.05, green: 0.58, blue: 0.53, alpha: 1),
                    number: NSColor(red: 0.85, green: 0.47, blue: 0.02, alpha: 1),
                    key: NSColor(red: 0.15, green: 0.39, blue: 0.92, alpha: 1),
                    comment: NSColor(white: 0.45, alpha: 1),
                    codeBackground: NSColor(white: 0.96, alpha: 1),
                    quoteBar: NSColor(red: 0.15, green: 0.39, blue: 0.92, alpha: 0.45)
                )
            }
        }
    }

    static func loadDocument(url: URL, kind: FormattedDocumentKind) -> LoadedDocument {
        let sizeBytes = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        let isTruncated = sizeBytes > maxReadBytes
        let rawData: Data
        if isTruncated, let handle = try? FileHandle(forReadingFrom: url) {
            defer { try? handle.close() }
            rawData = (try? handle.read(upToCount: truncatedPreviewBytes)) ?? Data()
        } else {
            rawData = (try? Data(contentsOf: url, options: [.mappedIfSafe])) ?? Data()
        }

        let text = String(data: rawData, encoding: .utf8)
            ?? String(data: rawData, encoding: .isoLatin1)
            ?? ""
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).count
        let formattedSize = ByteCountFormatter.string(fromByteCount: Int64(max(0, sizeBytes)), countStyle: .file)
        let meta = "\(formattedSize) · \(lines) \(docTr("行"))"
        return LoadedDocument(url: url, kind: kind, text: text, metaSummary: meta, isTruncated: isTruncated)
    }

    @MainActor
    static func renderAttributed(
        _ doc: LoadedDocument,
        showingSource: Bool,
        appearance: NSAppearance
    ) -> NSAttributedString {
        let palette = ThemePalette.current(for: appearance)
        let result = NSMutableAttributedString()

        if doc.isTruncated {
            let noticePara = NSMutableParagraphStyle()
            noticePara.paragraphSpacing = 12
            let notice = NSAttributedString(
                string: "\(docTr("文件较大，已截取前 512 KB 预览"))\n",
                attributes: [
                    .font: NSFont.systemFont(ofSize: 11.5, weight: .medium),
                    .foregroundColor: palette.accent,
                    .backgroundColor: palette.accent.withAlphaComponent(0.10),
                    .paragraphStyle: noticePara,
                ]
            )
            result.append(notice)
        }

        if showingSource {
            result.append(renderNumberedSource(doc.text, palette: palette))
            return result
        }

        switch doc.kind {
        case .markdown:
            result.append(renderMarkdown(doc.text, palette: palette))
        case .json:
            result.append(renderJSON(doc.text, palette: palette))
        case .yaml, .toml:
            result.append(renderKeyValueDoc(doc.text, palette: palette))
        case .xml:
            result.append(renderCodeBlock(doc.text, language: "xml", palette: palette))
        case .csv:
            result.append(renderDelimitedTable(doc.text, delimiter: ",", palette: palette))
        case .tsv:
            result.append(renderDelimitedTable(doc.text, delimiter: "\t", palette: palette))
        case .html:
            result.append(renderReadableHTML(doc.text, palette: palette))
        case .code:
            result.append(renderCodeBlock(doc.text, language: doc.url.pathExtension.lowercased(), palette: palette))
        }
        return result
    }

    // MARK: - Markdown

    private static func renderMarkdown(_ source: String, palette: ThemePalette) -> NSAttributedString {
        let normalized = source.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.components(separatedBy: "\n")
        let out = NSMutableAttributedString()
        var i = 0

        while i < lines.count {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.isEmpty {
                i += 1
                continue
            }

            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                let fence = String(trimmed.prefix(3))
                let lang = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                var codeLines: [String] = []
                i += 1
                while i < lines.count && !lines[i].trimmingCharacters(in: .whitespaces).hasPrefix(fence) {
                    codeLines.append(lines[i])
                    i += 1
                }
                i += 1
                out.append(renderCodeBlock(codeLines.joined(separator: "\n"), language: lang, palette: palette))
                continue
            }

            if trimmed == "---" || trimmed == "***" || trimmed == "___" {
                let para = NSMutableParagraphStyle()
                para.paragraphSpacing = 10
                para.paragraphSpacingBefore = 6
                out.append(NSAttributedString(
                    string: "────────────────────────────────────────\n",
                    attributes: [
                        .font: NSFont.monospacedSystemFont(ofSize: 10, weight: .regular),
                        .foregroundColor: palette.border,
                        .paragraphStyle: para,
                    ]
                ))
                i += 1
                continue
            }

            if let heading = parseHeading(trimmed) {
                let sizes: [CGFloat] = [21, 17.5, 15, 13.5, 12.5, 12]
                let size = sizes[min(max(heading.level - 1, 0), sizes.count - 1)]
                let para = NSMutableParagraphStyle()
                para.paragraphSpacingBefore = heading.level <= 2 ? 14 : 10
                para.paragraphSpacing = 6
                para.lineSpacing = 3
                let baseFont = NSFont.systemFont(ofSize: size, weight: heading.level <= 2 ? .bold : .semibold)
                let attr = NSMutableAttributedString(attributedString: renderInlineMarkdown(heading.text, baseFont: baseFont, textColor: palette.text, palette: palette))
                attr.addAttribute(.paragraphStyle, value: para, range: NSRange(location: 0, length: attr.length))
                attr.append(NSAttributedString(string: "\n", attributes: [.font: baseFont, .paragraphStyle: para]))
                out.append(attr)
                i += 1
                continue
            }

            if trimmed.hasPrefix(">") {
                var quoteLines: [String] = []
                while i < lines.count, lines[i].trimmingCharacters(in: .whitespaces).hasPrefix(">") {
                    let q = lines[i].trimmingCharacters(in: .whitespaces)
                    quoteLines.append(String(q.dropFirst()).trimmingCharacters(in: .whitespaces))
                    i += 1
                }
                let para = NSMutableParagraphStyle()
                para.headIndent = 14
                para.firstLineHeadIndent = 14
                para.paragraphSpacing = 8
                para.lineSpacing = 4
                let quoteFont = NSFont.systemFont(ofSize: 13)
                for (idx, qLine) in quoteLines.enumerated() {
                    let lineAttr = NSMutableAttributedString(attributedString: renderInlineMarkdown(qLine, baseFont: quoteFont, textColor: palette.muted, palette: palette))
                    lineAttr.insert(NSAttributedString(string: "▎ ", attributes: [.foregroundColor: palette.quoteBar, .font: quoteFont]), at: 0)
                    lineAttr.append(NSAttributedString(string: "\n", attributes: [.font: quoteFont]))
                    lineAttr.addAttribute(.paragraphStyle, value: para, range: NSRange(location: 0, length: lineAttr.length))
                    if idx < quoteLines.count - 1 {
                        let innerPara = NSMutableParagraphStyle()
                        innerPara.headIndent = 14
                        innerPara.firstLineHeadIndent = 14
                        innerPara.lineSpacing = 4
                        innerPara.paragraphSpacing = 3
                        lineAttr.addAttribute(.paragraphStyle, value: innerPara, range: NSRange(location: 0, length: lineAttr.length))
                    }
                    out.append(lineAttr)
                }
                continue
            }

            if i + 1 < lines.count, line.contains("|"), isTableSeparator(lines[i + 1]) {
                let headers = splitMarkdownTableRow(line)
                i += 2
                var rows: [[String]] = []
                while i < lines.count, lines[i].contains("|"), !lines[i].trimmingCharacters(in: .whitespaces).isEmpty {
                    rows.append(splitMarkdownTableRow(lines[i]))
                    i += 1
                }
                out.append(renderTable(headers: headers, rows: rows, palette: palette, parseMarkdownCells: true))
                continue
            }

            if isUnorderedListItem(trimmed) {
                let bodyFont = NSFont.systemFont(ofSize: 13)
                while i < lines.count, isUnorderedListItem(lines[i].trimmingCharacters(in: .whitespaces)) {
                    let itemText = stripUnorderedMarker(lines[i].trimmingCharacters(in: .whitespaces))
                    let prefix: String
                    let content: String
                    if itemText.hasPrefix("[x] ") || itemText.hasPrefix("[X] ") {
                        prefix = "☑ "
                        content = String(itemText.dropFirst(4))
                    } else if itemText.hasPrefix("[ ] ") {
                        prefix = "☐ "
                        content = String(itemText.dropFirst(4))
                    } else {
                        prefix = "• "
                        content = itemText
                    }
                    let para = NSMutableParagraphStyle()
                    para.headIndent = 18
                    para.firstLineHeadIndent = 6
                    para.paragraphSpacing = 4
                    para.lineSpacing = 3.5
                    let lineAttr = NSMutableAttributedString(string: prefix, attributes: [.font: bodyFont, .foregroundColor: palette.accent])
                    lineAttr.append(renderInlineMarkdown(content, baseFont: bodyFont, textColor: palette.text, palette: palette))
                    lineAttr.append(NSAttributedString(string: "\n", attributes: [.font: bodyFont]))
                    lineAttr.addAttribute(.paragraphStyle, value: para, range: NSRange(location: 0, length: lineAttr.length))
                    out.append(lineAttr)
                    i += 1
                }
                appendVerticalSpacer(to: out, height: 4)
                continue
            }

            if isOrderedListItem(trimmed) {
                let bodyFont = NSFont.systemFont(ofSize: 13)
                var number = 1
                while i < lines.count, isOrderedListItem(lines[i].trimmingCharacters(in: .whitespaces)) {
                    let itemText = stripOrderedMarker(lines[i].trimmingCharacters(in: .whitespaces))
                    let para = NSMutableParagraphStyle()
                    para.headIndent = 20
                    para.firstLineHeadIndent = 4
                    para.paragraphSpacing = 4
                    para.lineSpacing = 3.5
                    let lineAttr = NSMutableAttributedString(string: "\(number). ", attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .medium), .foregroundColor: palette.muted])
                    lineAttr.append(renderInlineMarkdown(itemText, baseFont: bodyFont, textColor: palette.text, palette: palette))
                    lineAttr.append(NSAttributedString(string: "\n", attributes: [.font: bodyFont]))
                    lineAttr.addAttribute(.paragraphStyle, value: para, range: NSRange(location: 0, length: lineAttr.length))
                    out.append(lineAttr)
                    number += 1
                    i += 1
                }
                appendVerticalSpacer(to: out, height: 4)
                continue
            }

            var paraLines: [String] = []
            while i < lines.count {
                let cur = lines[i]
                let curTrimmed = cur.trimmingCharacters(in: .whitespaces)
                if curTrimmed.isEmpty || curTrimmed.hasPrefix("```") || curTrimmed.hasPrefix("~~~")
                    || parseHeading(curTrimmed) != nil || curTrimmed.hasPrefix(">")
                    || isUnorderedListItem(curTrimmed) || isOrderedListItem(curTrimmed) {
                    break
                }
                if i + 1 < lines.count, cur.contains("|"), isTableSeparator(lines[i + 1]) {
                    break
                }
                paraLines.append(curTrimmed)
                i += 1
            }
            let bodyFont = NSFont.systemFont(ofSize: 13)
            let para = NSMutableParagraphStyle()
            para.paragraphSpacing = 9
            para.lineSpacing = 4.5
            let joined = paraLines.joined(separator: " ")
            let attr = NSMutableAttributedString(attributedString: renderInlineMarkdown(joined, baseFont: bodyFont, textColor: palette.text, palette: palette))
            attr.append(NSAttributedString(string: "\n", attributes: [.font: bodyFont]))
            attr.addAttribute(.paragraphStyle, value: para, range: NSRange(location: 0, length: attr.length))
            out.append(attr)
        }

        return out
    }

    private static func appendVerticalSpacer(to target: NSMutableAttributedString, height: CGFloat) {
        let para = NSMutableParagraphStyle()
        para.minimumLineHeight = height
        para.maximumLineHeight = height
        target.append(NSAttributedString(string: "\n", attributes: [.font: NSFont.systemFont(ofSize: 2), .paragraphStyle: para]))
    }

    private static func parseHeading(_ line: String) -> (level: Int, text: String)? {
        var count = 0
        for ch in line {
            if ch == "#" { count += 1 } else { break }
        }
        guard (1...6).contains(count), line.dropFirst(count).first == " " else { return nil }
        return (count, String(line.dropFirst(count + 1)).trimmingCharacters(in: .whitespaces))
    }

    private static func isTableSeparator(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.contains("-") && trimmed.contains("|") else { return false }
        let allowed = CharacterSet(charactersIn: "|-: ")
        return trimmed.unicodeScalars.allSatisfy { allowed.contains($0) }
    }

    private static func splitMarkdownTableRow(_ line: String) -> [String] {
        var s = line.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("|") { s.removeFirst() }
        if s.hasSuffix("|") { s.removeLast() }
        return s.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
    }

    private static func isUnorderedListItem(_ line: String) -> Bool {
        line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("+ ")
    }

    private static func stripUnorderedMarker(_ line: String) -> String {
        String(line.dropFirst(2))
    }

    private static func isOrderedListItem(_ line: String) -> Bool {
        line.range(of: #"^\d+\.\s+"#, options: .regularExpression) != nil
    }

    private static func stripOrderedMarker(_ line: String) -> String {
        line.replacingOccurrences(of: #"^\d+\.\s+"#, with: "", options: .regularExpression)
    }

    private static func renderInlineMarkdown(
        _ raw: String,
        baseFont: NSFont,
        textColor: NSColor,
        palette: ThemePalette
    ) -> NSAttributedString {
        let out = NSMutableAttributedString(string: raw, attributes: [
            .font: baseFont,
            .foregroundColor: textColor,
        ])
        let monoFont = NSFont.monospacedSystemFont(ofSize: max(11, baseFont.pointSize - 1), weight: .regular)
        let boldFont = NSFontManager.shared.convert(baseFont, toHaveTrait: .boldFontMask)
        let italicFont = NSFontManager.shared.convert(baseFont, toHaveTrait: .italicFontMask)

        // Images ![alt](src) -> [alt]
        applyRegexReplacement(out, pattern: #"!\[([^\]]*)\]\(([^)\s]+)\)"#) { groups in
            let label = groups[1].isEmpty ? groups[2] : groups[1]
            return NSAttributedString(string: "[\(label)]", attributes: [
                .font: baseFont,
                .foregroundColor: palette.muted,
                .backgroundColor: palette.surface,
            ])
        }

        // Links [label](url)
        applyRegexReplacement(out, pattern: #"\[([^\]]+)\]\(([^)]+)\)"#) { groups in
            NSAttributedString(string: groups[1], attributes: [
                .font: baseFont,
                .foregroundColor: palette.accent,
                .underlineStyle: NSUnderlineStyle.single.rawValue,
                .toolTip: groups[2],
            ])
        }

        // Inline code `code`
        applyRegexReplacement(out, pattern: #"`([^`]+)`"#) { groups in
            NSAttributedString(string: " \(groups[1]) ", attributes: [
                .font: monoFont,
                .foregroundColor: palette.text,
                .backgroundColor: palette.surface,
            ])
        }

        // Bold **text**
        applyRegexReplacement(out, pattern: #"\*\*([^*]+)\*\*"#) { groups in
            NSAttributedString(string: groups[1], attributes: [
                .font: boldFont,
                .foregroundColor: textColor,
            ])
        }

        // Italic *text*
        applyRegexReplacement(out, pattern: #"\*([^*]+)\*"#) { groups in
            NSAttributedString(string: groups[1], attributes: [
                .font: italicFont,
                .foregroundColor: textColor,
            ])
        }

        // Strikethrough ~~text~~
        applyRegexReplacement(out, pattern: #"~~([^~]+)~~"#) { groups in
            NSAttributedString(string: groups[1], attributes: [
                .font: baseFont,
                .foregroundColor: palette.muted,
                .strikethroughStyle: NSUnderlineStyle.single.rawValue,
            ])
        }

        return out
    }

    private static func applyRegexReplacement(
        _ target: NSMutableAttributedString,
        pattern: String,
        replacement: ([String]) -> NSAttributedString
    ) {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return }
        let str = target.string as NSString
        let matches = regex.matches(in: target.string, range: NSRange(location: 0, length: str.length))
        for match in matches.reversed() {
            var groups: [String] = []
            for idx in 0..<match.numberOfRanges {
                let r = match.range(at: idx)
                groups.append(r.location != NSNotFound ? str.substring(with: r) : "")
            }
            target.replaceCharacters(in: match.range, with: replacement(groups))
        }
    }

    // MARK: - 表格渲染（NSTextTable）

    private static func renderTable(
        headers: [String],
        rows: [[String]],
        palette: ThemePalette,
        parseMarkdownCells: Bool
    ) -> NSAttributedString {
        let columnCount = max(headers.count, rows.map(\.count).max() ?? 0)
        guard columnCount > 0 else { return NSAttributedString() }

        let table = NSTextTable()
        table.numberOfColumns = columnCount
        table.collapsesBorders = true
        table.hidesEmptyCells = false

        let out = NSMutableAttributedString()
        let headerFont = NSFont.systemFont(ofSize: 12, weight: .semibold)
        let cellFont = NSFont.systemFont(ofSize: 12)

        func appendRow(_ cells: [String], rowIndex: Int, isHeader: Bool) {
            for col in 0..<columnCount {
                let rawCell = col < cells.count ? cells[col] : ""
                let block = NSTextTableBlock(table: table, startingRow: rowIndex, rowSpan: 1, startingColumn: col, columnSpan: 1)
                block.backgroundColor = isHeader ? palette.surface : (rowIndex % 2 == 0 ? palette.codeBackground.withAlphaComponent(0.55) : .clear)
                block.setBorderColor(palette.border)
                block.setWidth(0.75, type: .absoluteValueType, for: .border)
                block.setWidth(7, type: .absoluteValueType, for: .padding, edge: .minX)
                block.setWidth(7, type: .absoluteValueType, for: .padding, edge: .maxX)
                block.setWidth(5, type: .absoluteValueType, for: .padding, edge: .minY)
                block.setWidth(5, type: .absoluteValueType, for: .padding, edge: .maxY)

                let para = NSMutableParagraphStyle()
                para.textBlocks = [block]
                para.lineSpacing = 2.5

                let cellAttr: NSMutableAttributedString
                if parseMarkdownCells {
                    cellAttr = NSMutableAttributedString(attributedString: renderInlineMarkdown(
                        rawCell,
                        baseFont: isHeader ? headerFont : cellFont,
                        textColor: palette.text,
                        palette: palette
                    ))
                } else {
                    cellAttr = NSMutableAttributedString(string: rawCell, attributes: [
                        .font: isHeader ? headerFont : cellFont,
                        .foregroundColor: palette.text,
                    ])
                }
                cellAttr.append(NSAttributedString(string: "\n", attributes: [.font: cellFont]))
                cellAttr.addAttribute(.paragraphStyle, value: para, range: NSRange(location: 0, length: cellAttr.length))
                out.append(cellAttr)
            }
        }

        appendRow(headers, rowIndex: 0, isHeader: true)
        for (idx, row) in rows.prefix(300).enumerated() {
            appendRow(row, rowIndex: idx + 1, isHeader: false)
        }
        appendVerticalSpacer(to: out, height: 8)
        return out
    }

    // MARK: - JSON / YAML / TOML / CSV / HTML / Code

    private static func renderJSON(_ raw: String, palette: ThemePalette) -> NSAttributedString {
        guard let data = raw.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]),
              let pretty = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys, .fragmentsAllowed]),
              let formatted = String(data: pretty, encoding: .utf8) else {
            return renderCodeBlock(raw, language: "json", palette: palette)
        }
        return renderCodeBlock(formatted, language: "json", palette: palette)
    }

    private static func renderKeyValueDoc(_ raw: String, palette: ThemePalette) -> NSAttributedString {
        let normalized = raw.replacingOccurrences(of: "\r\n", with: "\n")
        let lines = normalized.components(separatedBy: "\n")
        let font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        let para = NSMutableParagraphStyle()
        para.lineSpacing = 4
        let out = NSMutableAttributedString()

        for (idx, line) in lines.enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let suffix = idx == lines.count - 1 ? "\n" : "\n"
            if trimmed.hasPrefix("#") {
                out.append(NSAttributedString(string: line + suffix, attributes: [.font: font, .foregroundColor: palette.comment, .paragraphStyle: para]))
            } else if trimmed.hasPrefix("[") && trimmed.hasSuffix("]") {
                out.append(NSAttributedString(string: line + suffix, attributes: [.font: NSFont.monospacedSystemFont(ofSize: 12, weight: .semibold), .foregroundColor: palette.keyword, .paragraphStyle: para]))
            } else if let sep = line.firstIndex(where: { $0 == ":" || $0 == "=" }) {
                let keyPart = String(line[..<sep])
                let sepChar = String(line[sep])
                let valPart = String(line[line.index(after: sep)...])
                out.append(NSAttributedString(string: keyPart, attributes: [.font: font, .foregroundColor: palette.key, .paragraphStyle: para]))
                out.append(NSAttributedString(string: sepChar, attributes: [.font: font, .foregroundColor: palette.muted, .paragraphStyle: para]))
                out.append(NSAttributedString(string: valPart + suffix, attributes: [.font: font, .foregroundColor: palette.string, .paragraphStyle: para]))
            } else {
                out.append(NSAttributedString(string: line + suffix, attributes: [.font: font, .foregroundColor: palette.text, .paragraphStyle: para]))
            }
        }
        return out
    }

    private static func renderDelimitedTable(_ raw: String, delimiter: Character, palette: ThemePalette) -> NSAttributedString {
        let rows = parseCSVRows(raw, delimiter: delimiter)
        guard let headers = rows.first else {
            return NSAttributedString(string: docTr("空表格"), attributes: [
                .font: NSFont.systemFont(ofSize: 12.5),
                .foregroundColor: palette.muted,
            ])
        }
        return renderTable(headers: headers, rows: Array(rows.dropFirst()), palette: palette, parseMarkdownCells: false)
    }

    private static func parseCSVRows(_ raw: String, delimiter: Character) -> [[String]] {
        let normalized = raw.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var inQuotes = false
        let chars = Array(normalized)
        var i = 0
        while i < chars.count {
            let ch = chars[i]
            if ch == "\"" {
                if inQuotes, i + 1 < chars.count, chars[i + 1] == "\"" {
                    field.append("\"")
                    i += 1
                } else {
                    inQuotes.toggle()
                }
            } else if ch == delimiter && !inQuotes {
                row.append(field)
                field = ""
            } else if ch == "\n" && !inQuotes {
                row.append(field)
                rows.append(row)
                row = []
                field = ""
            } else {
                field.append(ch)
            }
            i += 1
        }
        if !field.isEmpty || !row.isEmpty {
            row.append(field)
            rows.append(row)
        }
        return rows.filter { !($0.count == 1 && $0[0].isEmpty) }
    }

    private static func renderReadableHTML(_ raw: String, palette: ThemePalette) -> NSAttributedString {
        var cleaned = raw
        for tag in ["script", "style", "noscript"] {
            cleaned = cleaned.replacingOccurrences(
                of: "<\(tag)[^>]*>[\\s\\S]*?</\(tag)>",
                with: "",
                options: [.regularExpression, .caseInsensitive]
            )
        }
        cleaned = cleaned
            .replacingOccurrences(of: "<br\\s*/?>", with: "\n", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: "</(p|div|li|h[1-6]|tr|section|article)>", with: "\n", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&quot;", with: "\"")

        let para = NSMutableParagraphStyle()
        para.lineSpacing = 4.5
        para.paragraphSpacing = 6
        return NSAttributedString(
            string: cleaned.trimmingCharacters(in: .whitespacesAndNewlines) + "\n",
            attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: palette.text, .paragraphStyle: para]
        )
    }

    private static func renderCodeBlock(_ raw: String, language: String, palette: ThemePalette) -> NSAttributedString {
        let out = NSMutableAttributedString()
        let para = NSMutableParagraphStyle()
        para.lineSpacing = 3.5
        para.headIndent = 10
        para.firstLineHeadIndent = 10
        para.tailIndent = -10

        if !language.isEmpty {
            let headerPara = NSMutableParagraphStyle()
            headerPara.paragraphSpacingBefore = 6
            headerPara.paragraphSpacing = 3
            headerPara.firstLineHeadIndent = 10
            out.append(NSAttributedString(
                string: "\(language.uppercased())\n",
                attributes: [
                    .font: NSFont.monospacedSystemFont(ofSize: 10.5, weight: .semibold),
                    .foregroundColor: palette.muted,
                    .backgroundColor: palette.codeBackground,
                    .paragraphStyle: headerPara,
                ]
            ))
        }

        let lines = raw.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        let monoFont = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        for line in lines {
            let highlighted = highlightCodeLine(line, font: monoFont, palette: palette)
            let mutable = NSMutableAttributedString(attributedString: highlighted)
            mutable.append(NSAttributedString(string: "\n", attributes: [.font: monoFont]))
            mutable.addAttributes([
                .backgroundColor: palette.codeBackground,
                .paragraphStyle: para,
            ], range: NSRange(location: 0, length: mutable.length))
            out.append(mutable)
        }
        appendVerticalSpacer(to: out, height: 8)
        return out
    }

    private static func highlightCodeLine(_ raw: String, font: NSFont, palette: ThemePalette) -> NSAttributedString {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("//") || trimmed.hasPrefix("#") || trimmed.hasPrefix("--") {
            return NSAttributedString(string: raw, attributes: [.font: font, .foregroundColor: palette.comment])
        }
        let attr = NSMutableAttributedString(string: raw, attributes: [.font: font, .foregroundColor: palette.text])
        let ns = raw as NSString
        let fullRange = NSRange(location: 0, length: ns.length)

        if let kwRegex = try? NSRegularExpression(pattern: #"\b(func|let|var|struct|class|enum|protocol|extension|import|return|guard|if|else|for|while|switch|case|default|async|await|try|catch|throw|public|private|internal|static|final|const|function|export|def|from|as|true|false|nil|null|SELECT|FROM|WHERE)\b"#) {
            let boldMono = NSFont.monospacedSystemFont(ofSize: font.pointSize, weight: .semibold)
            for match in kwRegex.matches(in: raw, range: fullRange) {
                attr.addAttributes([.foregroundColor: palette.keyword, .font: boldMono], range: match.range)
            }
        }
        if let strRegex = try? NSRegularExpression(pattern: #"("[^"\\]*(?:\\.[^"\\]*)*"|'[^'\\]*(?:\\.[^'\\]*)*')"#) {
            for match in strRegex.matches(in: raw, range: fullRange) {
                attr.addAttributes([.foregroundColor: palette.string, .font: font], range: match.range)
            }
        }
        if let numRegex = try? NSRegularExpression(pattern: #"\b\d+(?:\.\d+)?\b"#) {
            for match in numRegex.matches(in: raw, range: fullRange) {
                attr.addAttributes([.foregroundColor: palette.number], range: match.range)
            }
        }
        return attr
    }

    private static func renderNumberedSource(_ raw: String, palette: ThemePalette) -> NSAttributedString {
        let lines = raw.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        let font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        let para = NSMutableParagraphStyle()
        para.lineSpacing = 3.5
        let out = NSMutableAttributedString()
        let padWidth = max(3, String(lines.count).count)
        for (idx, line) in lines.enumerated() {
            let ln = String(format: "%\(padWidth)d  ", idx + 1)
            out.append(NSAttributedString(string: ln, attributes: [
                .font: font,
                .foregroundColor: palette.muted.withAlphaComponent(0.65),
                .paragraphStyle: para,
            ]))
            out.append(NSAttributedString(string: line + "\n", attributes: [
                .font: font,
                .foregroundColor: palette.text,
                .paragraphStyle: para,
            ]))
        }
        return out
    }

    private static func docTr(_ text: String) -> String {
        let lang = Locale.preferredLanguages.first ?? "zh"
        if lang.hasPrefix("en") {
            return ["行": "lines", "列": "cols", "空表格": "Empty table", "文件较大，已截取前 512 KB 预览": "Large file truncated to first 512 KB"][text] ?? text
        }
        if lang.hasPrefix("zh-Hant") || lang.contains("TW") || lang.contains("HK") {
            return ["行": "行", "列": "欄", "空表格": "空表格", "文件较大，已截取前 512 KB 预览": "檔案較大，已截取前 512 KB 預覽"][text] ?? text
        }
        return text
    }
}

@MainActor
final class FormattedDocumentPreviewView: NSView {
    private let fileIcon = NSImageView()
    private let toolbar = NSStackView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let metaLabel = NSTextField(labelWithString: "")
    private let modeControl = NSSegmentedControl()
    private let scrollView = NSScrollView()
    private let textView = NSTextView()
    private var currentDoc: FormattedDocumentRenderer.LoadedDocument?
    private var showingSource = false
    private var currentURL: URL?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupUI()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupUI() {
        wantsLayer = true

        toolbar.orientation = .horizontal
        toolbar.spacing = 8
        titleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        titleLabel.lineBreakMode = .byTruncatingMiddle
        metaLabel.textColor = .secondaryLabelColor

        modeControl.segmentCount = 2
        modeControl.setLabel(FPText.tr("预览"), forSegment: 0)
        modeControl.setLabel(FPText.tr("源码"), forSegment: 1)
        modeControl.selectedSegment = 0
        modeControl.target = self
        modeControl.action = #selector(togglePreviewMode)

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

        fileIcon.imageScaling = .scaleProportionallyUpOrDown
        fileIcon.widthAnchor.constraint(equalToConstant: 22).isActive = true
        fileIcon.heightAnchor.constraint(equalToConstant: 22).isActive = true
        toolbar.addArrangedSubview(fileIcon)
        toolbar.addArrangedSubview(titleLabel)
        toolbar.addArrangedSubview(spacer)
        toolbar.addArrangedSubview(modeControl)

        let divider = NSBox()
        divider.boxType = .separator

        textView.isEditable = false
        textView.isSelectable = true
        textView.drawsBackground = false
        textView.isRichText = true
        textView.textContainerInset = NSSize(width: 18, height: 14)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true

        scrollView.documentView = textView
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false

        let rule = NSBox()
        rule.boxType = .separator
        metaLabel.alignment = .center
        metaLabel.font = .systemFont(ofSize: 11)
        for child in [toolbar, divider, scrollView, rule, metaLabel] {
            addSubview(child)
            child.translatesAutoresizingMaskIntoConstraints = false
        }
        NSLayoutConstraint.activate([
            toolbar.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),
            toolbar.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -20),
            toolbar.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            toolbar.heightAnchor.constraint(equalToConstant: 30),
            divider.topAnchor.constraint(equalTo: toolbar.bottomAnchor, constant: 12),
            divider.leadingAnchor.constraint(equalTo: leadingAnchor),
            divider.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: divider.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: rule.topAnchor),
            rule.leadingAnchor.constraint(equalTo: leadingAnchor),
            rule.trailingAnchor.constraint(equalTo: trailingAnchor),
            rule.bottomAnchor.constraint(equalTo: metaLabel.topAnchor),
            metaLabel.leadingAnchor.constraint(equalTo: leadingAnchor),
            metaLabel.trailingAnchor.constraint(equalTo: trailingAnchor),
            metaLabel.heightAnchor.constraint(equalToConstant: 32),
            metaLabel.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyRenderedText()
    }

    func load(url: URL, kind: FormattedDocumentKind) {
        currentURL = url
        fileIcon.image = NSWorkspace.shared.icon(for: UTType(filenameExtension: url.pathExtension) ?? .data)
        titleLabel.stringValue = kind.badgeTitle
        titleLabel.toolTip = url.lastPathComponent
        metaLabel.stringValue = FPText.tr("读取中…")
        showingSource = false
        modeControl.selectedSegment = 0
        textView.textStorage?.setAttributedString(NSAttributedString())

        let targetURL = url
        Task { @MainActor [weak self] in
            let loaded = await Task.detached(priority: .userInitiated) {
                FormattedDocumentRenderer.loadDocument(url: targetURL, kind: kind)
            }.value
            guard let self, self.currentURL == targetURL else { return }
            self.currentDoc = loaded
            self.metaLabel.stringValue = loaded.metaSummary
            self.applyRenderedText()
        }
    }

    func clear() {
        currentURL = nil
        currentDoc = nil
        textView.textStorage?.setAttributedString(NSAttributedString())
    }

    @objc private func togglePreviewMode() {
        showingSource = modeControl.selectedSegment == 1
        applyRenderedText()
    }

    private func applyRenderedText() {
        guard let doc = currentDoc else { return }
        let rendered = FormattedDocumentRenderer.renderAttributed(
            doc,
            showingSource: showingSource,
            appearance: effectiveAppearance
        )
        textView.textStorage?.setAttributedString(rendered)
        textView.scrollToBeginningOfDocument(nil)
    }
}
