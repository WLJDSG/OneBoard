import AppKit
import Combine
import SwiftUI

extension ScreenMemoryExplorerView {
    // MARK: - Tab 1: 问答与时间轴

    var qaAndTimelineView: some View {
        let parsed = ScreenMemoryQueryParser.parse(query)
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 10) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(SettingsPalette.accent)
                    TextField(L10n.tr("问一句或搜关键词…"), text: $query)
                        .textFieldStyle(.plain)
                        .font(.system(size: 14, weight: .medium))
                        .onSubmit { runDeepSemanticSearch() }
                    Button(isDeepSearching ? L10n.tr("思考中…") : L10n.tr("问一句")) {
                        runDeepSemanticSearch()
                    }
                    .buttonStyle(SettingsActionStyle(prominent: true))
                    .controlSize(.small)
                    .disabled(isDeepSearching || trimmedQuery.isEmpty)
                }

                HStack(spacing: 10) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(ScreenMemorySourceFilter.allCases.filter {
                                $0 == .all || ($0 == .file ? IntelligenceServices.knowledge : IntelligenceServices.memory)
                            }) { filter in
                                let selected = sourceFilter == filter
                                Button {
                                    sourceFilter = filter
                                } label: {
                                    Text(L10n.tr(filter.title))
                                        .font(.system(size: 11, weight: selected ? .semibold : .medium))
                                        .foregroundStyle(selected ? SettingsPalette.onAccent : SettingsPalette.muted)
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 3)
                                        .background(
                                            Capsule().fill(selected ? SettingsPalette.accent : SettingsPalette.hover)
                                        )
                                }
                                .buttonStyle(.plain)
                            }

                            if trimmedQuery.isEmpty {
                                Rectangle()
                                    .fill(SettingsPalette.border)
                                    .frame(width: 1, height: 12)
                                    .padding(.horizontal, 2)
                                ForEach(["最近推进的项目", "刚才和谁聊过", "刚复制过什么"], id: \.self) { suggestion in
                                    Button {
                                        query = suggestion
                                        runDeepSemanticSearch()
                                    } label: {
                                        Text(L10n.tr(suggestion))
                                            .font(.system(size: 10.5, weight: .medium))
                                            .foregroundStyle(.secondary)
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 2.5)
                                            .overlay(
                                                Capsule().strokeBorder(SettingsPalette.border, lineWidth: 1)
                                            )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }

                            if let t = parsed.timeLabel {
                                badgePill(L10n.format("时间：%@", t), color: SettingsPalette.accent)
                            }
                            if let c = parsed.colorFilter {
                                badgePill(L10n.format("色调：%@", c), color: .red)
                            }
                            if !expandedTerms.isEmpty {
                                ForEach(expandedTerms.prefix(4), id: \.self) { term in
                                    Button {
                                        query = term
                                        runDeepSemanticSearch()
                                    } label: {
                                        Text(term)
                                            .font(.system(size: 10.5, weight: .medium))
                                            .foregroundStyle(.secondary)
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 3)
                                            .background(Color.secondary.opacity(0.08), in: Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            if deepStage == 0, !isDeepSearching,
                               !trimmedQuery.isEmpty,
                               hits.count <= 2, deepHintQuery != query {
                                Button {
                                    deepHintQuery = query
                                    runDeepSemanticSearch()
                                } label: {
                                    HStack(spacing: 4) {
                                        Image(systemName: "sparkles")
                                        Text(L10n.tr("语义深搜"))
                                    }
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(SettingsPalette.accent)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(SettingsPalette.accent.opacity(0.12), in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    ScreenMemoryIndexStatusView(
                        hitCount: query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : hits.count,
                        compact: true
                    )
                    .fixedSize()
                }

                if deepStage > 0 {
                    HStack(spacing: 14) {
                        deepStageLabel(1, title: L10n.tr("检索记忆与知识库"))
                        deepStageLabel(2, title: L10n.tr("整理证据文字"))
                        deepStageLabel(3, title: L10n.tr("生成答案"))
                        Spacer()
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .featureCardStyle()

            if deepStage == 3 || !qaTurns.isEmpty {
                answerCard
                    .layoutPriority(1)
            }

            if hits.isEmpty {
                FeatureEmptyState(
                    title: "暂无匹配的记忆",
                    subtitle: "开启记录后，看过的画面、电脑里的文件与剪贴板会自动低功耗索引成记忆",
                    icon: "clock.arrow.trianglehead.counterclockwise.rotate.90"
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .featureCardStyle()
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 290), spacing: 14)], spacing: 14) {
                            ForEach(hits) { hit in
                                MemoryCardView(
                                    hit: hit,
                                    isFocused: hit.id == focusedFrameID,
                                    onPreview: { previewHit = hit },
                                    onCopyText: { text in
                                        NSPasteboard.general.clearContents()
                                        NSPasteboard.general.setString(text, forType: .string)
                                        statusBanner = L10n.tr("已复制文字")
                                    },
                                    onOpenPrimary: { openHitPrimary(hit) },
                                    onForget: {
                                        Task {
                                            try? await ScreenMemoryStore.shared.deleteFrameAsync(id: hit.frame.id)
                                            statusBanner = L10n.tr("已遗忘该条记忆")
                                            runFastSearch()
                                        }
                                    }
                                )
                                .id(hit.id)
                            }
                        }
                    }
                    .onChange(of: hits.map(\.id)) { _, ids in
                        guard let focusedFrameID, ids.contains(focusedFrameID) else { return }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) {
                            withAnimation(.easeOut(duration: 0.2)) {
                                proxy.scrollTo(focusedFrameID, anchor: .center)
                            }
                        }
                    }
                }
            }
        }
    }


    // MARK: - 答案卡（支持多轮追问对话流）

    @ViewBuilder
    var answerCard: some View {
        let latestTurn = qaTurns.last
        let earlierTurns = qaTurns.count > 1 ? Array(qaTurns.dropLast()) : []
        let parsedLatest = latestTurn.map { ScreenMemoryQAComposer.validateAnswer($0.answer) }

        VStack(alignment: .leading, spacing: 12) {
            // 顶部紧凑栏：标题 + 右侧轻量操作图标
            HStack(spacing: 8) {
                Image(systemName: "sparkles")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(SettingsPalette.accent)
                Text(qaTurns.count > 1 ? L10n.format("多轮问答 · 第 %@ 轮", String(qaTurns.count)) : L10n.tr("答案"))
                    .font(.system(size: 13, weight: .semibold))
                if deepStage == 3 && isDeepSearching {
                    ProgressView().controlSize(.mini)
                    Text(L10n.tr("生成中…")).font(.system(size: 11)).foregroundStyle(.secondary)
                }
                if let latestTurn, latestTurn.matchedFactCount > 0 {
                    Text(L10n.format("参考 %@ 条知识", String(latestTurn.matchedFactCount)))
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Color.secondary.opacity(0.08), in: Capsule())
                }
                Spacer()
                if let latestTurn, let parsed = parsedLatest, !parsed.notFound {
                    HStack(spacing: 4) {
                        Button {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(latestTurn.answer, forType: .string)
                            statusBanner = L10n.tr("已复制答案")
                        } label: {
                            Label(L10n.tr("复制"), systemImage: "doc.on.doc")
                                .font(.system(size: 11, weight: .medium))
                        }
                        .buttonStyle(SettingsActionStyle())
                        .controlSize(.small)

                        Button {
                            let subject = String(latestTurn.question.prefix(24))
                            prefilledFactSeed = FactDraftSeed(
                                category: .decision,
                                subject: subject,
                                fact: parsed.conclusion
                            )
                        } label: {
                            Label(L10n.tr("存知识"), systemImage: "bookmark")
                                .font(.system(size: 11, weight: .medium))
                        }
                        .buttonStyle(SettingsActionStyle())
                        .controlSize(.small)

                        if !hits.isEmpty {
                            Button {
                                withAnimation(.easeOut(duration: 0.18)) { showEvidence.toggle() }
                            } label: {
                                Label(showEvidence ? L10n.tr("收起证据") : L10n.format("证据 (%@)", String(min(hits.count, 6))), systemImage: "photo.on.rectangle")
                                    .font(.system(size: 11, weight: .medium))
                            }
                            .buttonStyle(SettingsActionStyle())
                            .controlSize(.small)
                        }
                    }
                }
                if !qaTurns.isEmpty {
                    Button {
                        qaTurns = []
                        lastMatchedEntities = []
                        followUpText = ""
                        expandedHistoryTurnIDs = []
                        showEvidence = false
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 22, height: 22)
                            .background(Color.secondary.opacity(0.08), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .help(L10n.tr("关闭答案"))
                }
            }

            if !earlierTurns.isEmpty {
                let offsetBase = max(1, qaTurns.count - min(2, earlierTurns.count))
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(earlierTurns.suffix(2).enumerated()), id: \.element.id) { idx, prev in
                        let turnNumber = offsetBase + idx
                        let isExpanded = expandedHistoryTurnIDs.contains(prev.id)
                        let prevConclusion = ScreenMemoryQAComposer.validateAnswer(prev.answer).conclusion
                        VStack(alignment: .leading, spacing: 6) {
                            Button {
                                withAnimation(.easeOut(duration: 0.18)) {
                                    if isExpanded {
                                        expandedHistoryTurnIDs.remove(prev.id)
                                    } else {
                                        expandedHistoryTurnIDs.insert(prev.id)
                                    }
                                }
                            } label: {
                                HStack(alignment: .center, spacing: 6) {
                                    Text(L10n.format("第 %@ 轮", String(turnNumber)))
                                        .font(.system(size: 10.5, weight: .semibold))
                                        .foregroundStyle(.secondary)
                                        .fixedSize()
                                    Text(prev.question)
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                    Text("→")
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(.tertiary)
                                    Text(prevConclusion.replacingOccurrences(of: "\n", with: " "))
                                        .font(.system(size: 11))
                                        .foregroundStyle(.tertiary)
                                        .lineLimit(1)
                                    Spacer(minLength: 4)
                                    Text(isExpanded ? L10n.tr("收起") : L10n.tr("展开"))
                                        .font(.system(size: 10.5, weight: .medium))
                                        .foregroundStyle(SettingsPalette.accent)
                                        .fixedSize()
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            if isExpanded {
                                Divider().opacity(0.35)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(L10n.format("问：%@", prev.question))
                                        .font(.system(size: 11.5, weight: .medium))
                                        .foregroundStyle(.primary)
                                        .textSelection(.enabled)
                                    StructuredAnswerBodyView(markdown: prevConclusion)
                                        .font(.system(size: 12))
                                        .foregroundStyle(.secondary)
                                }
                                .padding(.top, 2)
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(Color.secondary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
                    }
                }
            }

            if let parsed = parsedLatest {
                if parsed.notFound {
                    HStack(spacing: 8) {
                        Text(L10n.tr("未在记忆中找到相关记录。"))
                            .font(.system(size: 13.5))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button(L10n.tr("看看最近记忆")) {
                            query = ""
                            runFastSearch()
                        }
                        .buttonStyle(SettingsActionStyle())
                        .controlSize(.small)
                    }
                } else {
                    // 舒展的可滚动正文区（内容未超 340pt 时完整展开不压扁，超出后支持滚动）
                    ViewThatFits(in: .vertical) {
                        StructuredAnswerBodyView(markdown: parsed.conclusion)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.vertical, 2)

                        ScrollView {
                            StructuredAnswerBodyView(markdown: parsed.conclusion)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.vertical, 2)
                        }
                        .frame(maxHeight: 340)
                    }

                    if !parsed.sources.isEmpty {
                        HStack(alignment: .center, spacing: 8) {
                            Text(L10n.tr("来源"))
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.tertiary)
                                .fixedSize()

                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    ForEach(parsed.sources, id: \.self) { source in
                                        HStack(spacing: 5) {
                                            Image(systemName: sourceSymbolName(for: source))
                                                .font(.system(size: 10, weight: .medium))
                                                .foregroundStyle(.secondary.opacity(0.85))
                                            Text(source)
                                                .font(.system(size: 11, weight: .medium))
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                                .truncationMode(.tail)
                                        }
                                        .frame(maxWidth: 240, alignment: .leading)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                                .strokeBorder(Color.secondary.opacity(0.14), lineWidth: 0.75)
                                        )
                                        .help(source)
                                    }
                                }
                            }
                        }
                    }

                    if showEvidence, !hits.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 10) {
                                ForEach(Array(hits.prefix(6))) { hit in
                                    EvidenceThumbView(hit: hit) { previewHit = hit }
                                }
                            }
                        }
                    }

                    Divider().opacity(0.35)

                    // 极简底部追问栏
                    HStack(spacing: 8) {
                        TextField(L10n.tr("继续追问…"), text: $followUpText)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12.5))
                            .onSubmit { runFollowUp() }
                        Button {
                            runFollowUp()
                        } label: {
                            Image(systemName: "arrow.up.circle.fill")
                                .font(.system(size: 18))
                                .foregroundStyle(followUpText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isDeepSearching ? Color.secondary.opacity(0.35) : SettingsPalette.accent)
                        }
                        .buttonStyle(.plain)
                        .disabled(followUpText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isDeepSearching)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                }
            }
        }
        .padding(16)
        .featureCardStyle()
        .overlay(
            RoundedRectangle(cornerRadius: InterfaceMetrics.cardRadius, style: .continuous)
                .strokeBorder(SettingsPalette.accent.opacity(0.18), lineWidth: 1)
        )
    }

    func sourceSymbolName(for source: String) -> String {
        let lower = source.lowercased()
        if source.contains("知识库") {
            return "bookmark"
        }
        if source.contains("剪贴板") {
            return "doc.on.clipboard"
        }
        let fileExtensions = [
            ".md", ".pdf", ".pptx", ".ppt", ".docx", ".doc", ".txt", ".xlsx", ".xls",
            ".csv", ".sql", ".json", ".yaml", ".yml", ".swift", ".py", ".ts", ".js",
            ".html", ".xml", ".log"
        ]
        if source.contains("片段") || source.contains("文件") || fileExtensions.contains(where: { lower.contains($0) }) {
            return "doc.text"
        }
        return "macwindow"
    }

    struct StructuredAnswerBodyView: View {
        let markdown: String

        private enum Block: Identifiable {
            case paragraph(id: Int, text: String)
            case bullet(id: Int, marker: String, text: String)

            var id: Int {
                switch self {
                case .paragraph(let id, _), .bullet(let id, _, _): return id
                }
            }
        }

        private var splitSections: (primary: String, generalLines: [String]) {
            let lines = markdown
                .components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespaces) }
            if let idx = lines.firstIndex(where: { $0.contains("通用知识参考") }) {
                let primary = lines[..<idx].filter { !$0.isEmpty }.joined(separator: "\n")
                let rest = lines[(idx + 1)...].filter { !$0.isEmpty }
                return (primary, rest)
            }
            return (markdown, [])
        }

        private func parseBlocks(from text: String) -> [Block] {
            let lines = text
                .components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            var result: [Block] = []
            for (index, line) in lines.enumerated() {
                if line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("• ") {
                    let content = String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                    result.append(.bullet(id: index, marker: "•", text: content))
                } else if let dotRange = line.range(of: #"^\d+\.\s+"#, options: .regularExpression) {
                    let marker = String(line[..<dotRange.upperBound]).trimmingCharacters(in: .whitespaces)
                    let content = String(line[dotRange.upperBound...]).trimmingCharacters(in: .whitespaces)
                    result.append(.bullet(id: index, marker: marker, text: content))
                } else {
                    result.append(.paragraph(id: index, text: line))
                }
            }
            return result
        }

        private func inlineText(_ raw: String) -> Text {
            if let attr = try? AttributedString(
                markdown: raw,
                options: AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
            ) {
                return Text(attr)
            }
            return Text(raw)
        }

        @ViewBuilder
        private func renderBlocks(_ blocks: [Block], fontSize: CGFloat = 13.5, color: Color = .primary) -> some View {
            VStack(alignment: .leading, spacing: 7) {
                ForEach(blocks) { block in
                    switch block {
                    case .paragraph(_, let text):
                        inlineText(text)
                            .font(.system(size: fontSize))
                            .lineSpacing(fontSize < 13 ? 4.5 : 5)
                            .foregroundStyle(color)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    case .bullet(_, let marker, let text):
                        HStack(alignment: .firstTextBaseline, spacing: 7) {
                            Text(marker)
                                .font(.system(size: max(11.5, fontSize - 1), weight: .semibold))
                                .foregroundStyle(SettingsPalette.accent)
                                .frame(minWidth: 12, alignment: .leading)
                            inlineText(text)
                                .font(.system(size: fontSize))
                                .lineSpacing(4.5)
                                .foregroundStyle(color)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.leading, 4)
                    }
                }
            }
        }

        var body: some View {
            let sections = splitSections
            let primaryBlocks = parseBlocks(from: sections.primary)
            let generalBlocks = parseBlocks(from: sections.generalLines.joined(separator: "\n"))

            VStack(alignment: .leading, spacing: 10) {
                if !primaryBlocks.isEmpty {
                    renderBlocks(primaryBlocks)
                }

                if !generalBlocks.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 5) {
                            Image(systemName: "info.circle")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.secondary)
                            Text(L10n.tr("通用知识参考（非本机记录）"))
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(.secondary)
                        }

                        renderBlocks(generalBlocks, fontSize: 12.5, color: .secondary)
                    }
                    .padding(.horizontal, 11)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.secondary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Color.secondary.opacity(0.12), lineWidth: 0.75)
                    )
                }
            }
        }
    }

}
