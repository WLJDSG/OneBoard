import AppKit
import SwiftUI

private func measureFoldableContentWidth(_ lines: [String]) -> CGFloat {
    let font = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
    let attributes: [NSAttributedString.Key: Any] = [.font: font]
    let candidates = lines
        .map { line -> (weight: Int, text: String) in
            // Non-ASCII characters are roughly double-width in monospaced fonts.
            let visualWeight = line.unicodeScalars.reduce(0) { $0 + ($1.isASCII ? 1 : 2) }
            return (visualWeight, line)
        }
        .sorted { $0.weight > $1.weight }
        .prefix(12)
    let maxTextWidth = candidates.reduce(CGFloat(0)) { current, item in
        max(current, (item.text as NSString).size(withAttributes: attributes).width)
    }
    return ceil(maxTextWidth + 40 + 6 + 26 + 6 + 16 + 48)
}

/// 根据格式化文本的括号位置建立折叠索引，不重新序列化数字或字符串。
public struct FoldableJSONDocument: Sendable {
    public struct Line: Identifiable, Sendable {
        public let id: Int
        public let text: String
        public var closingLine: Int?
    }
    public let lines: [Line]
    public let contentWidth: CGFloat

    public init(formattedText: String) {
        var result = formattedText.components(separatedBy: "\n").enumerated().map {
            Line(id: $0.offset, text: $0.element)
        }
        var stack: [(Character, Int)] = []
        var quoted = false, escaped = false
        for index in result.indices {
            for char in result[index].text {
                if quoted {
                    if escaped { escaped = false }
                    else if char == "\\" { escaped = true }
                    else if char == "\"" { quoted = false }
                } else if char == "\"" {
                    quoted = true
                } else if char == "{" || char == "[" {
                    stack.append((char, index))
                } else if char == "}" || char == "]", let start = stack.popLast() {
                    if start.1 < index && ((start.0 == "{" && char == "}") || (start.0 == "[" && char == "]")) {
                        result[start.1].closingLine = index
                    }
                }
            }
        }
        lines = result
        contentWidth = measureFoldableContentWidth(result.map(\.text))
    }

    public var foldableIDs: Set<Int> { Set(lines.filter { $0.closingLine != nil }.map(\.id)) }

    public func visibleLines(collapsed: Set<Int>) -> [Line] {
        var visible: [Line] = [], index = 0
        while index < lines.count {
            let line = lines[index]
            visible.append(line)
            index = collapsed.contains(index) ? (line.closingLine ?? index) + 1 : index + 1
        }
        return visible
    }

    public func displayText(for line: Line, collapsed: Set<Int>) -> String {
        guard collapsed.contains(line.id), let end = line.closingLine else { return line.text }
        return line.text + " … " + lines[end].text.trimmingCharacters(in: .whitespaces)
    }
}

struct FoldableJSONView: View {
    let source: String
    var onEnlarge: (() -> Void)? = nil
    @State private var document: FoldableJSONDocument?
    @State private var collapsed: Set<Int> = []

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button { collapsed = [] } label: { Label(L10n.tr("展开"), systemImage: "arrow.up.left.and.arrow.down.right") }
                    .disabled(collapsed.isEmpty).help(L10n.tr("全部展开"))
                Button { collapsed = document?.foldableIDs ?? [] } label: { Label(L10n.tr("折叠"), systemImage: "arrow.down.right.and.arrow.up.left") }
                    .disabled(document == nil || collapsed == document?.foldableIDs).help(L10n.tr("全部折叠"))
                Spacer()
                Text(document.map { L10n.format("%@ 行", String(describing: $0.lines.count)) } ?? "JSON").foregroundStyle(.secondary)
                if let onEnlarge {
                    Button(action: onEnlarge) {
                        Label("放大阅读", systemImage: "arrow.up.left.and.arrow.down.right")
                    }
                }
            }.font(.system(size: 11)).buttonStyle(SettingsActionStyle()).padding(.horizontal, 12).padding(.vertical, 8)
            Divider()
            if let document {
                GeometryReader { viewport in
                ScrollView([.horizontal, .vertical]) {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(document.visibleLines(collapsed: collapsed)) { line in
                            JSONResultLineView(line: line,
                                text: document.displayText(for: line, collapsed: collapsed),
                                collapsed: collapsed.contains(line.id)) {
                                if collapsed.contains(line.id) { collapsed.remove(line.id) }
                                else { collapsed.insert(line.id) }
                            }
                        }
                    }.padding(.vertical, 12).padding(.trailing, 16)
                        .frame(width: max(viewport.size.width, document.contentWidth), alignment: .topLeading)
                        .frame(minHeight: viewport.size.height, alignment: .topLeading)
                }
                }
            } else { ResultLoadingView() }
        }.task(id: source) {
            document = nil
            collapsed = []
            let source = source
            let parsed = await Task.detached(priority: .userInitiated) {
                // 压缩结果只在查看时排版；复制仍使用原始结果。
                let formatted = source.contains("\n") ? source : (try? TextToolService.formatJSON(source)) ?? source
                return FoldableJSONDocument(formattedText: formatted)
            }.value
            guard !Task.isCancelled else { return }
            document = parsed
        }
    }
}

private struct JSONResultLineView: View {
    let line: FoldableJSONDocument.Line
    let text: String
    let collapsed: Bool
    let toggle: () -> Void
    @State private var hovered = false
    @State private var pointerMotion = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(alignment: .center, spacing: 6) {
            Text("\(line.id + 1)").foregroundStyle(.secondary)
                .frame(width: 40, alignment: .trailing).textSelection(.disabled)
            if line.closingLine != nil {
                Button {
                    pointerMotion = NSApp.currentEvent?.type == .leftMouseUp || NSApp.currentEvent?.type == .leftMouseDown
                    toggle()
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .rotationEffect(.degrees(collapsed ? 0 : 90))
                        .animation(!reduceMotion && pointerMotion ? InterfaceMotion.feedback : nil, value: collapsed)
                        .frame(width: 26, height: 26).contentShape(Rectangle())
                }.buttonStyle(.plain).foregroundStyle(SettingsPalette.accent)
                    .accessibilityLabel(L10n.format("%@第 %@ 行", String(describing: collapsed ? L10n.tr("展开") : L10n.tr("折叠")), String(describing: line.id + 1)))
                    .help(collapsed ? L10n.tr("展开内容") : L10n.tr("折叠内容"))
            } else { Color.clear.frame(width: 26, height: 26) }
            Text(text).textSelection(.enabled).fixedSize(horizontal: true, vertical: false)
            if collapsed, let end = line.closingLine {
                Text(L10n.format("%@ 行已折叠", String(describing: end - line.id)))
                    .font(.system(size: 10)).foregroundStyle(.secondary)
                    .padding(.horizontal, 6).padding(.vertical, 3)
                    .background(SettingsPalette.hover, in: RoundedRectangle(cornerRadius: 4))
            }
            Spacer(minLength: 12)
        }.font(.system(size: 13, design: .monospaced))
            .background(hovered ? SettingsPalette.hover : .clear)
            .animation(reduceMotion ? nil : InterfaceMotion.feedback, value: hovered)
            .onHover { hovered = $0 }
    }
}

private struct ResultLoadingView: View {
    @State private var visible = false
    var body: some View {
        ProgressView(L10n.tr("正在准备结果…"))
            .opacity(visible ? 1 : 0).frame(maxWidth: .infinity, maxHeight: .infinity)
            .task {
                try? await Task.sleep(for: .milliseconds(200))
                guard !Task.isCancelled else { return }
                visible = true
            }
    }
}

/// 根据格式化后的 XML 标签行配对建立折叠索引，不修改属性或文本内容。
public struct FoldableXMLDocument: Sendable {
    public struct Line: Identifiable, Sendable {
        public let id: Int
        public let text: String
        public var closingLine: Int?
    }
    public let lines: [Line]
    public let contentWidth: CGFloat

    public init(formattedText: String) {
        var result = formattedText.components(separatedBy: "\n").enumerated().map {
            Line(id: $0.offset, text: $0.element)
        }
        var stack: [(String, Int)] = []
        for index in result.indices {
            let trimmed = result[index].text.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty
                || trimmed.hasPrefix("<?")
                || trimmed.hasPrefix("<!--")
                || trimmed.hasPrefix("<!DOCTYPE")
                || trimmed.hasPrefix("<!doctype")
                || trimmed.hasPrefix("<![CDATA[")
            {
                continue
            }
            if trimmed.hasPrefix("</") {
                let after = trimmed.dropFirst(2)
                if let end = after.firstIndex(where: { $0 == ">" || $0.isWhitespace }) {
                    let name = String(after[..<end])
                    if let matchIdx = stack.lastIndex(where: { $0.0 == name }) {
                        let start = stack.remove(at: matchIdx)
                        if start.1 < index {
                            result[start.1].closingLine = index
                        }
                    }
                }
            } else if trimmed.hasPrefix("<") {
                let after = trimmed.dropFirst(1)
                guard let nameEnd = after.firstIndex(where: { $0.isWhitespace || $0 == ">" || $0 == "/" }) else { continue }
                let name = String(after[..<nameEnd])
                guard !name.isEmpty else { continue }
                if trimmed.contains("/>") && !trimmed.contains("</\(name)>") {
                    continue
                }
                if trimmed.contains("</\(name)>") {
                    continue
                }
                stack.append((name, index))
            }
        }
        lines = result
        contentWidth = measureFoldableContentWidth(result.map(\.text))
    }

    public var foldableIDs: Set<Int> { Set(lines.filter { $0.closingLine != nil }.map(\.id)) }

    public func visibleLines(collapsed: Set<Int>) -> [Line] {
        var visible: [Line] = [], index = 0
        while index < lines.count {
            let line = lines[index]
            visible.append(line)
            index = collapsed.contains(index) ? (line.closingLine ?? index) + 1 : index + 1
        }
        return visible
    }

    public func displayText(for line: Line, collapsed: Set<Int>) -> String {
        guard collapsed.contains(line.id), let end = line.closingLine else { return line.text }
        return line.text + " … " + lines[end].text.trimmingCharacters(in: .whitespaces)
    }
}

struct FoldableXMLView: View {
    let source: String
    var onEnlarge: (() -> Void)? = nil
    @State private var document: FoldableXMLDocument?
    @State private var collapsed: Set<Int> = []

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button { collapsed = [] } label: { Label(L10n.tr("展开"), systemImage: "arrow.up.left.and.arrow.down.right") }
                    .disabled(collapsed.isEmpty).help(L10n.tr("全部展开"))
                Button { collapsed = document?.foldableIDs ?? [] } label: { Label(L10n.tr("折叠"), systemImage: "arrow.down.right.and.arrow.up.left") }
                    .disabled(document == nil || collapsed == document?.foldableIDs).help(L10n.tr("全部折叠"))
                Spacer()
                Text(document.map { L10n.format("%@ 行", String(describing: $0.lines.count)) } ?? "XML").foregroundStyle(.secondary)
                if let onEnlarge {
                    Button(action: onEnlarge) {
                        Label("放大阅读", systemImage: "arrow.up.left.and.arrow.down.right")
                    }
                }
            }.font(.system(size: 11)).buttonStyle(SettingsActionStyle()).padding(.horizontal, 12).padding(.vertical, 8)
            Divider()
            if let document {
                GeometryReader { viewport in
                ScrollView([.horizontal, .vertical]) {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(document.visibleLines(collapsed: collapsed)) { line in
                            JSONResultLineView(
                                line: FoldableJSONDocument.Line(id: line.id, text: line.text, closingLine: line.closingLine),
                                text: document.displayText(for: line, collapsed: collapsed),
                                collapsed: collapsed.contains(line.id)
                            ) {
                                if collapsed.contains(line.id) { collapsed.remove(line.id) }
                                else { collapsed.insert(line.id) }
                            }
                        }
                    }.padding(.vertical, 12).padding(.trailing, 16)
                        .frame(width: max(viewport.size.width, document.contentWidth), alignment: .topLeading)
                        .frame(minHeight: viewport.size.height, alignment: .topLeading)
                }
                }
            } else { ResultLoadingView() }
        }.task(id: source) {
            document = nil
            collapsed = []
            let source = source
            let parsed = await Task.detached(priority: .userInitiated) {
                let formatted = source.contains("\n") ? source : (try? TextToolService.formatXML(source)) ?? source
                return FoldableXMLDocument(formattedText: formatted)
            }.value
            guard !Task.isCancelled else { return }
            document = parsed
        }
    }
}

struct ToolResultContent: View {
    let tool: TextTool
    let output: String
    let showSource: Bool

    var body: some View {
        if tool == .json && !showSource {
            FoldableJSONView(source: output)
        } else if tool == .xml && !showSource {
            FoldableXMLView(source: output)
        } else if tool == .timestamp {
            TimestampResultView(output: output)
        } else if tool.usesAI && !showSource {
            ScrollView { ToolMarkdownView(text: output).padding(20) }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ToolResultTextView(text: output)
        }
    }
}

/// 标签宽度由最长一项决定，避免中英文字符宽度不同导致冒号错位。
private struct TimestampResultView: View {
    let output: String

    var body: some View {
        GeometryReader { geometry in
            ScrollView([.horizontal, .vertical]) {
                Grid(alignment: .leading, horizontalSpacing: 6, verticalSpacing: 6) {
                    ForEach(Array(output.components(separatedBy: "\n").enumerated()), id: \.offset) { _, line in
                        if let separator = line.firstIndex(where: { $0 == "：" || $0 == ":" }) {
                            GridRow {
                                Text(String(line[..<separator])).gridColumnAlignment(.trailing)
                                Text(":")
                                Text(String(line[line.index(after: separator)...]).trimmingCharacters(in: .whitespaces))
                            }
                        } else {
                            Text(line).gridCellColumns(3)
                        }
                    }
                }
                .font(.system(size: 13, design: .monospaced))
                .textSelection(.enabled)
                .padding(20)
                .frame(minWidth: geometry.size.width, minHeight: geometry.size.height, alignment: .topLeading)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

private struct ToolResultTextView: NSViewRepresentable {
    let text: String
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        let editor = NSTextView()
        editor.isEditable = false
        editor.isSelectable = true
        editor.drawsBackground = false
        editor.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        editor.textColor = .labelColor
        editor.textContainerInset = NSSize(width: 16, height: 16)
        editor.autoresizingMask = [.width]
        editor.isVerticallyResizable = true
        editor.isHorizontallyResizable = false
        editor.textContainer?.widthTracksTextView = true
        scroll.documentView = editor
        return scroll
    }
    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let editor = scroll.documentView as? NSTextView, editor.string != text else { return }
        editor.string = text
    }
}

struct ToolResultReader: View {
    let tool: TextTool
    let output: String
    @State private var showSource = false
    @State private var copied = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: tool == .json ? "curlybraces" : tool == .xml ? "chevron.left.forwardslash.chevron.right" : tool.usesAI ? "text.bubble" : "doc.text")
                    .font(.system(size: 19, weight: .medium)).foregroundStyle(SettingsPalette.accent)
                    .frame(width: 40, height: 40)
                    .background(SettingsPalette.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 4) {
                    Text(tool.rawValue).font(.system(size: 17, weight: .semibold))
                    Text(L10n.format("%@ 字符 · 可使用窗口绿色按钮全屏阅读", String(describing: output.count)))
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Spacer()
                if tool.usesAI || tool == .json || tool == .xml {
                    SettingsSegmentedPicker(
                        selection: $showSource,
                        options: [
                            SettingsPickerOption(false, (tool == .json || tool == .xml) ? L10n.tr("结构") : L10n.tr("阅读")),
                            SettingsPickerOption(true, L10n.tr("原文")),
                        ],
                        compact: true
                    )
                }
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(output, forType: .string)
                    copied = true
                } label: {
                    Label(copied ? L10n.tr("已复制") : L10n.tr("复制完整结果"), systemImage: copied ? "checkmark" : "doc.on.doc")
                        .frame(minWidth: 100)
                }
                .task(id: copied) {
                    guard copied else { return }
                    try? await Task.sleep(for: .seconds(2))
                    guard !Task.isCancelled else { return }
                    copied = false
                }
            }.padding(20)
            ToolResultContent(tool: tool, output: output, showSource: showSource)
                .background(FeaturePalette.surface, in: RoundedRectangle(cornerRadius: 12))
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(SettingsPalette.border))
                .padding(.horizontal, 20).padding(.bottom, 20)
        }.background(SettingsBackdrop()).tint(SettingsPalette.accent).buttonStyle(SettingsActionStyle())
    }
}

@MainActor
final class ToolResultWindowController: NSObject, NSWindowDelegate {
    static let shared = ToolResultWindowController()
    private var windows: [NSWindow] = []

    func open(tool: TextTool, output: String) {
        guard !output.isEmpty else { return }
        let window = Self.makeWindow(tool: tool, output: output)
        window.delegate = self
        windows.append(window)
        NotificationCenter.default.post(name: Notification.Name("OneBoardWillActivateAuxiliaryWindow"), object: nil)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    static func makeWindow(tool: TextTool, output: String) -> NSWindow {
        let screen = NSApp.keyWindow?.screen ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let size = NSSize(width: min(1400, visible.width * 0.9), height: visible.height * 0.9)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = L10n.format("%@ · 结果", String(describing: tool.rawValue))
        window.isReleasedWhenClosed = false
        window.collectionBehavior.insert(.fullScreenPrimary)
        window.minSize = NSSize(width: 640, height: 420)
        window.contentView = NSHostingView(rootView: ToolResultReader(tool: tool, output: output))
        window.setFrameOrigin(NSPoint(x: visible.midX - window.frame.width / 2, y: visible.midY - window.frame.height / 2))
        return window
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        windows.removeAll { $0 === window }
        NotificationCenter.default.post(
            name: Notification.Name("OneBoardDidCloseAuxiliaryWindow"),
            object: nil,
            userInfo: ["restoreFocus": true]
        )
    }
}
