import AppKit
import SwiftUI

struct AIProviderSettingsCard: View {
    let profile: AIProviderProfile
    let active: Bool
    let switching: Bool
    let isSwitchingThis: Bool
    let isRefreshing: Bool
    let snapshot: AIQuotaSnapshot?
    let error: String?
    let today: AITokenTotals?
    let total: AITokenTotals?
    let codexAccount: CodexAccountProfile?
    let officialQuota: AIProviderQuotaPresentation
    let quickModels: [String]
    let isLoadingModels: Bool
    var dragHandle: AnyView? = nil
    var allowsEditSupplier: Bool = true
    var removeActionTitle: String = L10n.tr("删除供应商")
    let onSwitch: () -> Void
    let onRefresh: () -> Void
    let onEdit: () -> Void
    let onClone: () -> Void
    let onDelete: () -> Void
    let onManageAccount: (() -> Void)?
    let onQuickSelectModel: (String) -> Void
    let onLoadQuickModels: () -> Void
    var quickModelError: String? = nil
    var onRetryQuickModels: () -> Void = {}

    @State private var hovered = false
    @State private var menuHovered = false
    @State private var refreshHovered = false
    @State private var showModelPopover = false
    @State private var modelSearch = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var usesServer: Bool { snapshot?.totalTokens != nil }

    private var hostName: String? {
        guard profile.kind == .custom else { return nil }
        return URLComponents(string: profile.baseURL)?.host ?? (profile.baseURL.isEmpty ? nil : profile.baseURL)
    }

    private var websiteDestination: URL? {
        guard let raw = profile.websiteURL?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty,
              let url = URL(string: raw),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            return nil
        }
        return url
    }

    private var formatBadgeText: String {
        if profile.kind == .official {
            return L10n.tr("官方账号")
        }
        let format = profile.apiFormat ?? .defaultValue(for: profile.client)
        switch format {
        case .anthropic: return "Anthropic"
        case .openAIChat: return "OpenAI Chat"
        case .openAIResponses: return "Responses"
        case .geminiNative: return "Gemini"
        }
    }

    private var badgeVisual: (symbol: String, color: Color) {
        if profile.kind == .official {
            return ("building.columns", SettingsPalette.accent)
        }
        let id = profile.presetID?.lowercased() ?? ""
        let host = hostName?.lowercased() ?? ""
        if id.contains("deepseek") || host.contains("deepseek") {
            return ("square.stack.3d.up", .cyan)
        }
        if id.contains("anthropic") || host.contains("anthropic") {
            return ("bubble.left.and.text.bubble.right", .orange)
        }
        return ("square.stack.3d.up", SettingsPalette.teal)
    }

    var body: some View {
        SettingsCard {
            VStack(alignment: .leading, spacing: 12) {
                headerRow
                if profile.kind == .official {
                    officialBody
                } else {
                    customBody
                }
            }
            .padding(16)
        }
        .background(
            active ? SettingsPalette.accent.opacity(0.025) : .clear,
            in: RoundedRectangle(cornerRadius: InterfaceMetrics.cardRadius)
        )
        .overlay(
            RoundedRectangle(cornerRadius: InterfaceMetrics.cardRadius)
                .strokeBorder(
                    active
                        ? SettingsPalette.accent.opacity(0.45)
                        : (hovered ? SettingsPalette.accent.opacity(0.32) : .clear),
                    lineWidth: active ? 1.25 : 1
                )
        )
        .animation(reduceMotion ? nil : InterfaceMotion.feedback, value: hovered)
        .onHover { hovered = $0 }
    }

    private var headerRow: some View {
        HStack(alignment: .center, spacing: 12) {
            if let dragHandle {
                dragHandle
            }

            AIVendorBadgeView(brand: AIVendorBrand.from(profile: profile), size: 38)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(profile.title)
                        .font(.system(size: 14.5, weight: .semibold))
                        .lineLimit(1)
                        .help(profile.title)

                    if active {
                        HStack(spacing: 4) {
                            Circle()
                                .fill(SettingsPalette.teal)
                                .frame(width: 5.5, height: 5.5)
                            Text(L10n.tr("使用中"))
                                .font(.system(size: 10.5, weight: .semibold))
                        }
                        .foregroundStyle(SettingsPalette.teal)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(SettingsPalette.teal.opacity(0.1), in: Capsule())
                    }

                    Text(formatBadgeText)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.primary.opacity(0.05), in: Capsule())

                    if profile.client == .antigravity {
                        Text(L10n.tr("仅 CLI"))
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(SettingsPalette.accent)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(SettingsPalette.accent.opacity(0.08), in: Capsule())
                    }
                }

                quickModelButton

                if let note = profile.note, !note.isEmpty {
                    Text(note)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .help(note)
                }
            }
            .layoutPriority(1)

            Spacer(minLength: 6)

            if !active {
                Button(action: onSwitch) {
                    if isSwitchingThis {
                        HStack(spacing: 5) {
                            ProgressView().controlSize(.small)
                            Text(L10n.tr("切换中…"))
                        }
                    } else {
                        Text(L10n.tr("切换"))
                    }
                }
                .buttonStyle(SettingsActionStyle())
                .disabled(switching)
            }

            Button(action: onRefresh) {
                Group {
                    if isRefreshing {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 12, weight: .medium))
                    }
                }
                .frame(width: InterfaceMetrics.controlHeight, height: InterfaceMetrics.controlHeight)
                .foregroundStyle(refreshHovered ? SettingsPalette.ink : SettingsPalette.muted)
                .background(
                    refreshHovered ? SettingsPalette.hover : .clear,
                    in: RoundedRectangle(cornerRadius: InterfaceMetrics.controlRadius, style: .continuous)
                )
            }
            .buttonStyle(.plain)
            .disabled(isRefreshing)
            .onHover { refreshHovered = $0 }
            .help(L10n.tr("刷新额度"))
            .accessibilityLabel("\(profile.title) \(L10n.tr("刷新额度"))")

            Menu {
                if allowsEditSupplier {
                    Button(L10n.tr("编辑供应商"), action: onEdit)
                }
                if profile.kind == .official, let onManageAccount {
                    Button(L10n.tr("管理官方账号…"), action: onManageAccount)
                }
                if allowsEditSupplier {
                    Button(L10n.tr("克隆供应商"), action: onClone)
                }
                if allowsEditSupplier || profile.kind == .official {
                    Divider()
                }
                Button(removeActionTitle, role: .destructive, action: onDelete)
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(menuHovered ? SettingsPalette.ink : SettingsPalette.muted)
                    .frame(width: InterfaceMetrics.controlHeight, height: InterfaceMetrics.controlHeight)
                    .background(
                        menuHovered ? SettingsPalette.hover : .clear,
                        in: RoundedRectangle(cornerRadius: InterfaceMetrics.controlRadius, style: .continuous)
                    )
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .onHover { menuHovered = $0 }
            .help(L10n.tr("更多操作"))
            .accessibilityLabel("\(profile.title) \(L10n.tr("更多操作"))")
        }
    }

    private var quickModelButton: some View {
        Button {
            modelSearch = ""
            showModelPopover = true
            onLoadQuickModels()
        } label: {
            HStack(spacing: 4) {
                Text(profile.model)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(L10n.tr("点击快速切换模型"))
        .popover(isPresented: $showModelPopover, arrowEdge: .bottom) {
            quickModelPopover
        }
    }

    private var quickModelQuery: String {
        modelSearch.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var visibleQuickModels: [String] {
        let isDeepSeek = profile.presetID == "deepseek"
            || profile.baseURL.lowercased().contains("deepseek")
            || profile.title.lowercased().contains("deepseek")
        let raw = AIUsageViewModel.mergeQuickModels(quickModels, for: profile)
        let all: [String]
        if isDeepSeek {
            var seen = Set<String>()
            all = raw.compactMap { item in
                let cleaned = item.replacingOccurrences(of: "[1M]", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !cleaned.isEmpty, seen.insert(cleaned).inserted else { return nil }
                return cleaned
            }
        } else {
            all = raw
        }
        guard !quickModelQuery.isEmpty else { return all }
        return all.filter { $0.localizedCaseInsensitiveContains(quickModelQuery) }
    }

    private var showsCustomQuickModel: Bool {
        let value = quickModelQuery
        guard !value.isEmpty else { return false }
        return !visibleQuickModels.contains(where: { $0.caseInsensitiveCompare(value) == .orderedSame })
    }

    private var quickModelPopover: some View {
        VStack(spacing: 0) {
            // 固定顶部：搜索或输入自定义模型 ID
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                TextField(L10n.tr("搜索或输入模型 ID…"), text: $modelSearch)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12, design: .monospaced))
                    .onSubmit { submitQuickModelSearch() }
                if !modelSearch.isEmpty {
                    Button {
                        modelSearch = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 9)
            .frame(height: 32)
            .background(SettingsPalette.surface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(SettingsPalette.border)
            )
            .padding(.horizontal, 12)
            .padding(.vertical, 10)

            Divider().opacity(0.6)

            // 独立滚动列表：错误提示 + 合并后的模型 + 自定义输入项
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    if let quickModelError, !quickModelError.isEmpty {
                        quickModelErrorBar(quickModelError)
                    }
                    if isLoadingModels {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text(L10n.tr("正在刷新在线目录…"))
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                    }
                    ForEach(visibleQuickModels, id: \.self) { modelID in
                        quickModelRow(modelID)
                    }
                    if showsCustomQuickModel {
                        Button {
                            applyQuickModel(quickModelQuery)
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "plus.circle")
                                    .font(.system(size: 11))
                                    .foregroundStyle(SettingsPalette.accent)
                                Text("\(L10n.tr("使用自定义模型")) “\(quickModelQuery)”")
                                    .font(.system(size: 11.5))
                                    .lineLimit(1)
                                Spacer(minLength: 4)
                                Text("⏎")
                                    .font(.system(size: 10))
                                    .foregroundStyle(.tertiary)
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 7)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(SettingsPalette.accent.opacity(0.07), in: RoundedRectangle(cornerRadius: 7))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    if visibleQuickModels.isEmpty && !showsCustomQuickModel && !isLoadingModels {
                        Text(L10n.tr("输入模型 ID 后回车即可应用"))
                            .font(.system(size: 11))
                            .foregroundStyle(.tertiary)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 10)
                    }
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            // 列表区按内容自适应高度，避免模型较少时底部留白。
            .frame(maxHeight: 260)
            .fixedSize(horizontal: false, vertical: visibleQuickModels.count <= 6 && !isLoadingModels && quickModelError == nil)
        }
        .frame(width: 310)
        .background(SettingsPalette.surface)
    }

    private func quickModelRow(_ modelID: String) -> some View {
        let isSelected = modelID == profile.model
        return Button {
            applyQuickModel(modelID)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "checkmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(SettingsPalette.accent)
                    .opacity(isSelected ? 1 : 0)
                Text(modelID)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(isSelected ? SettingsPalette.accent : .primary)
                    .lineLimit(1)
                Spacer(minLength: 4)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                isSelected ? SettingsPalette.accent.opacity(0.10) : .clear,
                in: RoundedRectangle(cornerRadius: 7)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func quickModelErrorBar(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 10.5))
                .foregroundStyle(OneBoardColors.warning)
            Text(message)
                .font(.system(size: 10.5))
                .foregroundStyle(OneBoardColors.warning)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button {
                onRetryQuickModels()
            } label: {
                Text(L10n.tr("重试"))
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(OneBoardColors.warning)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(OneBoardColors.warning.opacity(0.16), in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .background(OneBoardColors.warning.opacity(0.10), in: RoundedRectangle(cornerRadius: 7))
    }

    private func submitQuickModelSearch() {
        // 有过滤结果时回车选中首项；无匹配时直接应用输入的自定义模型 ID。
        if let first = visibleQuickModels.first {
            applyQuickModel(first)
        } else if showsCustomQuickModel {
            applyQuickModel(quickModelQuery)
        }
    }

    private func applyQuickModel(_ value: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        showModelPopover = false
        onQuickSelectModel(trimmed)
    }

    @ViewBuilder
    private var officialBody: some View {
        if profile.client == .codex,
           let account = codexAccount,
           let status = account.status,
           (status.fiveHour != nil || status.weekly != nil) {
            VStack(alignment: .leading, spacing: 8) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        if let plan = account.planType, !plan.isEmpty {
                            Text(plan.uppercased())
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(SettingsPalette.accent)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(SettingsPalette.accent.opacity(0.1), in: Capsule())
                        }
                        if let onManageAccount {
                            Button(action: onManageAccount) {
                                HStack(spacing: 3) {
                                    Text(account.title)
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                    Image(systemName: "arrow.up.right")
                                        .font(.system(size: 9, weight: .semibold))
                                        .foregroundStyle(.tertiary)
                                }
                            }
                            .buttonStyle(.plain)
                            .help(L10n.tr("在「账号与额度」中管理或切换 Codex 账号"))
                        } else {
                            Text(account.title)
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        Text(status.fetchedAt.formatted(date: .omitted, time: .shortened) + L10n.tr(" 更新"))
                            .font(.system(size: 10))
                            .foregroundStyle(.tertiary)
                    }

                    HStack(spacing: 14) {
                        if let fiveHour = status.fiveHour {
                            officialQuotaBar(
                                label: QuotaWindowDuration.label(minutes: fiveHour.windowMinutes),
                                percent: fiveHour.remainingPercent
                            )
                        }
                        if let weekly = status.weekly {
                            officialQuotaBar(
                                label: QuotaWindowDuration.label(minutes: weekly.windowMinutes),
                                percent: weekly.remainingPercent
                            )
                        }
                    }
                }
                .padding(12)
                .background(SettingsPalette.accent.opacity(0.035), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                if let error = account.statusError {
                    Label(
                        "\(error) · \(L10n.tr("上次成功")) \(status.fetchedAt.formatted(date: .omitted, time: .shortened))",
                        systemImage: "exclamationmark.triangle"
                    )
                    .font(.system(size: 11))
                    .foregroundStyle(OneBoardColors.warning)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
        } else {
            HStack(spacing: 8) {
                Label(
                    officialQuota.text,
                    systemImage: officialQuota.tone == .warning ? "exclamationmark.triangle" : "chart.pie"
                )
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(
                    officialQuota.tone == .warning
                        ? OneBoardColors.warning
                        : (officialQuota.tone == .normal ? SettingsPalette.teal : .secondary)
                )
                .help(officialQuota.detail ?? "")
                Spacer(minLength: 8)
                if let onManageAccount {
                    Button(L10n.tr("管理账号"), action: onManageAccount)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(SettingsPalette.accent)
                        .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(SettingsPalette.accent.opacity(0.035), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }

    private func officialQuotaBar(label: String, percent: Int) -> some View {
        AIUnifiedQuotaBarRow(label: label, percent: percent, showsResetLine: false)
    }

    @ViewBuilder
    private var customBody: some View {
        let balanceText = snapshot?.balance ?? (profile.quotaAPI == AIQuotaAPI.none ? L10n.tr("控制台查看") : L10n.tr("尚未同步"))
        AIUnifiedBalanceMetricsStrip(
            balanceText: balanceText,
            balanceAccent: snapshot?.balance != nil,
            todayTokens: usesServer ? currentServerTokens : today?.total,
            totalTokens: usesServer ? snapshot?.totalTokens : total?.total,
            cacheHitTokens: usesServer ? snapshot?.totalCacheTokens : total?.cacheRead
        )

        if let error {
            Label(error, systemImage: "exclamationmark.circle")
                .font(.system(size: 11))
                .foregroundStyle(OneBoardColors.warning)
                .fixedSize(horizontal: false, vertical: true)
        }

        DisclosureGroup {
            VStack(alignment: .leading, spacing: 6) {
                if usesServer {
                    Text("供应商当日缓存命中：\(snapshot?.todayCacheTokens.map { $0.formatted() } ?? "—") Token")
                }
                if let today, let total {
                    Text("OneBoard 当日 \(today.total.formatted()) · 累计 \(total.total.formatted()) Token")
                    Text("当日：输入 \(today.input.formatted()) · 输出 \(today.output.formatted()) · 缓存命中 \(today.cacheRead.formatted()) · 缓存写入 \(today.cacheCreation.formatted())")
                    Text("累计：输入 \(total.input.formatted()) · 输出 \(total.output.formatted()) · 缓存命中 \(total.cacheRead.formatted()) · 缓存写入 \(total.cacheCreation.formatted())")
                }
                Text(L10n.tr("总量包含缓存命中和写入，不重复相加。供应商统计采用服务端时区；OneBoard 仅统计启用后的本机代理和翻译请求，两者不合计。"))
                    .lineSpacing(3)
            }
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .padding(.top, 6)
        } label: {
            HStack {
                Text(usesServer ? L10n.tr("供应商 Token 明细") : L10n.tr("Token 明细"))
                Spacer()
                if let snapshot {
                    Text(snapshot.fetchedAt.formatted(date: .omitted, time: .shortened) + L10n.tr(" 更新"))
                        .foregroundStyle(.tertiary)
                        .help(snapshot.fetchedAt.formatted(date: .complete, time: .standard))
                }
            }
            .font(.system(size: 10.5))
            .foregroundStyle(.secondary)
        }
    }

    private var currentServerTokens: Int64? {
        guard let snapshot, Calendar.current.isDateInToday(snapshot.fetchedAt) else { return nil }
        return snapshot.todayTokens
    }
}
