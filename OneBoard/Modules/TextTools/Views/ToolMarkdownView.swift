import OneBoardCore
import OneBoardDesignSystem
import SwiftUI

/// 保留块级结构，行内格式交给系统 Markdown；不加载远程图片或执行 HTML。
struct ToolMarkdownBlock: Equatable {
    enum Kind: Equatable { case paragraph, heading(Int), code(String), quote, divider, table([[String]]) }
    let kind: Kind
    let text: String

    static func parse(_ source: String) -> [Self] {
        var blocks: [Self] = [], lines: [String] = []
        var fence: String?, language = ""
        func flush() {
            if !lines.isEmpty {
                let rows = lines.map { line -> [String] in
                    var value = line.trimmingCharacters(in: .whitespaces)
                    if value.hasPrefix("|") { value.removeFirst() }
                    if value.hasSuffix("|") { value.removeLast() }
                    return value.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
                }
                if fence == nil, rows.count >= 2, rows[0].count > 1,
                   rows[1].count == rows[0].count,
                   rows[1].allSatisfy({ cell in
                       let stripped = cell.replacingOccurrences(of: ":", with: "")
                       return stripped.count >= 3 && stripped.allSatisfy { $0 == "-" }
                   }) {
                    blocks.append(Self(kind: .table([rows[0]] + Array(rows.dropFirst(2))), text: lines.joined(separator: "\n")))
                } else {
                    blocks.append(Self(kind: fence == nil ? .paragraph : .code(language), text: lines.joined(separator: "\n")))
                }
                lines = []
            }
        }
        for line in source.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if let marker = fence {
                if trimmed.hasPrefix(marker) { flush(); fence = nil } else { lines.append(line) }
            } else if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                flush(); fence = String(trimmed.prefix(3)); language = String(trimmed.dropFirst(3))
            } else if trimmed.isEmpty { flush() }
            else if trimmed == "---" || trimmed == "***" { flush(); blocks.append(Self(kind: .divider, text: "")) }
            else if trimmed.hasPrefix("#"), let space = trimmed.firstIndex(of: " "), trimmed[..<space].allSatisfy({ $0 == "#" }), trimmed.distance(from: trimmed.startIndex, to: space) <= 6 {
                flush(); blocks.append(Self(kind: .heading(trimmed.distance(from: trimmed.startIndex, to: space)), text: String(trimmed[trimmed.index(after: space)...])))
            } else if trimmed.hasPrefix("> ") {
                flush(); blocks.append(Self(kind: .quote, text: String(trimmed.dropFirst(2))))
            } else if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") || trimmed.hasPrefix("+ ") {
                flush(); blocks.append(Self(kind: .paragraph, text: "• " + trimmed.dropFirst(2)))
            } else { lines.append(line) }
        }
        flush()
        return blocks
    }
}

struct ToolMarkdownView: View {
    let text: String
    private func inline(_ value: String) -> AttributedString {
        (try? AttributedString(markdown: value, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(value)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(ToolMarkdownBlock.parse(text).enumerated()), id: \.offset) { _, block in
                switch block.kind {
                case .heading(let level):
                    Text(inline(block.text)).font(.system(size: level == 1 ? 22 : level == 2 ? 18 : 15, weight: .semibold)).padding(.top, 6)
                case .code(let language):
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(language.isEmpty ? L10n.tr("代码") : language).font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            Button(L10n.tr("复制代码")) { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(block.text, forType: .string) }.buttonStyle(.borderless)
                        }
                        ScrollView(.horizontal) { Text(block.text).font(.system(size: 12, design: .monospaced)).fixedSize(horizontal: true, vertical: false) }
                    }.padding(12).background(FeaturePalette.hover, in: RoundedRectangle(cornerRadius: 8))
                case .quote:
                    HStack(alignment: .top) { Rectangle().fill(FeaturePalette.accent).frame(width: 3); Text(inline(block.text)).foregroundStyle(.secondary) }.fixedSize(horizontal: false, vertical: true)
                case .table(let rows):
                    ScrollView(.horizontal) {
                        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 10) {
                            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                                GridRow {
                                    ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                                        Text(inline(cell)).font(.system(size: 12, weight: index == 0 ? .semibold : .regular))
                                    }
                                }
                                if index == 0 { Divider().gridCellUnsizedAxes(.horizontal) }
                            }
                        }.padding(12)
                    }.background(FeaturePalette.hover, in: RoundedRectangle(cornerRadius: 8))
                case .divider: Divider()
                case .paragraph: Text(inline(block.text)).font(.system(size: 13)).lineSpacing(5)
                }
            }
        }.textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
    }
}
