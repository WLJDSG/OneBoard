import SwiftUI

enum AIAccountPlatform: String, CaseIterable, Identifiable {
    case overview
    case codex
    case claude
    case gemini
    case deepseek
    case customAPI

    static let selectedPlatformKey = "settings.selectedAIAccountPlatform"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: return L10n.tr("总览")
        case .codex: return "OpenAI"
        case .claude: return "Anthropic"
        case .gemini: return "Google"
        case .deepseek: return "DeepSeek"
        case .customAPI: return L10n.tr("自定义 API")
        }
    }

    var systemImage: String {
        switch self {
        case .overview: return "square.grid.2x2.fill"
        case .codex: return "terminal.fill"
        case .claude: return "bubble.left.and.text.bubble.right.fill"
        case .gemini: return "sparkles"
        case .deepseek: return "creditcard.fill"
        case .customAPI: return "key.horizontal.fill"
        }
    }

    var brand: AIVendorBrand? {
        switch self {
        case .codex: return .codex
        case .claude: return .claude
        case .gemini: return .gemini
        case .deepseek: return .deepseek
        case .overview, .customAPI: return nil
        }
    }

    var iconColor: Color {
        switch self {
        case .overview: return SettingsPalette.accent
        case .codex: return AIVendorBrand.codex.tintColor
        case .claude: return AIVendorBrand.claude.tintColor
        case .gemini: return AIVendorBrand.gemini.tintColor
        case .deepseek: return AIVendorBrand.deepseek.tintColor
        case .customAPI: return SettingsPalette.teal
        }
    }
}

/// 统一管理各厂商官方账号与第三方 API 供应商、实时额度与余额（仅在此处新增、编辑或删除供应商）。
struct AIAccountsHubView: View {
    @AppStorage(AIAccountPlatform.selectedPlatformKey) private var selectedPlatformRaw = AIAccountPlatform.overview.rawValue
    @ObservedObject private var codex = CodexAccountViewModel.shared
    @ObservedObject private var aiModels = AIModelSwitcherViewModel.shared
    @ObservedObject private var gemini = GeminiAccountViewModel.shared
    @ObservedObject private var deepseek = DeepSeekAccountViewModel.shared
    @StateObject private var usageViewModel = AIUsageViewModel()
    @State private var isRefreshingAll = false
    @State private var isAddingCustomSupplier = false
    @State private var editingCustomProfile: AIProviderProfile?
    @State private var deletingSupplierGroup: AIModelSwitcherViewModel.ReusableAPISupplierGroup?

    private var selectedPlatform: AIAccountPlatform {
        AIAccountPlatform(rawValue: selectedPlatformRaw) ?? .overview
    }

    private var claudeAccounts: [AIProviderProfile] {
        aiModels.profiles(for: .claude).filter { $0.kind == .official && $0.officialAccountID != nil }
    }

    private var customGroups: [AIModelSwitcherViewModel.ReusableAPISupplierGroup] {
        aiModels.customSupplierGroups
    }

    private var connectedPlatformCount: Int {
        [
            !codex.profiles.isEmpty,
            !claudeAccounts.isEmpty,
            !gemini.profiles.isEmpty,
            !deepseek.profiles.isEmpty,
            !customGroups.isEmpty,
        ].filter { $0 }.count
    }

    private var totalAccountCount: Int {
        codex.profiles.count + claudeAccounts.count + gemini.profiles.count + deepseek.profiles.count + customGroups.count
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
                case .customAPI:
                    customSuppliersHubView
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .onAppear {
            usageViewModel.loadLocal(aiModels.profiles)
            Task { await deepseek.syncFromAIModelsIfNeeded() }
        }
        .task {
            await usageViewModel.refresh(aiModels.profiles)
        }
        .sheet(isPresented: $isAddingCustomSupplier) {
            AIProviderEditorView(
                client: .codex,
                profile: nil,
                savedAPIKey: nil,
                allowsSwitch: false,
                initialPresetID: "deepseek",
                isCloning: false
            ) { profile, key in
                try await aiModels.save(profile, apiKey: key)
                isAddingCustomSupplier = false
                Task {
                    await deepseek.syncFromAIModelsIfNeeded()
                    await usageViewModel.refresh(aiModels.profiles)
                }
            } onSaveAndSwitch: { profile, key in
                try await aiModels.save(profile, apiKey: key)
                isAddingCustomSupplier = false
                Task {
                    await deepseek.syncFromAIModelsIfNeeded()
                    await usageViewModel.refresh(aiModels.profiles)
                }
            } onCancel: {
                isAddingCustomSupplier = false
            }
        }
        .sheet(item: $editingCustomProfile) { profile in
            AIProviderEditorView(
                client: profile.client,
                profile: profile,
                savedAPIKey: aiModels.savedAPIKey(for: profile),
                allowsSwitch: false,
                initialPresetID: nil,
                isCloning: false
            ) { savedProfile, key in
                try await aiModels.save(savedProfile, apiKey: key)
                editingCustomProfile = nil
                Task {
                    await deepseek.syncFromAIModelsIfNeeded()
                    await usageViewModel.refresh(aiModels.profiles)
                }
            } onSaveAndSwitch: { savedProfile, key in
                try await aiModels.save(savedProfile, apiKey: key)
                editingCustomProfile = nil
                Task {
                    await deepseek.syncFromAIModelsIfNeeded()
                    await usageViewModel.refresh(aiModels.profiles)
                }
            } onCancel: {
                editingCustomProfile = nil
            }
        }
        .alert(
            L10n.tr("删除供应商？"),
            isPresented: Binding(
                get: { deletingSupplierGroup != nil },
                set: { if !$0 { deletingSupplierGroup = nil } }
            ),
            presenting: deletingSupplierGroup
        ) { group in
            Button(L10n.tr("取消"), role: .cancel) { deletingSupplierGroup = nil }
            Button(L10n.tr("删除"), role: .destructive) {
                for profile in group.profilesByClient.values {
                    aiModels.delete(profile)
                }
                if let ds = group.deepSeekAccount {
                    deepseek.deleteAccount(id: ds.id)
                }
                deletingSupplierGroup = nil
            }
        } message: { group in
            Text(L10n.format("将删除“%@”及其保存的 API Key 与关联模型绑定。", group.title))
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
                            if let brand = platform.brand {
                                AIVendorBrandIcon(brand: brand, size: 13)
                            } else {
                                Image(systemName: platform.systemImage)
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(isSelected ? SettingsPalette.accent : platform.iconColor)
                            }
                            Text(platform.title)
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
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
                            title: L10n.tr("已接入厂商"),
                            value: "\(connectedPlatformCount) / 5",
                            tint: .primary
                        )
                        Divider().frame(height: 28).opacity(0.5)
                        summaryMetric(
                            title: L10n.tr("账号与供应商"),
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

                        Button {
                            isAddingCustomSupplier = true
                        } label: {
                            Label(L10n.tr("新增供应商"), systemImage: "plus")
                        }
                        .buttonStyle(SettingsActionStyle(prominent: true))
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

    private var customSuppliersHubView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    Text(L10n.tr("第三方 API 供应商"))
                        .font(.system(size: 13.5, weight: .semibold))
                    Spacer()
                    Button {
                        Task { await usageViewModel.refresh(aiModels.profiles) }
                    } label: {
                        Label(usageViewModel.isRefreshing ? L10n.tr("刷新中…") : L10n.tr("刷新额度"), systemImage: "arrow.clockwise")
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .buttonStyle(SettingsActionStyle())
                    .disabled(usageViewModel.isRefreshing)
                    .fixedSize(horizontal: true, vertical: false)

                    Button {
                        isAddingCustomSupplier = true
                    } label: {
                        Label(L10n.tr("新增供应商"), systemImage: "plus")
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .buttonStyle(SettingsActionStyle(prominent: true))
                    .fixedSize(horizontal: true, vertical: false)
                }
                .padding(.horizontal, 2)

                if customGroups.isEmpty {
                    SettingsCard {
                        FeatureEmptyState(
                            title: L10n.tr("暂无第三方 API 供应商"),
                            subtitle: L10n.tr("点击右上角“新增供应商”，添加 DeepSeek、OpenRouter 或自建 API Key 后，即可在 Agent 客户端选用。"),
                            icon: "key.horizontal"
                        )
                    }
                } else {
                    SettingsCard {
                        VStack(spacing: 0) {
                            ForEach(Array(customGroups.enumerated()), id: \.element.id) { index, group in
                                if index > 0 { Divider().opacity(0.45).padding(.horizontal, 16) }
                                customSupplierRow(group)
                                    .padding(16)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, InterfaceMetrics.pageInset)
            .padding(.top, 2)
            .padding(.bottom, 28)
        }
        .scrollIndicators(.hidden)
    }

    private func customSupplierRow(_ group: AIModelSwitcherViewModel.ReusableAPISupplierGroup) -> some View {
        let rep = group.representative
        let snap = rep.flatMap { usageViewModel.snapshots[$0.id] }
        let dsStatus = group.deepSeekAccount?.status?.balanceInfos.first
        let todayTotal: Int64? = rep.flatMap { usageViewModel.localToday[$0.id]?.total }
        let allTotal: Int64? = rep.flatMap { usageViewModel.localTotal[$0.id]?.total }
        let cacheTotal: Int64? = rep.flatMap { usageViewModel.localTotal[$0.id]?.cacheRead }

        let balanceText: String = {
            if let snapBalance = snap?.balance { return snapBalance }
            if let dsStatus { return "\(dsStatus.formatted(dsStatus.totalBalance)) \(dsStatus.currency)" }
            return rep?.quotaAPI == AIQuotaAPI.none ? L10n.tr("控制台查看") : L10n.tr("待刷新")
        }()

        let brand = AIVendorBrand.from(
            presetID: group.presetID,
            title: group.title,
            baseURL: group.host,
            model: rep?.model ?? ""
        )

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                AIVendorBadgeView(brand: brand, size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(group.title)
                        .font(.system(size: 14.5, weight: .semibold))
                    Text(group.host)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)

                if let rep {
                    Button(L10n.tr("编辑")) {
                        editingCustomProfile = rep
                    }
                    .buttonStyle(SettingsActionStyle())
                }

                Button(L10n.tr("删除"), role: .destructive) {
                    deletingSupplierGroup = group
                }
                .buttonStyle(SettingsActionStyle())
            }

            AIUnifiedBalanceMetricsStrip(
                balanceText: balanceText,
                balanceAccent: snap?.balance != nil || dsStatus != nil,
                todayTokens: snap?.todayTokens ?? todayTotal,
                totalTokens: snap?.totalTokens ?? allTotal,
                cacheHitTokens: snap?.totalCacheTokens ?? cacheTotal
            )
        }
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
        let subtitle: String = {
            guard let active else { return L10n.tr("未连接 OpenAI 账号") }
            return "\(active.title) · \(active.workspaceKindLabel)"
        }()
        return AIAccountPlatformCard(
            platform: .codex,
            subtitle: subtitle,
            isConnected: !codex.profiles.isEmpty,
            accountCount: codex.profiles.count,
            onTap: { selectedPlatformRaw = AIAccountPlatform.codex.rawValue }
        ) {
            if fiveHour != nil || weekly != nil {
                VStack(alignment: .leading, spacing: 8) {
                    if let fiveHour {
                        AIUnifiedQuotaBarRow(label: L10n.tr("5 小时窗口"), percent: fiveHour.remainingPercent, showsResetLine: false)
                    }
                    if let weekly {
                        AIUnifiedQuotaBarRow(label: L10n.tr("1 周额度"), percent: weekly.remainingPercent, showsResetLine: false)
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
            subtitle: active?.title ?? L10n.tr("未连接 Anthropic 账号"),
            isConnected: !claudeAccounts.isEmpty,
            accountCount: claudeAccounts.count,
            onTap: { selectedPlatformRaw = AIAccountPlatform.claude.rawValue }
        ) {
            statusDetailRows(
                firstLabel: L10n.tr("登录状态"),
                firstValue: claudeAccounts.isEmpty ? L10n.tr("未连接") : L10n.tr("已授权（Claude OAuth）"),
                firstTint: claudeAccounts.isEmpty ? .secondary : SettingsPalette.teal,
                secondLabel: L10n.tr("窗口模式"),
                secondValue: claudeAccounts.isEmpty ? L10n.tr("支持多账号切换") : L10n.tr("OAuth 订阅直连")
            )
        }
    }

    private var geminiOverviewCard: some View {
        let active = gemini.activeProfile ?? gemini.profiles.first
        let buckets = active?.status?.antigravityBuckets ?? gemini.antigravityQuota?.buckets ?? []
        let geminiBuckets = buckets.filter { $0.groupName == "Gemini Models" }
        let codexClaudeBuckets = buckets.filter { $0.groupName == "Claude and GPT models" }
        let gemini5h = geminiBuckets.first(where: { $0.window.lowercased() == "5h" })
        let codexClaude5h = codexClaudeBuckets.first(where: { $0.window.lowercased() == "5h" })
        return AIAccountPlatformCard(
            platform: .gemini,
            subtitle: active?.title ?? L10n.tr("未连接 Google 账号"),
            isConnected: !gemini.profiles.isEmpty,
            accountCount: gemini.profiles.count,
            onTap: { selectedPlatformRaw = AIAccountPlatform.gemini.rawValue }
        ) {
            if gemini5h != nil || codexClaude5h != nil {
                VStack(alignment: .leading, spacing: 8) {
                    if let gemini5h {
                        AIUnifiedQuotaBarRow(
                            label: L10n.tr("Gemini 模型 · 5 小时"),
                            percent: gemini5h.remainingPercent,
                            isDisabled: gemini5h.isDisabled,
                            showsResetLine: false
                        )
                    }
                    if let codexClaude5h {
                        AIUnifiedQuotaBarRow(
                            label: "Codex / Claude · \(L10n.tr("5 小时"))",
                            percent: codexClaude5h.remainingPercent,
                            isDisabled: codexClaude5h.isDisabled,
                            showsResetLine: false
                        )
                    }
                }
            } else {
                statusDetailRows(
                    firstLabel: L10n.tr("状态"),
                    firstValue: gemini.profiles.isEmpty ? L10n.tr("未连接") : L10n.tr("已保存，待刷新"),
                    firstTint: gemini.profiles.isEmpty ? .secondary : SettingsPalette.teal,
                    secondLabel: L10n.tr("包含额度"),
                    secondValue: L10n.tr("Gemini 与 Codex / Claude 5h & 7d")
                )
            }
        }
    }

    private var deepseekOverviewCard: some View {
        let primary = deepseek.profiles.first
        let balance = primary?.status?.balanceInfos.first
        return AIAccountPlatformCard(
            platform: .deepseek,
            subtitle: primary?.title ?? L10n.tr("官方仅支持 API Key 鉴权"),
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
                        Text(L10n.tr("额度类型"))
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                        Spacer()
                        let available = primary?.status?.isAvailable ?? true
                        Text(available ? L10n.tr("API 余额正常可用") : L10n.tr("余额不足"))
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(available ? SettingsPalette.teal : OneBoardColors.warning)
                    }
                }
            } else {
                statusDetailRows(
                    firstLabel: L10n.tr("账户状态"),
                    firstValue: deepseek.profiles.isEmpty ? L10n.tr("未配置") : L10n.tr("已同步，待刷新"),
                    firstTint: deepseek.profiles.isEmpty ? .secondary : SettingsPalette.teal,
                    secondLabel: L10n.tr("接入说明"),
                    secondValue: L10n.tr("配置后供 ChatGPT / Claude Code 选用")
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

    private func accountCount(for platform: AIAccountPlatform) -> Int {
        switch platform {
        case .overview: return totalAccountCount
        case .codex: return codex.profiles.count
        case .claude: return claudeAccounts.count
        case .gemini: return gemini.profiles.count
        case .deepseek: return deepseek.profiles.count
        case .customAPI: return customGroups.count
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
        async let u: Void = usageViewModel.refresh(aiModels.profiles)
        _ = await (c, g, d, u)
    }
}

private extension AIClient {
    var clientDisplayName: String {
        switch self {
        case .codex: return "ChatGPT"
        case .claude: return "Claude Code"
        }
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
                    if let brand = platform.brand {
                        AIVendorBadgeView(brand: brand, size: 34)
                    } else {
                        SettingsBadgeIcon(symbol: platform.systemImage, color: platform.iconColor, size: 34)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(platform.title)
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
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
            .frame(maxWidth: .infinity, minHeight: 162, maxHeight: 162, alignment: .topLeading)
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
