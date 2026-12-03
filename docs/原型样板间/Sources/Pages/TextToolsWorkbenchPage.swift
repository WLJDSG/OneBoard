import SwiftUI

struct TextToolsWorkbenchPrototypeView: View {
    @ObservedObject var state: PrototypeState
    /// 展开的折叠块以「该段首行下标」为键，默认折叠超过 6 行的未变更段。
    @State private var expandedFolds: Set<Int> = []

    var body: some View {
        HStack(spacing: 0) {
            sidebar

            VStack(spacing: 14) {
                header

                toolBody
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 18)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var header: some View {
        HStack(spacing: 12) {
            SettingsBadgeIcon(symbol: state.selectedTextTool.icon, color: state.selectedTextTool.color, size: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(currentCategory.title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                Text(state.selectedTextTool.rawValue)
                    .font(.system(size: 20, weight: .semibold))
            }
            if state.selectedTextTool.isNewModule {
                Text("模块六 · 新增")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(SettingsPalette.accent)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(SettingsPalette.accent.opacity(0.12), in: Capsule())
            }
            Spacer()
            if state.toolsLayout == "C" { toolMenu }
            if state.selectedTextTool == .qrScan {
                Button("框选屏幕扫码") {}
                    .buttonStyle(SettingsActionStyle(prominent: true))
            }
        }
    }

    @ViewBuilder
    private var sidebar: some View {
        switch state.toolsLayout {
        case "B": accordionSidebar
        case "C": categorySidebar
        default: railSidebar
        }
    }

    private var currentCategory: ProtoToolCategory {
        ProtoToolCategory.category(for: state.selectedTextTool)
    }

    private func select(_ category: ProtoToolCategory) {
        if !category.tools.contains(state.selectedTextTool), let first = category.tools.first {
            state.selectedTextTool = first
        }
    }

    /// 方案 A：左侧图标轨道选分类，右侧列出该分类的工具。
    private var railSidebar: some View {
        HStack(spacing: 0) {
            VStack(spacing: 6) {
                ForEach(ProtoToolCategory.allCases) { category in
                    Button { select(category) } label: {
                        VStack(spacing: 3) {
                            Image(systemName: category.icon).font(.system(size: 14, weight: .medium))
                            Text(category.title).font(.system(size: 9, weight: .medium)).lineLimit(1)
                        }
                        .frame(width: 56, height: 50)
                        .foregroundStyle(currentCategory == category ? SettingsPalette.accent : SettingsPalette.muted)
                        .background(currentCategory == category ? SettingsPalette.accent.opacity(0.12) : .clear,
                                    in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 10)
            .frame(width: 70)

            Divider().opacity(0.6)

            VStack(alignment: .leading, spacing: 2) {
                Text(currentCategory.title)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 12)
                    .padding(.top, 12)
                    .padding(.bottom, 6)
                ScrollView {
                    VStack(alignment: .leading, spacing: 1) {
                        ForEach(currentCategory.tools) { tool in
                            toolRow(tool)
                        }
                    }
                    .padding(.bottom, 8)
                }
                .scrollIndicators(.hidden)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .frame(width: 246)
        .frame(maxHeight: .infinity)
        .featureCardStyle()
        .padding(.leading, 18)
        .padding(.vertical, 16)
    }

    /// 方案 B：单列侧栏，选中的分类就地展开工具，其他分类收起。
    private var accordionSidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            WorkspaceSidebarBrand()
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    sectionHeader("分类")
                    ForEach(ProtoToolCategory.allCases) { category in
                        categoryButton(category, showsChevron: true)
                        if currentCategory == category {
                            VStack(alignment: .leading, spacing: 1) {
                                ForEach(category.tools) { tool in
                                    toolRow(tool)
                                }
                            }
                            .padding(.leading, 8)
                            .padding(.vertical, 2)
                        }
                    }
                }
            }
            .scrollIndicators(.hidden)
        }
        .padding(14)
        .padding(.top, 10)
        .frame(width: 214)
        .frame(maxHeight: .infinity)
        .featureCardStyle()
        .padding(.leading, 18)
        .padding(.vertical, 16)
    }

    /// 方案 C：侧栏只放分类，工具用标题右侧的下拉切换。
    private var categorySidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            WorkspaceSidebarBrand()
            ScrollView {
                VStack(alignment: .leading, spacing: 3) {
                    sectionHeader("分类")
                    ForEach(ProtoToolCategory.allCases) { category in
                        categoryButton(category, showsChevron: false)
                    }
                }
            }
            .scrollIndicators(.hidden)
        }
        .padding(14)
        .padding(.top, 10)
        .frame(width: 214)
        .frame(maxHeight: .infinity)
        .featureCardStyle()
        .padding(.leading, 18)
        .padding(.vertical, 16)
    }

    private func categoryButton(_ category: ProtoToolCategory, showsChevron: Bool) -> some View {
        let selected = currentCategory == category
        return Button { select(category) } label: {
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(category.color.opacity(0.14))
                    .frame(width: 22, height: 22)
                    .overlay(Image(systemName: category.icon)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(category.color))
                Text(category.title).font(.system(size: 12.5, weight: .medium))
                Spacer(minLength: 0)
                if showsChevron {
                    Image(systemName: selected ? "chevron.down" : "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 30)
            .foregroundStyle(selected ? SettingsPalette.accent : SettingsPalette.ink)
            .background(selected ? SettingsPalette.accent.opacity(0.10) : .clear,
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func toolRow(_ tool: ProtoTextTool) -> some View {
        let selected = state.selectedTextTool == tool
        return Button { state.selectedTextTool = tool } label: {
            HStack(spacing: 8) {
                Image(systemName: tool.icon)
                    .font(.system(size: 11, weight: .medium))
                    .frame(width: 15)
                    .foregroundStyle(tool.color)
                Text(tool.rawValue)
                    .font(.system(size: 12, weight: selected ? .semibold : .regular))
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 9)
            .frame(height: 26)
            .foregroundStyle(selected ? SettingsPalette.accent : SettingsPalette.ink)
            .background(selected ? SettingsPalette.accent.opacity(0.12) : .clear,
                        in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 4)
    }

    private var toolMenu: some View {
        Menu {
            ForEach(currentCategory.tools) { tool in
                Button(tool.rawValue) { state.selectedTextTool = tool }
            }
        } label: {
            HStack(spacing: 6) {
                Text("切换工具").font(.system(size: 12, weight: .medium))
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .frame(height: InterfaceMetrics.controlHeight)
            .background(SettingsPalette.hover, in: RoundedRectangle(cornerRadius: InterfaceMetrics.controlRadius))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
    }

    private func sectionHeader(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .padding(.bottom, 4)
    }

    @ViewBuilder
    private var toolBody: some View {
        switch state.selectedTextTool {
        case .diff:
            diffWorkbench
        case .regex:
            regexWorkbench
        case .cron:
            cronWorkbench
        case .uuidUlid:
            uuidUlidWorkbench
        case .qrGen:
            qrGenWorkbench
        case .qrScan:
            qrScanWorkbench
        default:
            existingToolOverview
        }
    }

    // MARK: - 1. 文本 Diff 对比（git / VS Code 风格）

    private var diffWorkbench: some View {
        let rows = gitDiffRows()
        return VStack(spacing: 12) {
            HStack(spacing: 10) {
                SettingsSegmentedPicker(
                    selection: $state.diffUnified,
                    options: [
                        SettingsPickerOption(false, "左右分栏"),
                        SettingsPickerOption(true, "统一视图"),
                    ],
                    compact: true
                )
                Spacer()
                diffStatChip(rows: rows)
                Button("复制 Unified Diff") {}
                    .buttonStyle(SettingsActionStyle())
            }
            .padding(10)
            .featureCardStyle()

            HStack(alignment: .top, spacing: 10) {
                diffInputCard(title: "原始文本", text: $state.diffLeft)
                diffInputCard(title: "修改后文本", text: $state.diffRight)
            }
            .frame(height: 128)

            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.triangle.branch")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                    Text("差异结果").font(.system(size: 11.5, weight: .semibold))
                    Spacer()
                    if rows.allSatisfy({ $0.kind == .context || $0.kind == .hunk }) {
                        Text("两边内容一致").font(.system(size: 10.5)).foregroundStyle(.secondary)
                    } else {
                        Text(state.diffUnified ? "双行号 · 改动到字符" : "左侧原始 / 右侧修改")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.tertiary)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                Divider().opacity(0.4)

                if state.diffLeft.isEmpty && state.diffRight.isEmpty {
                    diffEmptyState
                } else if state.diffUnified {
                    unifiedDiff(rows)
                } else {
                    splitDiff(rows)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(SettingsPalette.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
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
                .background(SettingsPalette.canvas, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .padding(9)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(SettingsPalette.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(SettingsPalette.border)
        )
    }

    private func diffStatChip(rows: [ProtoDiffRow]) -> some View {
        let added = rows.filter { $0.kind == .added }.count
        let removed = rows.filter { $0.kind == .removed }.count
        let greenSlots = Int((Double(added) / Double(max(added + removed, 1)) * 5).rounded())
        return HStack(spacing: 7) {
            Text("+\(added)").foregroundStyle(ProtoDiffPalette.addedInk)
            Text("−\(removed)").foregroundStyle(ProtoDiffPalette.removedInk)
            HStack(spacing: 2) {
                ForEach(0..<5, id: \.self) { index in
                    RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                        .fill(barColor(index: index, greenSlots: greenSlots, removed: removed))
                        .frame(width: 7, height: 7)
                }
            }
        }
        .font(.system(size: 11, weight: .semibold, design: .monospaced))
    }

    private func barColor(index: Int, greenSlots: Int, removed: Int) -> Color {
        if index < greenSlots { return ProtoDiffPalette.addedInk.opacity(0.7) }
        if index < greenSlots + min(5 - greenSlots, removed) {
            return ProtoDiffPalette.removedInk.opacity(0.6)
        }
        return Color.secondary.opacity(0.16)
    }

    private var diffEmptyState: some View {
        VStack(spacing: 5) {
            Image(systemName: "text.magnifyingglass")
                .font(.system(size: 20, weight: .light))
                .foregroundStyle(.tertiary)
            Text("把两段文本贴进上面的框").font(.system(size: 12, weight: .medium))
            Text("差异按行号逐行标出，改到的字符会加深高亮")
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.vertical, 18)
    }

    // MARK: 统一视图

    private func unifiedDiff(_ rows: [ProtoDiffRow]) -> some View {
        ScrollView([.vertical, .horizontal]) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(displayRows(rows)) { row in
                    if row.kind == .fold {
                        foldRow(row)
                    } else if row.kind == .hunk {
                        Text(row.text)
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 10)
                            .padding(.top, 7)
                            .padding(.bottom, 3)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(SettingsPalette.canvas.opacity(0.75))
                    } else {
                        unifiedRow(row)
                    }
                }
            }
            .padding(.bottom, 6)
        }
    }

    private func unifiedRow(_ row: ProtoDiffRow) -> some View {
        HStack(spacing: 0) {
            Text(row.oldNumber.map(String.init) ?? "")
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(width: 30, alignment: .trailing)
            Text(row.newNumber.map(String.init) ?? "")
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(width: 30, alignment: .trailing)
                .padding(.trailing, 7)
            Rectangle().fill(SettingsPalette.border).frame(width: 1, height: 20)
            Text(row.sign)
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(row.kind == .added ? ProtoDiffPalette.addedInk : ProtoDiffPalette.removedInk)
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
    }

    // MARK: 左右分栏

    private func splitDiff(_ rows: [ProtoDiffRow]) -> some View {
        let body = rows.filter { $0.kind != .hunk }
        return ScrollView([.vertical, .horizontal]) {
            HStack(alignment: .top, spacing: 0) {
                splitColumn(title: "原始", rows: body, side: .left)
                Rectangle().fill(SettingsPalette.border).frame(width: 1)
                splitColumn(title: "修改后", rows: body, side: .right)
            }
        }
    }

    private func splitColumn(title: String, rows: [ProtoDiffRow], side: ProtoDiffSide) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(SettingsPalette.canvas.opacity(0.75))
            ForEach(rows) { row in
                splitRow(row, side: side)
            }
        }
        .frame(width: 292, alignment: .leading)
    }

    private func splitRow(_ row: ProtoDiffRow, side: ProtoDiffSide) -> some View {
        let shows: Bool = {
            switch (side, row.kind) {
            case (.left, .removed), (.right, .added): return true
            case (_, .context): return true
            default: return false
            }
        }()
        let number = side == .left ? row.oldNumber : row.newNumber
        return HStack(spacing: 0) {
            Text(number.map(String.init) ?? "")
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(.tertiary)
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

    /// 连续未变更超过 6 行时只留首尾各 2 行，中间折成一行可点开的提示。
    private func displayRows(_ rows: [ProtoDiffRow]) -> [ProtoDiffRow] {
        var out: [ProtoDiffRow] = []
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
                out.append(ProtoDiffRow(kind: .fold, oldNumber: nil, newNumber: nil, sign: "",
                                        segments: [ProtoDiffSegment(text: "", changed: false)],
                                        foldAnchor: index, foldCount: count - 4))
                out.append(rows[end - 2])
                out.append(rows[end - 1])
            } else {
                out.append(contentsOf: rows[index..<end])
            }
            index = end
        }
        return out
    }

    private func foldRow(_ row: ProtoDiffRow) -> some View {
        Button {
            if expandedFolds.contains(row.foldAnchor) {
                expandedFolds.remove(row.foldAnchor)
            } else {
                expandedFolds.insert(row.foldAnchor)
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "ellipsis")
                    .font(.system(size: 9, weight: .semibold))
                Text("展开 \(row.foldCount) 行未变更内容")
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

    private func rowBackground(_ kind: ProtoDiffRow.Kind) -> Color {
        switch kind {
        case .added: return ProtoDiffPalette.addedLine
        case .removed: return ProtoDiffPalette.removedLine
        default: return .clear
        }
    }

    private func attributed(_ row: ProtoDiffRow) -> AttributedString {
        var out = AttributedString()
        for segment in row.segments {
            var piece = AttributedString(segment.text.isEmpty ? " " : segment.text)
            if segment.changed {
                piece.backgroundColor = row.kind == .added
                    ? ProtoDiffPalette.addedInline
                    : ProtoDiffPalette.removedInline
            }
            out.append(piece)
        }
        return out
    }

    // MARK: diff 计算

    private struct ProtoDiffSegment {
        let text: String
        let changed: Bool
    }

    private struct ProtoDiffRow: Identifiable {
        enum Kind { case context, removed, added, hunk, fold }
        let id = UUID()
        let kind: Kind
        let oldNumber: Int?
        let newNumber: Int?
        let sign: String
        let segments: [ProtoDiffSegment]
        var foldAnchor: Int = 0
        var foldCount: Int = 0
        var text: String { segments.map(\.text).joined() }
    }

    private enum ProtoDiffSide { case left, right }

    private enum ProtoDiffPalette {
        static let addedLine = Color.green.opacity(0.075)
        static let removedLine = Color.red.opacity(0.06)
        static let addedInline = Color.green.opacity(0.42)
        static let removedInline = Color.red.opacity(0.38)
        static let addedInk = Color.green
        static let removedInk = Color.red
    }

    private func gitDiffRows() -> [ProtoDiffRow] {
        let oldLines = state.diffLeft.components(separatedBy: "\n")
        let newLines = state.diffRight.components(separatedBy: "\n")
        let difference = newLines.difference(from: oldLines)
        var removedOffsets = Set<Int>()
        var insertedOffsets = Set<Int>()
        for change in difference {
            switch change {
            case .remove(let offset, _, _): removedOffsets.insert(offset)
            case .insert(let offset, _, _): insertedOffsets.insert(offset)
            }
        }

        struct Raw {
            let kind: ProtoDiffRow.Kind
            let old: Int?
            let new: Int?
            let text: String
        }
        var raw: [Raw] = []
        var oldIndex = 0
        var newIndex = 0
        while oldIndex < oldLines.count || newIndex < newLines.count {
            if oldIndex < oldLines.count, removedOffsets.contains(oldIndex) {
                raw.append(Raw(kind: .removed, old: oldIndex + 1, new: nil, text: oldLines[oldIndex]))
                oldIndex += 1
            } else if newIndex < newLines.count, insertedOffsets.contains(newIndex) {
                raw.append(Raw(kind: .added, old: nil, new: newIndex + 1, text: newLines[newIndex]))
                newIndex += 1
            } else if oldIndex < oldLines.count, newIndex < newLines.count {
                raw.append(Raw(kind: .context, old: oldIndex + 1, new: newIndex + 1, text: newLines[newIndex]))
                oldIndex += 1
                newIndex += 1
            } else if oldIndex < oldLines.count {
                raw.append(Raw(kind: .removed, old: oldIndex + 1, new: nil, text: oldLines[oldIndex]))
                oldIndex += 1
            } else {
                raw.append(Raw(kind: .added, old: nil, new: newIndex + 1, text: newLines[newIndex]))
                newIndex += 1
            }
        }

        var rows: [ProtoDiffRow] = []
        var index = 0
        while index < raw.count {
            if raw[index].kind == .context {
                let line = raw[index]
                rows.append(ProtoDiffRow(kind: .context, oldNumber: line.old, newNumber: line.new,
                                         sign: " ", segments: [ProtoDiffSegment(text: line.text, changed: false)]))
                index += 1
                continue
            }

            var removedBlock: [Raw] = []
            while index < raw.count, raw[index].kind == .removed {
                removedBlock.append(raw[index]); index += 1
            }
            var addedBlock: [Raw] = []
            while index < raw.count, raw[index].kind == .added {
                addedBlock.append(raw[index]); index += 1
            }

            let oldStart = removedBlock.first?.old ?? ((rows.last?.oldNumber ?? 0) + 1)
            let newStart = addedBlock.first?.new ?? ((rows.last?.newNumber ?? 0) + 1)
            rows.append(ProtoDiffRow(
                kind: .hunk, oldNumber: nil, newNumber: nil, sign: "",
                segments: [ProtoDiffSegment(text: "@@ -\(oldStart),\(removedBlock.count) +\(newStart),\(addedBlock.count) @@",
                                            changed: false)]
            ))

            for (offset, line) in removedBlock.enumerated() {
                let segments = offset < addedBlock.count
                    ? inlineSegments(old: line.text, new: addedBlock[offset].text, keepOld: true)
                    : [ProtoDiffSegment(text: line.text, changed: true)]
                rows.append(ProtoDiffRow(kind: .removed, oldNumber: line.old, newNumber: nil, sign: "-", segments: segments))
            }
            for (offset, line) in addedBlock.enumerated() {
                let segments = offset < removedBlock.count
                    ? inlineSegments(old: removedBlock[offset].text, new: line.text, keepOld: false)
                    : [ProtoDiffSegment(text: line.text, changed: true)]
                rows.append(ProtoDiffRow(kind: .added, oldNumber: nil, newNumber: line.new, sign: "+", segments: segments))
            }
        }
        return rows
    }

    private func inlineSegments(old: String, new: String, keepOld: Bool) -> [ProtoDiffSegment] {
        let oldChars = Array(old)
        let newChars = Array(new)
        let difference = newChars.difference(from: oldChars)
        var changed = Set<Int>()
        for change in difference {
            switch change {
            case .remove(let offset, _, _): if keepOld { changed.insert(offset) }
            case .insert(let offset, _, _): if !keepOld { changed.insert(offset) }
            }
        }
        let chars = keepOld ? oldChars : newChars
        guard !chars.isEmpty else { return [ProtoDiffSegment(text: "", changed: false)] }

        var segments: [ProtoDiffSegment] = []
        var buffer = ""
        var bufferChanged = changed.contains(0)
        for (offset, char) in chars.enumerated() {
            let isChanged = changed.contains(offset)
            if isChanged != bufferChanged, !buffer.isEmpty {
                segments.append(ProtoDiffSegment(text: buffer, changed: bufferChanged))
                buffer = ""
            }
            bufferChanged = isChanged
            buffer.append(char)
        }
        if !buffer.isEmpty {
            segments.append(ProtoDiffSegment(text: buffer, changed: bufferChanged))
        }
        return segments
    }

    private var regexWorkbench: some View {
        let matches = evaluateRegexMatches()
        return VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                Text("正则表达式（可直接修改实时测试）").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.secondary)
                TextField("输入正则", text: $state.regexPattern)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 13, design: .monospaced))
                Text("测试文本").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.secondary)
                TextField("输入测试文本", text: $state.regexSample)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 13))
            }
            .padding(14)
            .featureCardStyle()

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("实时命中结果（共 \(matches.count) 处）").font(.system(size: 13, weight: .semibold))
                    Spacer()
                    Text("后台异步执行 + 超时保护").font(.system(size: 11)).foregroundStyle(.secondary)
                }
                if matches.isEmpty {
                    Text("无匹配项或正则表达式语法无效").font(.system(size: 12)).foregroundStyle(.secondary)
                } else {
                    ForEach(Array(matches.enumerated()), id: \.offset) { idx, item in
                        HStack {
                            Text("#\(idx + 1)").font(.system(size: 11, weight: .bold, design: .monospaced)).foregroundStyle(SettingsPalette.accent)
                            Text(item).font(.system(size: 12.5, design: .monospaced))
                            Spacer()
                        }
                        .padding(8)
                        .background(SettingsPalette.canvas, in: RoundedRectangle(cornerRadius: 7))
                    }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .featureCardStyle()
        }
    }

    private func evaluateRegexMatches() -> [String] {
        guard let regex = try? NSRegularExpression(pattern: state.regexPattern) else { return [] }
        let ns = state.regexSample as NSString
        return regex.matches(in: state.regexSample, range: NSRange(location: 0, length: ns.length)).map {
            ns.substring(with: $0.range)
        }
    }

    private var cronWorkbench: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    TextField("5/6 段 Cron 表达式", text: $state.cronExpression)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 14, weight: .medium, design: .monospaced))
                    Button("工作日 09:00") { state.cronExpression = "0 9 * * 1-5" }
                    Button("每 15 分钟") { state.cronExpression = "*/15 * * * *" }
                    Button("每天零点") { state.cronExpression = "0 0 * * *" }
                }
                Text("语义解析：\(describeCron(state.cronExpression))")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(SettingsPalette.accent)
            }
            .padding(14)
            .featureCardStyle()

            VStack(alignment: .leading, spacing: 8) {
                Text("未来触发时间预览（本地时区）").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                Text("1. 2026-12-04 09:00:00（周五）\n2. 2026-12-07 09:00:00（周一）\n3. 2026-12-08 09:00:00（周二）\n4. 2026-12-09 09:00:00（周三）\n5. 2026-12-10 09:00:00（周四）")
                    .font(.system(size: 12.5, design: .monospaced))
                    .lineSpacing(5)
            }
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .featureCardStyle()
        }
    }

    private func describeCron(_ expr: String) -> String {
        switch expr.trimmingCharacters(in: .whitespaces) {
        case "0 9 * * 1-5": return "每个工作日上午 09:00 执行"
        case "*/15 * * * *": return "每隔 15 分钟执行一次"
        case "0 0 * * *": return "每天 00:00 执行一次"
        default: return "自定义 5/6 段定时表达式（已识别 \(expr.split(separator: " ").count) 段）"
        }
    }

    private var uuidUlidWorkbench: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                SettingsSegmentedPicker(
                    selection: $state.idKind,
                    options: ["UUID v4", "UUID v7", "ULID"].map { SettingsPickerOption($0, $0) },
                    compact: true
                )
                SettingsSegmentedPicker(
                    selection: $state.idCount,
                    options: ["1", "5", "10", "20"].map { SettingsPickerOption($0, $0) },
                    compact: true
                )
                Toggle("大写", isOn: $state.idUppercase).toggleStyle(.checkbox).controlSize(.small)
                Toggle("去连字符", isOn: $state.idNoHyphens).toggleStyle(.checkbox).controlSize(.small)
                Spacer()
                Button("生成") { state.regenerateIdentifiers() }
                    .buttonStyle(SettingsActionStyle(prominent: true))
                Button("复制全部") {}
            }
            .padding(12)
            .featureCardStyle()

            ScrollView {
                VStack(spacing: 6) {
                    ForEach(state.generatedIDs, id: \.self) { row in
                        HStack {
                            Text(row).font(.system(size: 13, design: .monospaced)).textSelection(.enabled)
                            Spacer()
                            Button("复制") {}
                        }
                        .padding(10)
                        .featureCardStyle()
                    }
                }
            }

            HStack(spacing: 10) {
                TextField("粘贴 UUID v7 或 ULID 反解时间戳…", text: .constant(""))
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12.5, design: .monospaced))
                Text("2026-12-04 05:45:00")
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            .padding(12)
            .featureCardStyle()
        }
    }

    private var qrGenWorkbench: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 10) {
                Text("二维码内容").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                TextField("输入网址或文本", text: $state.qrContent).textFieldStyle(.roundedBorder)
                SettingsSegmentedPicker(
                    title: "纠错级别",
                    selection: $state.qrCorrection,
                    options: ["L", "M", "Q", "H"].map { SettingsPickerOption($0, $0) },
                    compact: true
                )
                HStack {
                    Button("复制二维码图片") {}.buttonStyle(SettingsActionStyle(prominent: true))
                    Button("保存 PNG") {}
                }
                Spacer()
            }
            .padding(16)
            .featureCardStyle()

            VStack(spacing: 10) {
                Image(systemName: "qrcode").font(.system(size: 112)).foregroundStyle(SettingsPalette.ink)
                Text("CoreImage 矢量无锯齿渲染").font(.system(size: 11)).foregroundStyle(.secondary)
            }
            .frame(width: 240, height: 240)
            .featureCardStyle()
        }
    }

    private var qrScanWorkbench: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Button("框选屏幕扫码（复用截图选区）") {}.buttonStyle(SettingsActionStyle(prominent: true))
                Button("粘贴剪贴板图片") {}
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("Vision 条码识别结果").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                HStack {
                    Text("oneboard://release/1.1.0")
                        .font(.system(size: 13, design: .monospaced))
                    Spacer()
                    Button("打开链接") {}
                    Button("复制") {}
                }
                .padding(10)
                .background(SettingsPalette.canvas, in: RoundedRectangle(cornerRadius: 8))
            }
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .featureCardStyle()
        }
    }

    private var existingToolOverview: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("现有 \(state.selectedTextTool.rawValue) 工作区保持原有左右双栏与独立内存草稿机制不变。")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
            HSplitView {
                VStack(alignment: .leading, spacing: 6) {
                    Text("输入区").font(.system(size: 12, weight: .semibold))
                    Text("支持快捷键读取原应用选文，草稿按工具隔离保留在内存。")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(14).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).featureCardStyle()

                VStack(alignment: .leading, spacing: 6) {
                    Text("结果区").font(.system(size: 12, weight: .semibold))
                    Text("支持放大阅读、一键复制、用作输入与编码反向转换。")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(14).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).featureCardStyle()
            }
        }
    }
}
