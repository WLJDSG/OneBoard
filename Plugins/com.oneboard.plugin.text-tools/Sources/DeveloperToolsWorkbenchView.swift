import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// 模块六新增 6 项本地开发工具的专属工作区视图（直接复用 TextToolsView 的中性卡片与固定窗口布局）。
struct DeveloperToolsWorkbenchView: View {
    let tool: TextTool

    // Diff 状态
    @State private var diffOriginal = ""
    @State private var diffModified = ""
    @State private var diffIgnoreCase = false
    @State private var diffIgnoreBlank = false
    @State private var diffUnified = true
    /// 已展开的折叠块，键是未变更段的首行下标。
    @State private var expandedFolds: Set<Int> = []

    // Regex 状态
    @State private var regexPattern = #"(\d{4}-\d{2}-\d{2})"#
    @State private var regexSample = ""
    @State private var regexReplacement = ""
    @State private var regexIgnoreCase = false
    @State private var regexMultiline = true

    // Cron 状态
    @State private var cronExpr = "0 9 * * 1-5"
    @State private var cronUseUTC = false

    // UUID / ULID 状态
    @State private var idKind: IdentifierKind = .uuidV7
    @State private var idCount = 5
    @State private var idUppercase = false
    @State private var idNoHyphens = false
    @State private var idList: [String] = IdentifierGeneratorService.generate(kind: .uuidV7, count: 5)
    @State private var idInspectInput = ""

    // QR 生成与扫码状态
    @State private var qrText = ""
    @State private var qrLevel: QRCodeCorrectionLevel = .medium
    @State private var qrImage: NSImage?
    @State private var qrError: String?
    @State private var scannedPayloads: [String] = []
    @State private var scanError: String?
    @State private var copiedHint: String?

    // L1 离线脱敏与洗表状态
    @State private var cleanInput = ""
    @State private var cleanModeIsTable = false
    @State private var maskPhoneEmail = true
    @State private var maskSecrets = true
    @State private var maskIPs = true
    @State private var maskIDs = true

    var body: some View {
        Group {
            switch tool {
            case .diff:
                diffView
            case .regex:
                regexView
            case .cron:
                cronView
            case .uuidUlid:
                uuidUlidView
            case .qrGen:
                qrGenView
            case .qrScan:
                qrScanView
            case .privacyClean:
                privacyCleanView
            default:
                EmptyView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: - 1. 文本 Diff 对比

    private var diffView: some View {
        let result = TextDiffService.diff(
            original: diffOriginal,
            modified: diffModified,
            ignoreCase: diffIgnoreCase,
            ignoreBlankLines: diffIgnoreBlank
        )
        let rows = diffDisplayRows(diffRows(result))

        return VStack(spacing: 12) {
            HStack(spacing: 10) {
                Toggle(L10n.tr("忽略大小写"), isOn: $diffIgnoreCase).toggleStyle(.checkbox).controlSize(.small)
                Toggle(L10n.tr("忽略空白行"), isOn: $diffIgnoreBlank).toggleStyle(.checkbox).controlSize(.small)
                Spacer()
                Picker("", selection: $diffUnified) {
                    Text(L10n.tr("统一视图")).tag(true)
                    Text(L10n.tr("左右分栏")).tag(false)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 156)
                diffStat(result)
                Button(L10n.tr("复制 Unified Diff")) { copyText(result.unifiedText) }
                    .disabled(result.unifiedText.isEmpty)
            }
            .padding(10)
            .background(FeaturePalette.surface, in: RoundedRectangle(cornerRadius: 12))

            HStack(alignment: .top, spacing: 10) {
                diffInputCard(title: L10n.tr("原始文本"), text: $diffOriginal)
                diffInputCard(title: L10n.tr("修改后文本"), text: $diffModified)
            }
            .frame(height: 128)

            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.triangle.branch")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                    Text(L10n.tr("差异结果")).font(.system(size: 11.5, weight: .semibold))
                    Spacer()
                    Text(diffUnified ? L10n.tr("双行号 · 改动精确到字符") : L10n.tr("左侧原始 / 右侧修改后"))
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                Divider().opacity(0.4)

                if rows.isEmpty {
                    diffEmptyState
                } else if diffUnified {
                    unifiedDiff(rows)
                } else {
                    splitDiff(rows)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(FeaturePalette.surface, in: RoundedRectangle(cornerRadius: 12))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(SettingsPalette.border)
            )
        }
    }

    private func diffInputCard(title: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            TextEditor(text: text)
                .font(.system(size: 11.5, design: .monospaced))
                .scrollContentBackground(.hidden)
                .padding(5)
                .background(SettingsPalette.canvas, in: RoundedRectangle(cornerRadius: 7))
        }
        .padding(9)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(FeaturePalette.surface, in: RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(SettingsPalette.border)
        )
    }

    private func diffStat(_ result: TextDiffResult) -> some View {
        let added = result.addedCount
        let removed = result.removedCount
        let total = max(added + removed, 1)
        let greenSlots = Int((Double(added) / Double(total) * 5).rounded())
        return HStack(spacing: 7) {
            Text("+\(added)").foregroundStyle(Color.green)
            Text("−\(removed)").foregroundStyle(Color.red)
            HStack(spacing: 2) {
                ForEach(0..<5, id: \.self) { index in
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(statBarColor(index: index, greenSlots: greenSlots, removed: removed))
                        .frame(width: 7, height: 7)
                }
            }
        }
        .font(.system(size: 11, weight: .semibold, design: .monospaced))
    }

    private func statBarColor(index: Int, greenSlots: Int, removed: Int) -> Color {
        if index < greenSlots { return Color.green.opacity(0.7) }
        if index < greenSlots + min(5 - greenSlots, removed) { return Color.red.opacity(0.6) }
        return Color.secondary.opacity(0.16)
    }

    private var diffEmptyState: some View {
        VStack(spacing: 5) {
            Image(systemName: "text.magnifyingglass")
                .font(.system(size: 20, weight: .light))
                .foregroundStyle(.tertiary)
            Text(L10n.tr("把两段文本贴进上面的框")).font(.system(size: 12, weight: .medium))
            Text(L10n.tr("差异按行号逐行标出，改到的字符会加深高亮"))
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.vertical, 18)
    }

    // MARK: 统一视图

    private func unifiedDiff(_ rows: [DiffRow]) -> some View {
        GeometryReader { viewport in
            ScrollView([.vertical, .horizontal]) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(rows) { row in
                        switch row.kind {
                        case .fold:
                            foldRow(row)
                        case .hunk:
                            Text(row.text)
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 10)
                                .padding(.top, 7)
                                .padding(.bottom, 3)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(SettingsPalette.canvas.opacity(0.75))
                        default:
                            unifiedRow(row)
                        }
                    }
                }
                .padding(.bottom, 6)
                .frame(minWidth: viewport.size.width, minHeight: viewport.size.height, alignment: .topLeading)
            }
        }
    }

    private func unifiedRow(_ row: DiffRow) -> some View {
        HStack(spacing: 0) {
            HStack(spacing: 0) {
                Text(row.oldNumber.map(String.init) ?? "")
                    .frame(width: 30, alignment: .trailing)
                Text(row.newNumber.map(String.init) ?? "")
                    .frame(width: 30, alignment: .trailing)
                    .padding(.trailing, 7)
            }
            .font(.system(size: 10.5, design: .monospaced))
            .foregroundStyle(.secondary)
            .background(SettingsPalette.canvas.opacity(0.7))

            Rectangle().fill(SettingsPalette.border).frame(width: 1, height: 20)
            Text(row.sign)
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(row.kind == .added ? Color.green : Color.red)
                .frame(width: 16)
            Text(attributed(row))
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundStyle(SettingsPalette.ink)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .padding(.trailing, 14)
            Spacer(minLength: 0)
        }
        .frame(height: 21)
        .background(rowBackground(row.kind))
        .textSelection(.enabled)
    }

    // MARK: 左右分栏

    private func splitDiff(_ rows: [DiffRow]) -> some View {
        let body = rows.filter { $0.kind != .hunk && $0.kind != .fold }
        return GeometryReader { viewport in
            let columnWidth = max(240, (viewport.size.width - 1) / 2)
            ScrollView([.vertical, .horizontal]) {
                HStack(alignment: .top, spacing: 0) {
                    splitColumn(title: L10n.tr("原始"), rows: body, isLeft: true, minWidth: columnWidth)
                    Rectangle().fill(SettingsPalette.border).frame(width: 1)
                    splitColumn(title: L10n.tr("修改后"), rows: body, isLeft: false, minWidth: columnWidth)
                }
                .frame(minWidth: viewport.size.width, minHeight: viewport.size.height, alignment: .topLeading)
            }
        }
    }

    private func splitColumn(title: String, rows: [DiffRow], isLeft: Bool, minWidth: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(SettingsPalette.canvas.opacity(0.75))
            ForEach(rows) { row in
                splitRow(row, isLeft: isLeft)
            }
        }
        .frame(minWidth: minWidth, alignment: .leading)
    }

    private func splitRow(_ row: DiffRow, isLeft: Bool) -> some View {
        let shows: Bool = {
            switch (isLeft, row.kind) {
            case (true, .removed), (false, .added): return true
            case (_, .context): return true
            default: return false
            }
        }()
        return HStack(spacing: 0) {
            Text((isLeft ? row.oldNumber : row.newNumber).map(String.init) ?? "")
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(width: 26, alignment: .trailing)
                .padding(.trailing, 6)
            if shows {
                Text(attributed(row))
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(SettingsPalette.ink)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            Spacer(minLength: 0)
        }
        .frame(height: 21)
        .background(shows ? rowBackground(row.kind) : SettingsPalette.canvas.opacity(0.55))
    }

    private func foldRow(_ row: DiffRow) -> some View {
        Button {
            if expandedFolds.contains(row.foldAnchor) {
                expandedFolds.remove(row.foldAnchor)
            } else {
                expandedFolds.insert(row.foldAnchor)
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "ellipsis").font(.system(size: 9, weight: .semibold))
                Text(L10n.format("展开 %@ 行未变更内容", String(row.foldCount)))
                    .font(.system(size: 10.5))
                Spacer()
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: 20)
            .background(SettingsPalette.canvas.opacity(0.55))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func rowBackground(_ kind: DiffRow.Kind) -> Color {
        switch kind {
        case .added: return Color.green.opacity(0.075)
        case .removed: return Color.red.opacity(0.06)
        default: return .clear
        }
    }

    private func attributed(_ row: DiffRow) -> AttributedString {
        let segments = row.segments.isEmpty
            ? [TextDiffSegment(text: row.text, changed: false)]
            : row.segments
        var out = AttributedString()
        for segment in segments {
            var piece = AttributedString(segment.text.isEmpty ? " " : segment.text)
            if segment.changed {
                piece.backgroundColor = row.kind == .added
                    ? Color.green.opacity(0.42)
                    : Color.red.opacity(0.38)
            }
            out.append(piece)
        }
        return out
    }

    // MARK: diff 行模型

    private struct DiffRow: Identifiable {
        enum Kind { case context, removed, added, hunk, fold }
        let id = UUID()
        let kind: Kind
        let oldNumber: Int?
        let newNumber: Int?
        let sign: String
        let segments: [TextDiffSegment]
        let text: String
        var foldAnchor: Int = 0
        var foldCount: Int = 0
    }

    /// 把行级结果包成带 hunk 头的展示行。
    private func diffRows(_ result: TextDiffResult) -> [DiffRow] {
        var rows: [DiffRow] = []
        var index = 0
        let lines = result.lines
        while index < lines.count {
            let line = lines[index]
            if line.kind == .context {
                rows.append(DiffRow(kind: .context, oldNumber: line.oldLineNumber, newNumber: line.newLineNumber,
                                    sign: " ", segments: line.segments, text: line.text))
                index += 1
                continue
            }
            var block: [TextDiffLine] = []
            while index < lines.count, lines[index].kind != .context {
                block.append(lines[index])
                index += 1
            }
            let oldStart = block.first?.oldLineNumber ?? ((rows.last?.oldNumber ?? 0) + 1)
            let newStart = block.first?.newLineNumber ?? ((rows.last?.newNumber ?? 0) + 1)
            let removed = block.filter { $0.kind == .removed }.count
            let added = block.filter { $0.kind == .added }.count
            rows.append(DiffRow(kind: .hunk, oldNumber: nil, newNumber: nil, sign: "",
                                segments: [], text: "@@ -\(oldStart),\(removed) +\(newStart),\(added) @@"))
            for item in block {
                rows.append(DiffRow(kind: item.kind == .removed ? .removed : .added,
                                    oldNumber: item.oldLineNumber, newNumber: item.newLineNumber,
                                    sign: item.kind == .removed ? "-" : "+",
                                    segments: item.segments, text: item.text))
            }
        }
        return rows
    }

    /// 连续未变更超过 6 行时只留首尾各 2 行，中间折成可点开的一行，长文件不至于滚到失去上下文。
    private func diffDisplayRows(_ rows: [DiffRow]) -> [DiffRow] {
        var out: [DiffRow] = []
        var index = 0
        while index < rows.count {
            guard rows[index].kind == .context else {
                out.append(rows[index]); index += 1; continue
            }
            var end = index
            while end < rows.count, rows[end].kind == .context { end += 1 }
            let count = end - index
            if count > 6, !expandedFolds.contains(index) {
                out.append(rows[index])
                out.append(rows[index + 1])
                out.append(DiffRow(kind: .fold, oldNumber: nil, newNumber: nil, sign: "",
                                   segments: [], text: "", foldAnchor: index, foldCount: count - 4))
                out.append(rows[end - 2])
                out.append(rows[end - 1])
            } else {
                out.append(contentsOf: rows[index..<end])
            }
            index = end
        }
        return out
    }

    // MARK: - 2. 正则实时测试

    private var regexView: some View {
        let evaluation: Result<RegexTestResult, Error> = Result {
            try RegexWorkbenchService.evaluate(
                pattern: regexPattern,
                sample: regexSample,
                replacement: regexReplacement.isEmpty ? nil : regexReplacement,
                caseInsensitive: regexIgnoreCase,
                multiline: regexMultiline
            )
        }
        return VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    TextField(L10n.tr("输入正则表达式…"), text: $regexPattern)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 13, design: .monospaced))
                    Toggle("i", isOn: $regexIgnoreCase).toggleStyle(.checkbox).controlSize(.small)
                    Toggle("m", isOn: $regexMultiline).toggleStyle(.checkbox).controlSize(.small)
                }
                HStack(spacing: 6) {
                    Text(L10n.tr("常用模板")).font(.system(size: 11)).foregroundStyle(.secondary)
                    ForEach(RegexWorkbenchService.presets, id: \.title) { preset in
                        Button(L10n.tr(preset.title)) { regexPattern = preset.pattern }
                            .controlSize(.small)
                    }
                }
                TextField(L10n.tr("替换模板（可选，如 $1）"), text: $regexReplacement)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12, design: .monospaced))
            }
            .padding(12)
            .featureCardStyle()

            HSplitView {
                regexInputPane
                    .frame(minWidth: 240, idealWidth: 360, maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.trailing, 8)
                regexResultPane(evaluation: evaluation)
                    .frame(minWidth: 280, idealWidth: 360, maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.leading, 8)
            }
        }
    }

    private var regexInputPane: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(L10n.tr("测试文本"))
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                Text(L10n.format("%@ 字符", String(regexSample.count)))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                Button {
                    regexSample = NSPasteboard.general.string(forType: .string) ?? ""
                } label: {
                    Label(L10n.tr("粘贴"), systemImage: "doc.on.clipboard")
                        .font(.system(size: 11))
                }
                .buttonStyle(.borderless)
                Button {
                    regexSample = ""
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 11))
                }
                .buttonStyle(.borderless)
                .help(L10n.tr("清空"))
                .accessibilityLabel(L10n.tr("清空"))
                .disabled(regexSample.isEmpty)
            }
            .padding(.horizontal, 12)
            .frame(height: 40)
            Divider().opacity(0.45)
            TextEditor(text: $regexSample)
                .font(.system(size: 12.5, design: .monospaced))
                .scrollContentBackground(.hidden)
                .padding(10)
        }
        .featureCardStyle()
    }

    private func regexResultPane(evaluation: Result<RegexTestResult, Error>) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                switch evaluation {
                case .failure:
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.red)
                    Text(L10n.format("命中 %@ 处匹配", "0"))
                        .font(.system(size: 12, weight: .semibold))
                    Spacer()
                case .success(let res):
                    Image(systemName: res.matches.isEmpty ? "magnifyingglass" : "checkmark.circle.fill")
                        .font(.system(size: 11.5))
                        .foregroundStyle(res.matches.isEmpty ? Color.secondary : SettingsPalette.accent)
                    Text(L10n.format("命中 %@ 处匹配", String(res.matches.count)))
                        .font(.system(size: 12, weight: .semibold))
                    Spacer()
                    if !res.matches.isEmpty {
                        Button {
                            copyText(res.matches.map(\.fullMatch).joined(separator: "\n"))
                        } label: {
                            Label(L10n.tr("复制全部"), systemImage: "doc.on.doc")
                                .font(.system(size: 11))
                        }
                        .buttonStyle(.borderless)
                    }
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 40)
            Divider().opacity(0.45)
            Group {
                switch evaluation {
                case .failure(let err):
                    VStack(alignment: .leading) {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 12))
                                .foregroundStyle(.red)
                            Text(err.localizedDescription)
                                .font(.system(size: 12))
                                .foregroundStyle(.red)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(10)
                        .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.red.opacity(0.22)))
                        Spacer(minLength: 0)
                    }
                    .padding(12)
                case .success(let res):
                    if res.matches.isEmpty && res.replacedText == nil {
                        VStack(spacing: 6) {
                            Image(systemName: "text.magnifyingglass")
                                .font(.system(size: 22, weight: .light))
                                .foregroundStyle(.tertiary)
                            Text(regexSample.isEmpty ? L10n.tr("粘贴或输入文本") : L10n.tr("未找到匹配项"))
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 8) {
                                ForEach(res.matches) { match in
                                    regexMatchCard(match)
                                }
                                if let replaced = res.replacedText {
                                    if !res.matches.isEmpty {
                                        Divider().opacity(0.35).padding(.vertical, 2)
                                    }
                                    HStack {
                                        Text(L10n.tr("替换结果"))
                                            .font(.system(size: 11.5, weight: .semibold))
                                            .foregroundStyle(.secondary)
                                        Spacer()
                                        Button(L10n.tr("复制")) {
                                            copyText(replaced)
                                        }
                                        .font(.system(size: 11))
                                        .buttonStyle(.borderless)
                                    }
                                    Text(replaced)
                                        .font(.system(size: 12, design: .monospaced))
                                        .foregroundStyle(SettingsPalette.ink)
                                        .textSelection(.enabled)
                                        .padding(10)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .background(SettingsPalette.canvas, in: RoundedRectangle(cornerRadius: 8))
                                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(SettingsPalette.border.opacity(0.7)))
                                }
                            }
                            .padding(12)
                        }
                        .hideAppKitScrollIndicators()
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .featureCardStyle()
    }

    private func regexMatchCard(_ match: RegexMatchItem) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("#\(match.id + 1)")
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(SettingsPalette.accent)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(SettingsPalette.accent.opacity(0.12), in: Capsule())
                Text("\(match.range.location)–\(match.range.location + match.range.length)")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.tertiary)
                Spacer(minLength: 4)
                Button {
                    copyText(match.fullMatch)
                } label: {
                    Image(systemName: "doc.on.doc")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .help(L10n.tr("复制"))
                .accessibilityLabel(L10n.tr("复制"))
            }
            Text(match.fullMatch)
                .font(.system(size: 12.5, weight: .medium, design: .monospaced))
                .foregroundStyle(SettingsPalette.ink)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            if !match.groups.isEmpty {
                Divider().opacity(0.35)
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(match.groups.enumerated()), id: \.offset) { idx, group in
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text("$\(idx + 1)")
                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(SettingsPalette.border.opacity(0.45), in: RoundedRectangle(cornerRadius: 4))
                            Text(group)
                                .font(.system(size: 11.5, design: .monospaced))
                                .foregroundStyle(SettingsPalette.ink)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(SettingsPalette.canvas, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(SettingsPalette.border.opacity(0.7)))
    }

    // MARK: - 3. Cron 表达式解析

    private var cronView: some View {
        let tz = cronUseUTC ? TimeZone(secondsFromGMT: 0)! : TimeZone.current
        let parsed = Result { try CronParserService.parse(cronExpr, count: 10, timeZone: tz) }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.timeZone = tz
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss (EEE)"

        return VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    TextField(L10n.tr("输入 5 段或 6 段 Cron 表达式…"), text: $cronExpr)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 14, weight: .medium, design: .monospaced))
                    SettingsSegmentedPicker(
                        selection: $cronUseUTC,
                        options: [
                            SettingsPickerOption(false, L10n.tr("本地")),
                            SettingsPickerOption(true, "UTC"),
                        ],
                        compact: true
                    )
                }
                HStack(spacing: 6) {
                    ForEach(CronParserService.presets, id: \.title) { preset in
                        Button(L10n.tr(preset.title)) { cronExpr = preset.expression }
                            .controlSize(.small)
                    }
                }
            }
            .padding(14)
            .featureCardStyle()

            VStack(alignment: .leading, spacing: 10) {
                switch parsed {
                case .failure(let err):
                    Label(err.localizedDescription, systemImage: "exclamationmark.circle")
                        .foregroundStyle(.red)
                case .success(let res):
                    Text(res.summary)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(SettingsPalette.accent)
                    Divider().opacity(0.45)
                    Text(L10n.tr("未来 10 次触发时间"))
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(Array(res.nextRuns.enumerated()), id: \.offset) { idx, date in
                                Text("\(idx + 1).  \(formatter.string(from: date))")
                                    .font(.system(size: 12.5, design: .monospaced))
                                    .textSelection(.enabled)
                            }
                        }
                    }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .featureCardStyle()
        }
    }

    // MARK: - 4. UUID / ULID 生成与时间戳反解

    private var uuidUlidView: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                SettingsSegmentedPicker(
                    selection: $idKind,
                    options: IdentifierKind.allCases.map { SettingsPickerOption($0, $0.rawValue) },
                    compact: true
                )
                SettingsSegmentedPicker(
                    selection: $idCount,
                    options: [1, 5, 10, 20].map { SettingsPickerOption($0, "\($0)") },
                    compact: true
                )
                Toggle(L10n.tr("大写"), isOn: $idUppercase).toggleStyle(.checkbox).controlSize(.small)
                Toggle(L10n.tr("去连字符"), isOn: $idNoHyphens).toggleStyle(.checkbox).controlSize(.small)
                Spacer()
                Button(L10n.tr("生成")) {
                    idList = IdentifierGeneratorService.generate(kind: idKind, count: idCount, uppercase: idUppercase, removeHyphens: idNoHyphens)
                }
                .buttonStyle(SettingsActionStyle(prominent: true))
                Button(L10n.tr("复制全部")) {
                    copyText(idList.joined(separator: "\n"))
                }
            }
            .padding(12)
            .featureCardStyle()

            ScrollView {
                VStack(spacing: 6) {
                    ForEach(idList, id: \.self) { item in
                        HStack {
                            Text(item).font(.system(size: 13, design: .monospaced)).textSelection(.enabled)
                            Spacer()
                            Button(L10n.tr("复制")) { copyText(item) }.controlSize(.small)
                        }
                        .padding(10)
                        .featureCardStyle()
                    }
                }
            }

            HStack(spacing: 10) {
                TextField(L10n.tr("粘贴 UUID v7 或 ULID 反解时间戳…"), text: $idInspectInput)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12.5, design: .monospaced))
                if let date = IdentifierGeneratorService.extractTimestamp(from: idInspectInput) {
                    Text(date.formatted(date: .numeric, time: .standard))
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .foregroundStyle(SettingsPalette.accent)
                }
            }
            .padding(12)
            .featureCardStyle()
        }
    }

    // MARK: - 5. 二维码生成

    private var qrGenView: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 12) {
                Text(L10n.tr("输入文本或链接")).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                TextEditor(text: $qrText)
                    .font(.system(size: 13))
                    .frame(height: 120)
                    .padding(6)
                    .background(SettingsPalette.canvas, in: RoundedRectangle(cornerRadius: 8))
                SettingsSegmentedPicker(
                    title: L10n.tr("纠错级别"),
                    selection: $qrLevel,
                    options: QRCodeCorrectionLevel.allCases.map { SettingsPickerOption($0, $0.rawValue) },
                    compact: true
                )
                HStack(spacing: 8) {
                    Button(L10n.tr("生成二维码")) { renderQRCode() }
                        .buttonStyle(SettingsActionStyle(prominent: true))
                    Button(L10n.tr("复制图片")) {
                        if let qrImage {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.writeObjects([qrImage])
                        }
                    }
                    .disabled(qrImage == nil)
                    Button(L10n.tr("保存 PNG")) { saveQRCodePNG() }
                        .disabled(qrImage == nil)
                }
                if let qrError {
                    Text(qrError).font(.caption).foregroundStyle(.red)
                }
                Spacer()
            }
            .padding(16)
            .featureCardStyle()

            VStack(spacing: 10) {
                if let qrImage {
                    Image(nsImage: qrImage)
                        .interpolation(.none)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 240, height: 240)
                        .padding(12)
                        .background(.white, in: RoundedRectangle(cornerRadius: 12))
                } else {
                    VStack(spacing: 8) {
                        Image(systemName: "qrcode").font(.system(size: 54)).foregroundStyle(.tertiary)
                        Text(L10n.tr("输入内容并点击生成")).font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                    .frame(width: 264, height: 264)
                }
            }
            .padding(16)
            .featureCardStyle()
        }
        .onChange(of: qrText) { _, _ in if !qrText.isEmpty { renderQRCode() } }
        .onChange(of: qrLevel) { _, _ in if !qrText.isEmpty { renderQRCode() } }
    }

    // MARK: - 6. 二维码扫码识别

    private var qrScanView: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Button(L10n.tr("粘贴剪贴板图片识别")) { scanFromPasteboard() }
                    .buttonStyle(SettingsActionStyle(prominent: true))
                Button(L10n.tr("选择图片文件…")) { scanFromFilePanel() }
            }

            if let scanError {
                Label(scanError, systemImage: "exclamationmark.circle").font(.caption).foregroundStyle(.red)
            }

            VStack(alignment: .leading, spacing: 8) {
                Text(L10n.tr("扫码结果")).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                if scannedPayloads.isEmpty {
                    Text(L10n.tr("支持粘贴截图或选择图片文件，基于系统 Vision 离线识别二维码与条形码。"))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 20)
                } else {
                    ForEach(Array(scannedPayloads.enumerated()), id: \.offset) { _, payload in
                        HStack {
                            Text(payload)
                                .font(.system(size: 13, design: .monospaced))
                                .textSelection(.enabled)
                            Spacer()
                            if let url = URL(string: payload), ["http", "https"].contains(url.scheme?.lowercased() ?? "") {
                                Button(L10n.tr("在浏览器中打开")) { NSWorkspace.shared.open(url) }.controlSize(.small)
                            }
                            Button(L10n.tr("复制")) { copyText(payload) }.controlSize(.small)
                        }
                        .padding(10)
                        .background(SettingsPalette.canvas, in: RoundedRectangle(cornerRadius: 8))
                    }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .featureCardStyle()
        }
    }

    private func renderQRCode() {
        do {
            qrImage = try QRCodeService.generateImage(text: qrText, correctionLevel: qrLevel)
            qrError = nil
        } catch {
            qrError = error.localizedDescription
        }
    }

    private func saveQRCodePNG() {
        guard let qrImage, let tiff = qrImage.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "OneBoard-QRCode.png"
        if panel.runModal() == .OK, let url = panel.url {
            try? png.write(to: url)
        }
    }

    private func scanFromPasteboard() {
        let pb = NSPasteboard.general
        if let image = NSImage(pasteboard: pb), let tiff = image.tiffRepresentation {
            performScan(data: tiff)
        } else {
            scanError = L10n.tr("剪贴板中没有可识别的图片")
        }
    }

    private func scanFromFilePanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url, let data = try? Data(contentsOf: url) {
            performScan(data: data)
        }
    }

    private func performScan(data: Data) {
        scanError = nil
        Task.detached(priority: .userInitiated) {
            do {
                let results = try QRCodeService.scanBarcodes(in: data)
                await MainActor.run {
                    if results.isEmpty {
                        scanError = L10n.tr("未在图片中识别到二维码或条形码")
                    } else {
                        scannedPayloads = results
                    }
                }
            } catch {
                await MainActor.run { scanError = error.localizedDescription }
            }
        }
    }

    // MARK: - 7. L1 离线隐私脱敏与洗表

    private var privacyCleanView: some View {
        let options = LocalTextTransformService.RedactionOptions(
            maskPhoneAndEmail: maskPhoneEmail,
            maskSecretsAndTokens: maskSecrets,
            maskIPAddresses: maskIPs,
            maskIDAndBankCards: maskIDs
        )
        let redaction = LocalTextTransformService.redact(cleanInput, options: options)
        let outputText = cleanModeIsTable
            ? LocalTextTransformService.toMarkdownTable(cleanInput)
            : redaction.output

        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                SettingsSegmentedPicker(
                    selection: $cleanModeIsTable,
                    options: [
                        SettingsPickerOption(false, L10n.tr("隐私脱敏")),
                        SettingsPickerOption(true, L10n.tr("洗成 Markdown 表格")),
                    ],
                    compact: true
                )
                if !cleanModeIsTable {
                    Toggle(L10n.tr("手机/邮箱"), isOn: $maskPhoneEmail).toggleStyle(.checkbox).controlSize(.small)
                    Toggle(L10n.tr("密钥/JWT"), isOn: $maskSecrets).toggleStyle(.checkbox).controlSize(.small)
                    Toggle(L10n.tr("IP 地址"), isOn: $maskIPs).toggleStyle(.checkbox).controlSize(.small)
                    Toggle(L10n.tr("身份证"), isOn: $maskIDs).toggleStyle(.checkbox).controlSize(.small)
                }
                Spacer()
                if !cleanModeIsTable && redaction.hitCount > 0 {
                    Text(L10n.format("已脱敏 %@ 处", String(redaction.hitCount)))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.green)
                }
                Button(L10n.tr("复制结果")) { copyText(outputText) }
                    .buttonStyle(SettingsActionStyle(prominent: true))
                    .disabled(outputText.isEmpty)
            }
            .padding(12)
            .featureCardStyle()

            HSplitView {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(L10n.tr("原始文本")).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.secondary)
                        Spacer()
                        Button(L10n.tr("粘贴")) {
                            cleanInput = NSPasteboard.general.string(forType: .string) ?? ""
                        }.controlSize(.small)
                    }
                    TextEditor(text: $cleanInput)
                        .font(.system(size: 12, design: .monospaced))
                        .padding(6)
                        .background(SettingsPalette.canvas, in: RoundedRectangle(cornerRadius: 8))
                }
                .padding(10)
                .featureCardStyle()

                VStack(alignment: .leading, spacing: 6) {
                    Text(cleanModeIsTable ? L10n.tr("Markdown 表格结果") : L10n.tr("脱敏后安全文本"))
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                    ScrollView {
                        Text(outputText.isEmpty ? L10n.tr("粘贴日志、CSV、Tab 或键值文本即可离线实时处理") : outputText)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(outputText.isEmpty ? .secondary : .primary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(8)
                    }
                    .background(SettingsPalette.canvas, in: RoundedRectangle(cornerRadius: 8))
                }
                .padding(10)
                .featureCardStyle()
            }
        }
    }

    private func copyText(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        copiedHint = L10n.tr("已复制")
    }
}
