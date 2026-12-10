import AppKit
import Combine
import SwiftUI

extension ScreenMemoryExplorerView {
    // MARK: - Tab 2: 个人知识库（关于我）

    var knowledgeBaseView: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.tr("长期个人记忆与事实"))
                        .font(.system(size: 13.5, weight: .semibold))
                    Text(L10n.tr("自动沉淀项目、偏好、文档结论与有效联系人"))
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Button {
                    guard !isDistillingFacts else { return }
                    isDistillingFacts = true
                    statusBanner = L10n.tr("正在从近期会话与本机文件中提炼知识…")
                    Task {
                        try? ScreenMemoryStore.shared.pruneNonPersonContacts()
                        _ = try? ScreenMemoryStore.shared.prunePollutedFacts()
                        _ = try? ScreenMemoryStore.shared.pruneOrphanVectors()
                        let added = await IdleIntelligenceScheduler.shared.distillKnowledgeNow()
                        await refreshFacts()
                        isDistillingFacts = false
                        statusBanner = added > 0
                            ? L10n.format("已更新 %@ 条个人知识", String(added))
                            : L10n.tr("已完成整理，暂无新增知识")
                    }
                } label: {
                    Text(isDistillingFacts ? L10n.tr("提炼中…") : L10n.tr("立即整理提炼"))
                }
                .buttonStyle(SettingsActionStyle())
                .disabled(isDistillingFacts)

                Button(L10n.tr("+ 手动添加记忆")) {
                    showingAddFactSheet = true
                }
                .buttonStyle(SettingsActionStyle(prominent: true))
            }

            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                    TextField(L10n.tr("搜索已沉淀的关于我的知识、项目、偏好或联系人…"), text: $factSearchQuery)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13.5))
                }

                HStack(spacing: 8) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            categoryChip(nil, title: L10n.tr("全部"))
                            ForEach(ScreenMemoryFactCategory.allCases) { cat in
                                categoryChip(cat, title: L10n.tr(cat.displayName))
                            }
                        }
                    }
                    Text(L10n.format("共 %@ 条", String(facts.count)))
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                        .fixedSize()
                }
            }
            .padding(14)
            .featureCardStyle()

            if facts.isEmpty {
                FeatureEmptyState(
                    title: "还没有沉淀的个人知识",
                    subtitle: "电脑空闲时会自动从你的工作会话和本机文档里提炼项目、偏好与联系人，也可以点右上角手动添加或立即提炼",
                    icon: "brain.head.profile"
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .featureCardStyle()
            } else {
                let activeFact = facts.first(where: { $0.id == selectedFactID }) ?? facts.first
                HStack(alignment: .top, spacing: 12) {
                    ScrollView {
                        LazyVStack(spacing: 6) {
                            ForEach(facts) { fact in
                                factListRow(fact, isSelected: fact.id == activeFact?.id)
                            }
                        }
                        .padding(8)
                    }
                    .frame(minWidth: 270, idealWidth: 330, maxWidth: 360, maxHeight: .infinity)
                    .featureCardStyle()

                    if let activeFact {
                        factDetailPanel(activeFact)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                            .featureCardStyle()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    func factCategoryColor(_ category: ScreenMemoryFactCategory) -> Color {
        switch category {
        case .project: return .blue
        case .person: return .teal
        case .preference: return .indigo
        case .skillTool: return .orange
        case .docKnowledge: return .purple
        case .decision: return .green
        case .learningNote: return .cyan
        case .scheduleTodo: return .mint
        case .lifeFinance: return .pink
        case .accountEnv: return .brown
        }
    }

    func categoryChip(_ category: ScreenMemoryFactCategory?, title: String) -> some View {
        let selected = selectedFactCategory == category
        let tint = category.map(factCategoryColor) ?? SettingsPalette.accent
        return Button {
            selectedFactCategory = category
        } label: {
            HStack(spacing: 4) {
                if let category {
                    Circle()
                        .fill(selected ? Color.white : factCategoryColor(category))
                        .frame(width: 5.5, height: 5.5)
                }
                Text(title)
                    .font(.system(size: 10.5, weight: selected ? .semibold : .medium))
            }
            .foregroundStyle(selected ? .white : .secondary)
            .padding(.horizontal, 9)
            .padding(.vertical, 3.5)
            .background(Capsule().fill(selected ? tint : Color.secondary.opacity(0.09)))
        }
        .buttonStyle(.plain)
    }

    func factListRow(_ fact: ScreenMemoryFactRecord, isSelected: Bool) -> some View {
        let cat = fact.categoryEnum
        let color = factCategoryColor(cat)
        let dateStr = Date(timeIntervalSince1970: fact.lastConfirmedAt).formatted(date: .abbreviated, time: .shortened)
        return Button {
            selectedFactID = fact.id
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(color)
                        .frame(width: 6.5, height: 6.5)
                    Text(fact.subject)
                        .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if fact.pinned != 0 {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 9.5))
                            .foregroundStyle(.orange)
                    }
                }

                Text(fact.fact.replacingOccurrences(of: "\n", with: " "))
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                HStack(spacing: 6) {
                    Text(L10n.tr(cat.displayName))
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(color)
                    if fact.evidenceCount > 1 {
                        Text("·")
                            .font(.system(size: 10))
                            .foregroundStyle(.quaternary)
                        Text(L10n.format("印证 %@ 次", String(fact.evidenceCount)))
                            .font(.system(size: 10))
                            .foregroundStyle(.tertiary)
                    }
                    Spacer()
                    Text(dateStr)
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isSelected ? SettingsPalette.accent.opacity(0.11) : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(isSelected ? SettingsPalette.accent.opacity(0.32) : Color.clear, lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    func factDetailPanel(_ fact: ScreenMemoryFactRecord) -> some View {
        let cat = fact.categoryEnum
        let color = factCategoryColor(cat)
        let dateStr = Date(timeIntervalSince1970: fact.lastConfirmedAt).formatted(date: .abbreviated, time: .shortened)
        let sourceRefs = fact.decodedSourceRefs
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                HStack(spacing: 5) {
                    Image(systemName: cat.symbolName)
                        .font(.system(size: 11, weight: .semibold))
                    Text(L10n.tr(cat.displayName))
                        .font(.system(size: 11, weight: .semibold))
                }
                .foregroundStyle(color)
                .padding(.horizontal, 9)
                .padding(.vertical, 3.5)
                .background(color.opacity(0.12), in: Capsule())

                if fact.evidenceCount > 1 {
                    Text(L10n.format("印证 %@ 次", String(fact.evidenceCount)))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.secondary.opacity(0.08), in: Capsule())
                }

                Spacer(minLength: 8)

                Button {
                    Task {
                        try? await ScreenMemoryStore.shared.togglePinFactAsync(id: fact.id)
                        await refreshFacts()
                    }
                } label: {
                    Label(
                        fact.pinned != 0 ? L10n.tr("已置顶") : L10n.tr("置顶"),
                        systemImage: fact.pinned != 0 ? "pin.fill" : "pin"
                    )
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(fact.pinned != 0 ? .orange : .secondary)
                }
                .buttonStyle(SettingsActionStyle())
                .controlSize(.small)

                Button {
                    editingFact = fact
                } label: {
                    Label(L10n.tr("编辑"), systemImage: "pencil")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .buttonStyle(SettingsActionStyle())
                .controlSize(.small)

                Button {
                    let targetID = fact.id
                    Task {
                        try? await ScreenMemoryStore.shared.deleteFactAsync(id: targetID)
                        await refreshFacts()
                        statusBanner = L10n.tr("已遗忘该条个人知识")
                    }
                } label: {
                    Label(L10n.tr("遗忘"), systemImage: "trash")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .buttonStyle(SettingsActionStyle())
                .controlSize(.small)
            }

            Text(fact.subject)
                .font(.system(size: 17, weight: .semibold))
                .textSelection(.enabled)

            Divider().opacity(0.4)

            ScrollView {
                Text(fact.fact)
                    .font(.system(size: 13.5))
                    .lineSpacing(5.5)
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if !sourceRefs.isEmpty {
                Divider().opacity(0.4)
                VStack(alignment: .leading, spacing: 6) {
                    Text(L10n.tr("知识来源"))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(sourceRefs.prefix(4), id: \.self) { ref in
                                let isPath = ref.hasPrefix("/")
                                let fileName = isPath ? URL(fileURLWithPath: ref).lastPathComponent : ref
                                HStack(spacing: 6) {
                                    Button {
                                        if isPath {
                                            let url = URL(fileURLWithPath: ref)
                                            if FileManager.default.fileExists(atPath: ref) {
                                                NSWorkspace.shared.open(url)
                                            }
                                        } else {
                                            query = fact.subject
                                            selectedTab = .qa
                                            runFastSearch()
                                        }
                                    } label: {
                                        HStack(spacing: 4) {
                                            Image(systemName: isPath ? "doc.text" : "sparkles")
                                                .font(.system(size: 10.5))
                                            Text(isPath ? fileName : L10n.tr("在回想中查看相关记录"))
                                                .font(.system(size: 11, weight: .medium))
                                                .lineLimit(1)
                                            Image(systemName: "arrow.up.right")
                                                .font(.system(size: 9, weight: .semibold))
                                                .foregroundStyle(.tertiary)
                                        }
                                        .foregroundStyle(.primary)
                                    }
                                    .buttonStyle(.plain)

                                    if isPath && FileManager.default.fileExists(atPath: ref) {
                                        Button {
                                            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: ref)])
                                        } label: {
                                            Image(systemName: "folder")
                                                .font(.system(size: 10.5))
                                                .foregroundStyle(.secondary)
                                        }
                                        .buttonStyle(.plain)
                                        .help(L10n.tr("在 Finder 中显示"))
                                    }
                                }
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                            }
                        }
                    }
                }
            }

            HStack {
                Text(L10n.format("最近更新于 %@", dateStr))
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                Spacer()
            }
        }
        .padding(18)
    }


    func refreshFacts() async {
        await Task.detached(priority: .utility) {
            try? ScreenMemoryStore.shared.pruneNonPersonContacts()
            _ = try? ScreenMemoryStore.shared.prunePollutedFacts()
        }.value
        facts = await ScreenMemoryStore.shared.fetchFactsAsync(
            category: selectedFactCategory,
            query: factSearchQuery,
            limit: 200
        )
        if selectedFactID == nil || !facts.contains(where: { $0.id == selectedFactID }) {
            selectedFactID = facts.first?.id
        }
    }

}
