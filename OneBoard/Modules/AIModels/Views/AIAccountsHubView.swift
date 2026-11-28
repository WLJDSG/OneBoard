import SwiftUI

enum AIAccountPlatform: String, CaseIterable, Identifiable {
    case overview
    case codex
    case claude
    case gemini
    case deepseek

    static let selectedPlatformKey = "settings.selectedAIAccountPlatform"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: return L10n.tr("总览")
        case .codex: return "Codex"
        case .claude: return "Claude Code"
        case .gemini: return "Gemini"
        case .deepseek: return "DeepSeek"
        }
    }

    var systemImage: String {
        switch self {
        case .overview: return "square.grid.2x2.fill"
        case .codex: return "terminal.fill"
        case .claude: return "bubble.left.and.text.bubble.right.fill"
        case .gemini: return "sparkles"
        case .deepseek: return "creditcard.fill"
        }
    }

    var iconColor: Color {
        switch self {
        case .overview: return SettingsPalette.accent
        case .codex: return .green
        case .claude: return .orange
        case .gemini: return .blue
        case .deepseek: return .cyan
        }
    }
}

/// 聚合所有模型平台账号、登录态与实时额度的统一入口，避免侧边栏随平台增多而膨胀。
struct AIAccountsHubView: View {
    @AppStorage(AIAccountPlatform.selectedPlatformKey) private var selectedPlatformRaw = AIAccountPlatform.overview.rawValue
    @ObservedObject private var codex = CodexAccountViewModel.shared
    @ObservedObject private var aiModels = AIModelSwitcherViewModel.shared
    @ObservedObject private var gemini = GeminiAccountViewModel.shared
    @ObservedObject private var deepseek = DeepSeekAccountViewModel.shared
    @State private var isRefreshingAll = false

    private var selectedPlatform: AIAccountPlatform {
        AIAccountPlatform(rawValue: selectedPlatformRaw) ?? .overview
    }

    private var claudeAccounts: [AIProviderProfile] {
        aiModels.profiles(for: .claude).filter { $0.kind == .official && $0.officialAccountID != nil }
    }

    private var connectedPlatformCount: Int {
        [
            !codex.profiles.isEmpty,
            !claudeAccounts.isEmpty,
            !gemini.profiles.isEmpty,
            !deepseek.profiles.isEmpty,
        ].filter { $0 }.count
    }

    private var totalAccountCount: Int {
        codex.profiles.count + claudeAccounts.count + gemini.profiles.count + deepseek.profiles.count
    }

    private var limitedQuotaCount: Int {
        var count = 0
        if let codexActive = codex.activeProfile ?? codex.profiles.first,
           let status = codexActive.status,
           (status.fiveHour?.remainingPercent == 0 || status.weekly?.remainingPercent == 0) {
            count += 1
        }
        if let geminiBuckets = gemini.activeProfile?.status?.antigravityBuckets ?? gemini.antigravityQuota?.buckets,
           geminiBuckets.contains(where: { $0.isDisabled || $0.remainingPercent == 0 }) {
            count += 1
        }
        if let ds = deepseek.profiles.first, ds.status?.isAvailable == false {
            count += 1
        }
        return count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            platformSwitcherBar
                .padding(.horizontal, InterfaceMetrics.pageInset)

            Group {
                switch selectedPlatform {
                case .overview:
                    overviewDashboard
                case .codex:
                    CodexAccountSettingsView()
                case .claude:
                    ClaudeAccountSettingsView()
                case .gemini:
                    GeminiAccountSettingsView()
                case .deepseek:
                    DeepSeekAccountSettingsView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .onAppear {
            Task { await deepseek.syncFromAIModelsIfNeeded() }
        }
    }

    private var platformSwitcherBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(AIAccountPlatform.allCases) { platform in
                    let isSelected = selectedPlatform == platform
                    let count = accountCount(for: platform)
                    Button {
                        selectedPlatformRaw = platform.rawValue
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: platform.systemImage)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(isSelected ? SettingsPalette.accent : platform.iconColor)
                            Text(platform.title)
                            if platform != .overview && count > 0 {
                                Text("\(count)")
                                    .font(.system(size: 10, weight: .semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(isSelected ? SettingsPalette.accent : .secondary)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(
                                        (isSelected ? SettingsPalette.accent : Color.primary).opacity(0.08),
                                        in: Capsule()
                                    )
                            }
                        }
                    }
                    .buttonStyle(FeatureSelectionStyle(selected: isSelected, horizontalPadding: 10))
                }
            }
            .padding(4)
            .featureCardStyle()
        }
    }

    private var overviewDashboard: some View {
        let columns = [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)]
        return ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                SettingsCard {
                    HStack(spacing: 24) {
                        summaryMetric(
                            title: L10n.tr("已连接平台"),
                            value: "\(connectedPlatformCount) / 4",
                            tint: .primary
                        )
                        Divider().frame(height: 28).opacity(0.5)
                        summaryMetric(
                            title: L10n.tr("已保存账号"),
                            value: "\(totalAccountCount)",
                            tint: .primary
                        )
                        Divider().frame(height: 28).opacity(0.5)
                        summaryMetric(
                            title: L10n.tr("额度状态"),
                            value: totalAccountCount == 0
                                ? L10n.tr("待添加")
                                : (limitedQuotaCount == 0 ? L10n.tr("全部正常") : L10n.format("%@ 项受限", String(limitedQuotaCount))),
                            tint: limitedQuotaCount > 0 ? OneBoardColors.warning : SettingsPalette.teal
                        )
                        Spacer()
                        Button {
                            Task { await refreshAllPlatforms() }
                        } label: {
                            Label(isRefreshingAll ? L10n.tr("正在刷新…") : L10n.tr("刷新全部"), systemImage: "arrow.clockwise")
                        }
                        .buttonStyle(SettingsActionStyle())
                        .disabled(isRefreshingAll || totalAccountCount == 0)
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 14)
                }

                LazyVGrid(columns: columns, spacing: 14) {
                    codexOverviewCard
                    claudeOverviewCard
                    geminiOverviewCard
                    deepseekOverviewCard
                }
            }
            .padding(.horizontal, InterfaceMetrics.pageInset)
            .padding(.top, 2)
            .padding(.bottom, 28)
        }
        .scrollIndicators(.hidden)
    }

    private func summaryMetric(title: String, value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 16, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(tint)
        }
    }

    private var codexOverviewCard: some View {
        let active = codex.activeProfile ?? codex.profiles.first
        let fiveHour = active?.status?.fiveHour
        let weekly = active?.status?.weekly
        return AIAccountPlatformCard(
            platform: .codex,
            subtitle: active?.title ?? L10n.tr("未连接官方账号"),
            isConnected: !codex.profiles.isEmpty,
            accountCount: codex.profiles.count,
            onTap: { selectedPlatformRaw = AIAccountPlatform.codex.rawValue }
        ) {
            if fiveHour != nil || weekly != nil {
                VStack(alignment: .leading, spacing: 8) {
                    if let fiveHour {
                        quotaMiniBar(label: L10n.tr("5 小时窗口"), percent: fiveHour.remainingPercent, disabled: false)
                    }
                    if let weekly {
                        quotaMiniBar(label: L10n.tr("每周额度"), percent: weekly.remainingPercent, disabled: false)
                    }
                }
            } else {
                statusDetailRows(
                    firstLabel: L10n.tr("状态"),
                    firstValue: codex.profiles.isEmpty ? L10n.tr("未连接") : L10n.tr("已保存，待刷新"),
                    firstTint: codex.profiles.isEmpty ? .secondary : SettingsPalette.teal,
                    secondLabel: L10n.tr("操作"),
                    secondValue: codex.profiles.isEmpty ? L10n.tr("添加 OpenAI 官方账号") : L10n.tr("查看额度详情")
                )
            }
        }
    }

    private var claudeOverviewCard: some View {
        let active = claudeAccounts.first
        return AIAccountPlatformCard(
            platform: .claude,
            subtitle: active?.title ?? L10n.tr("未连接官方账号"),
            isConnected: !claudeAccounts.isEmpty,
            accountCount: claudeAccounts.count,
            onTap: { selectedPlatformRaw = AIAccountPlatform.claude.rawValue }
        ) {
            statusDetailRows(
                firstLabel: L10n.tr("登录状态"),
                firstValue: claudeAccounts.isEmpty ? L10n.tr("未连接") : L10n.tr("已授权"),
                firstTint: claudeAccounts.isEmpty ? .secondary : SettingsPalette.teal,
                secondLabel: L10n.tr("凭据管理"),
                secondValue: claudeAccounts.isEmpty ? L10n.tr("浏览器 OAuth 授权登录") : L10n.tr("点击管理或切换")
            )
        }
    }

    private var geminiOverviewCard: some View {
        let active = gemini.activeProfile ?? gemini.profiles.first
        let buckets = active?.status?.antigravityBuckets ?? gemini.antigravityQuota?.buckets ?? []
        let primary5h = buckets.first(where: { $0.window.lowercased() == "5h" })
        let primaryWeekly = buckets.first(where: { $0.window.lowercased() == "weekly" })
        return AIAccountPlatformCard(
            platform: .gemini,
            subtitle: active?.title ?? L10n.tr("未连接官方账号"),
            isConnected: !gemini.profiles.isEmpty,
            accountCount: gemini.profiles.count,
            onTap: { selectedPlatformRaw = AIAccountPlatform.gemini.rawValue }
        ) {
            if primary5h != nil || primaryWeekly != nil {
                VStack(alignment: .leading, spacing: 8) {
                    if let primary5h {
                        quotaMiniBar(label: primary5h.displayTitle, percent: primary5h.remainingPercent, disabled: primary5h.isDisabled)
                    }
                    if let primaryWeekly {
                        quotaMiniBar(label: primaryWeekly.displayTitle, percent: primaryWeekly.remainingPercent, disabled: primaryWeekly.isDisabled)
                    }
                }
            } else {
                statusDetailRows(
                    firstLabel: L10n.tr("状态"),
                    firstValue: gemini.profiles.isEmpty ? L10n.tr("未连接") : L10n.tr("已保存，待刷新"),
                    firstTint: gemini.profiles.isEmpty ? .secondary : SettingsPalette.teal,
                    secondLabel: L10n.tr("操作"),
                    secondValue: gemini.profiles.isEmpty ? L10n.tr("Antigravity CLI 授权") : L10n.tr("查看实时额度")
                )
            }
        }
    }

    private var deepseekOverviewCard: some View {
        let primary = deepseek.profiles.first
        let balance = primary?.status?.balanceInfos.first
        return AIAccountPlatformCard(
            platform: .deepseek,
            subtitle: primary?.title ?? L10n.tr("自动同步自「AI 服务」"),
            isConnected: !deepseek.profiles.isEmpty,
            accountCount: deepseek.profiles.count,
            onTap: { selectedPlatformRaw = AIAccountPlatform.deepseek.rawValue }
        ) {
            if let balance {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(L10n.tr("账户余额"))
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                        Spacer()
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Text(balance.formatted(balance.totalBalance))
                                .font(.system(size: 16, weight: .semibold))
                                .monospacedDigit()
                            Text(balance.currency)
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                    }
                    HStack {
                        Text(L10n.tr("服务状态"))
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                        Spacer()
                        let available = primary?.status?.isAvailable ?? true
                        Text(available ? L10n.tr("正常可用") : L10n.tr("余额不足"))
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(available ? SettingsPalette.teal : OneBoardColors.warning)
                    }
                }
            } else {
                statusDetailRows(
                    firstLabel: L10n.tr("账户状态"),
                    firstValue: deepseek.profiles.isEmpty ? L10n.tr("未配置") : L10n.tr("已同步，待刷新"),
                    firstTint: deepseek.profiles.isEmpty ? .secondary : SettingsPalette.teal,
                    secondLabel: L10n.tr("配置来源"),
                    secondValue: deepseek.profiles.isEmpty ? L10n.tr("支持从 AI 服务自动同步") : L10n.tr("点击刷新实时余额")
                )
            }
        }
    }

    private func statusDetailRows(
        firstLabel: String,
        firstValue: String,
        firstTint: Color,
        secondLabel: String,
        secondValue: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(firstLabel)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(firstValue)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(firstTint)
            }
            HStack {
                Text(secondLabel)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(secondValue)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }

    private func quotaMiniBar(label: String, percent: Int, disabled: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(label)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
                Text(disabled ? L10n.tr("受限") : "\(percent)%")
                    .font(.system(size: 11, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(disabled ? .secondary : (percent <= 20 ? OneBoardColors.warning : .primary))
            }
            ProgressView(value: Double(disabled ? 0 : percent), total: 100)
                .tint(disabled ? .secondary.opacity(0.4) : (percent <= 20 ? OneBoardColors.warning : SettingsPalette.accent))
        }
    }

    private func accountCount(for platform: AIAccountPlatform) -> Int {
        switch platform {
        case .overview: return totalAccountCount
        case .codex: return codex.profiles.count
        case .claude: return claudeAccounts.count
        case .gemini: return gemini.profiles.count
        case .deepseek: return deepseek.profiles.count
        }
    }

    private func refreshAllPlatforms() async {
        guard !isRefreshingAll else { return }
        isRefreshingAll = true
        defer { isRefreshingAll = false }
        await deepseek.syncFromAIModelsIfNeeded()
        async let c: Void = codex.refreshAllAccountStatuses()
        async let g: Void = gemini.refreshAllAccountStatuses()
        async let d: Void = deepseek.refreshAllAccountStatuses()
        _ = await (c, g, d)
    }
}

private struct AIAccountPlatformCard<Detail: View>: View {
    let platform: AIAccountPlatform
    let subtitle: String
    let isConnected: Bool
    let accountCount: Int
    let onTap: () -> Void
    @ViewBuilder let detail: () -> Detail

    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    SettingsBadgeIcon(symbol: platform.systemImage, color: platform.iconColor, size: 34)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(platform.title)
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(.primary)
                            Circle()
                                .fill(isConnected ? SettingsPalette.teal : Color.secondary.opacity(0.35))
                                .frame(width: 6, height: 6)
                        }
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    if accountCount > 0 {
                        Text(L10n.format("%@ 个", String(accountCount)))
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Color.primary.opacity(0.05), in: Capsule())
                    }
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }

                Divider().opacity(0.45)

                VStack(alignment: .leading, spacing: 0) {
                    detail()
                    Spacer(minLength: 0)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, minHeight: 156, maxHeight: 156, alignment: .topLeading)
            .background(FeaturePalette.surface, in: RoundedRectangle(cornerRadius: InterfaceMetrics.cardRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: InterfaceMetrics.cardRadius, style: .continuous)
                    .strokeBorder(hovered ? SettingsPalette.accent.opacity(0.38) : FeaturePalette.border, lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: InterfaceMetrics.cardRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .animation(reduceMotion ? nil : InterfaceMotion.feedback, value: hovered)
        .onHover { hovered = $0 }
    }
}
