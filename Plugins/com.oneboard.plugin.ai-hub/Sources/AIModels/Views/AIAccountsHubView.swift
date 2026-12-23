import SwiftUI

enum AIAccountPlatform: String, CaseIterable, Identifiable {
    case overview
    case codex
    case claude
    case gemini
    case deepseek
    case workbuddy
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
        case .workbuddy: return "WorkBuddy"
        case .customAPI: return L10n.tr("API 供应商")
        }
    }

    var systemImage: String {
        switch self {
        case .overview: return "square.grid.2x2.fill"
        case .codex: return "terminal.fill"
        case .claude: return "bubble.left.and.text.bubble.right.fill"
        case .gemini: return "sparkles"
        case .deepseek: return "creditcard.fill"
        case .workbuddy: return "desktopcomputer"
        case .customAPI: return "key.horizontal.fill"
        }
    }

    var brand: AIVendorBrand? {
        switch self {
        case .codex: return .codex
        case .claude: return .claude
        case .gemini: return .gemini
        case .deepseek: return .deepseek
        case .workbuddy: return .workbuddy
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
        case .workbuddy: return AIVendorBrand.workbuddy.tintColor
        case .customAPI: return SettingsPalette.teal
        }
    }
}

/// 统一管理各厂商官方账号与第三方 API 供应商、实时额度与余额（仅在此处新增、编辑或删除供应商）。
struct AIAccountsHubView: View {
    @AppStorage(AIAccountPlatform.selectedPlatformKey) var selectedPlatformRaw = AIAccountPlatform.overview.rawValue
    @ObservedObject var codex = CodexAccountViewModel.shared
    @ObservedObject var aiModels = AIModelSwitcherViewModel.shared
    @ObservedObject var gemini = GeminiAccountViewModel.shared
    @ObservedObject var deepseek = DeepSeekAccountViewModel.shared
    @ObservedObject var workbuddy = WorkBuddyAccountViewModel.shared
    @StateObject var usageViewModel = AIUsageViewModel()
    @State var isRefreshingAll = false
    @State var isScanningLocalAccounts = false
    @State var localScanMessage: String?
    @State var isAddingCustomSupplier = false
    @State var editingCustomProfile: AIProviderProfile?
    @State var deletingSupplierGroup: AIModelSwitcherViewModel.ReusableAPISupplierGroup?

    var selectedPlatform: AIAccountPlatform {
        AIAccountPlatform(rawValue: selectedPlatformRaw) ?? .overview
    }

    var claudeAccounts: [AIProviderProfile] {
        aiModels.profiles(for: .claude).filter { $0.kind == .official && $0.officialAccountID != nil }
    }

    var customGroups: [AIModelSwitcherViewModel.ReusableAPISupplierGroup] {
        // DeepSeek 由独立账号页管理，避免同一 Key 在 API 供应商中再次出现。
        aiModels.customSupplierGroups.filter { !$0.isDeepSeek }
    }

    var presetSupplierGroups: [AIModelSwitcherViewModel.ReusableAPISupplierGroup] {
        customGroups.filter(isPresetSupplier)
    }

    var thirdPartySupplierGroups: [AIModelSwitcherViewModel.ReusableAPISupplierGroup] {
        customGroups.filter { !isPresetSupplier($0) }
    }

    func isPresetSupplier(_ group: AIModelSwitcherViewModel.ReusableAPISupplierGroup) -> Bool {
        if group.presetID == "deepseek" { return false }
        if let presetID = group.presetID, AIProviderPreset.find(presetID) != nil { return true }
        guard let profile = group.representative else { return false }
        return AIProviderPreset.matching(profile) != nil
    }

    var connectedPlatformCount: Int {
        [
            !codex.profiles.isEmpty,
            !claudeAccounts.isEmpty,
            !gemini.profiles.isEmpty,
            !deepseek.profiles.isEmpty,
            !workbuddy.profiles.isEmpty,
            !customGroups.isEmpty,
        ].filter { $0 }.count
    }

    var totalAccountCount: Int {
        codex.profiles.count
            + claudeAccounts.count
            + gemini.profiles.count
            + deepseek.profiles.count
            + workbuddy.profiles.count
            + customGroups.count
    }

    var limitedQuotaCount: Int {
        var count = 0
        if let codexActive = codex.activeProfile ?? codex.profiles.first,
           let status = codexActive.status,
           (status.fiveHour?.remainingPercent == 0 || status.weekly?.remainingPercent == 0) {
            count += 1
        }
        // 只用当前账号自己的分桶，不回退到全局 CLI 快照，避免共享钥匙串串号误报。
        if let geminiBuckets = gemini.activeProfile?.status?.antigravityBuckets,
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
                case .workbuddy:
                    WorkBuddyAccountSettingsView()
                case .customAPI:
                    customSuppliersHubView
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .onAppear {
            usageViewModel.loadLocal(aiModels.profiles)
            Task { await deepseek.syncFromAIModelsIfNeeded() }
            codex.refreshStatusesInBackground(skipFreshSeconds: 60)
            gemini.refreshStatusesInBackground()
            Task { await workbuddy.refreshStatusesIfStale(maxAge: 300) }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            codex.refreshStatusesInBackground(skipFreshSeconds: 60)
            gemini.refreshStatusesInBackground()
            Task { await workbuddy.refreshStatusesIfStale(maxAge: 300) }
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
                initialPresetID: nil,
                excludedPresetIDs: ["deepseek", "openai", "anthropic", "gemini"],
                isCloning: false,
                onSave: { profile, key in
                    try await aiModels.save(profile, apiKey: key)
                    isAddingCustomSupplier = false
                    Task {
                        await deepseek.syncFromAIModelsIfNeeded()
                        await usageViewModel.refresh(aiModels.profiles)
                    }
                },
                onSaveAndSwitch: { profile, key in
                    try await aiModels.save(profile, apiKey: key)
                    isAddingCustomSupplier = false
                    Task {
                        await deepseek.syncFromAIModelsIfNeeded()
                        await usageViewModel.refresh(aiModels.profiles)
                    }
                },
                onCancel: {
                    isAddingCustomSupplier = false
                }
            )
        }
        .sheet(item: $editingCustomProfile) { profile in
            AIProviderEditorView(
                client: profile.client,
                profile: profile,
                savedAPIKey: aiModels.savedAPIKey(for: profile),
                allowsSwitch: false,
                initialPresetID: nil,
                excludedPresetIDs: ["deepseek", "openai", "anthropic", "gemini"],
                isCloning: false,
                onSave: { savedProfile, key in
                    try await aiModels.save(savedProfile, apiKey: key)
                    editingCustomProfile = nil
                    Task {
                        await deepseek.syncFromAIModelsIfNeeded()
                        await usageViewModel.refresh(aiModels.profiles)
                    }
                },
                onSaveAndSwitch: { savedProfile, key in
                    try await aiModels.save(savedProfile, apiKey: key)
                    editingCustomProfile = nil
                    Task {
                        await deepseek.syncFromAIModelsIfNeeded()
                        await usageViewModel.refresh(aiModels.profiles)
                    }
                },
                onCancel: {
                    editingCustomProfile = nil
                }
            )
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

    var platformSwitcherBar: some View {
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

    var overviewDashboard: some View {
        let columns = [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)]
        return ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                SettingsCard {
                    HStack(spacing: 12) {
                        HStack(spacing: 16) {
                            summaryMetric(
                                title: L10n.tr("已接入厂商"),
                                value: "\(connectedPlatformCount) / 6",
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
                        }
                        Spacer(minLength: 12)
                        HStack(spacing: 8) {
                            Button {
                                Task { await scanLocalAccounts() }
                            } label: {
                                Label(isScanningLocalAccounts ? L10n.tr("扫描中…") : L10n.tr("扫描本机账号"), systemImage: "dot.radiowaves.left.and.right")
                                    .lineLimit(1)
                            }
                            .buttonStyle(SettingsActionStyle())
                            .fixedSize(horizontal: true, vertical: false)
                            .disabled(isScanningLocalAccounts)

                            Button {
                                Task { await refreshAllPlatforms() }
                            } label: {
                                Label(isRefreshingAll ? L10n.tr("正在刷新…") : L10n.tr("刷新全部"), systemImage: "arrow.clockwise")
                                    .lineLimit(1)
                            }
                            .buttonStyle(SettingsActionStyle())
                            .fixedSize(horizontal: true, vertical: false)
                            .disabled(isRefreshingAll || totalAccountCount == 0)

                            Button {
                                isAddingCustomSupplier = true
                            } label: {
                                Label(L10n.tr("新增供应商"), systemImage: "plus")
                                    .lineLimit(1)
                            }
                            .buttonStyle(SettingsActionStyle(prominent: true))
                            .fixedSize(horizontal: true, vertical: false)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 14)
                }

                if let localScanMessage {
                    HStack(spacing: 8) {
                        Image(systemName: "info.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(SettingsPalette.accent)
                        Text(localScanMessage)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button {
                            self.localScanMessage = nil
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .featureCardStyle()
                }

                if connectedPlatformCount == 0 {
                    SettingsCard {
                        VStack(spacing: 12) {
                            Image(systemName: "person.crop.circle.badge.plus")
                                .font(.system(size: 28, weight: .medium))
                                .foregroundStyle(.secondary)
                            Text(L10n.tr("尚未添加任何供应商或账号"))
                                .font(.system(size: 14, weight: .semibold))
                            Text(L10n.tr("可添加 API 供应商、切换到上方对应厂商登录，或扫描导入本机已登录账号。"))
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                            HStack(spacing: 10) {
                                Button {
                                    Task { await scanLocalAccounts() }
                                } label: {
                                    Label(isScanningLocalAccounts ? L10n.tr("扫描中…") : L10n.tr("扫描本机账号"), systemImage: "dot.radiowaves.left.and.right")
                                }
                                .buttonStyle(SettingsActionStyle())
                                .disabled(isScanningLocalAccounts)

                                Button {
                                    isAddingCustomSupplier = true
                                } label: {
                                    Label(L10n.tr("新增供应商"), systemImage: "plus")
                                }
                                .buttonStyle(SettingsActionStyle(prominent: true))
                            }
                            .padding(.top, 2)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 32)
                        .padding(.horizontal, 20)
                    }
                } else {
                    LazyVGrid(columns: columns, alignment: .leading, spacing: 14) {
                        if !codex.profiles.isEmpty {
                            codexOverviewCard
                        }
                        if !claudeAccounts.isEmpty {
                            claudeOverviewCard
                        }
                        if !gemini.profiles.isEmpty {
                            geminiOverviewCard
                        }
                        if !workbuddy.profiles.isEmpty {
                            workbuddyOverviewCard
                        }
                        if !deepseek.profiles.isEmpty {
                            deepseekOverviewCard
                        }
                        if !customGroups.isEmpty {
                            customAPIOverviewCard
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

    private func scanLocalAccounts() async {
        guard !isScanningLocalAccounts else { return }
        isScanningLocalAccounts = true
        defer { isScanningLocalAccounts = false }

        let beforeCount = gemini.profiles.count
        _ = await gemini.syncExternalAntigravityAccount(force: true)
        let importedGemini = max(0, gemini.profiles.count - beforeCount)
        if importedGemini > 0 {
            localScanMessage = L10n.format("已扫描并导入 %@ 个本机账号", String(importedGemini))
        } else if gemini.profiles.isEmpty {
            localScanMessage = L10n.tr("未发现可导入的本机账号")
        } else {
            localScanMessage = L10n.tr("本机账号已同步")
        }
    }

    var customSuppliersHubView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    Text(L10n.tr("API 供应商"))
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

                if presetSupplierGroups.isEmpty, thirdPartySupplierGroups.isEmpty {
                    SettingsCard {
                        FeatureEmptyState(
                            title: L10n.tr("暂无 API 供应商"),
                            subtitle: "",
                            icon: "key.horizontal"
                        )
                    }
                } else {
                    if !presetSupplierGroups.isEmpty {
                        supplierSection(title: L10n.tr("预设供应商"), groups: presetSupplierGroups)
                    }
                    if !thirdPartySupplierGroups.isEmpty {
                        supplierSection(title: L10n.tr("第三方 API"), groups: thirdPartySupplierGroups)
                    }
                }
            }
            .padding(.horizontal, InterfaceMetrics.pageInset)
            .padding(.top, 2)
            .padding(.bottom, 28)
        }
        .scrollIndicators(.hidden)
    }

    func supplierSection(title: String, groups: [AIModelSwitcherViewModel.ReusableAPISupplierGroup]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(title).font(.system(size: 12, weight: .semibold))
                Text("\(groups.count)").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 2)
            SettingsCard {
                VStack(spacing: 0) {
                    ForEach(Array(groups.enumerated()), id: \.element.id) { index, group in
                        if index > 0 { Divider().opacity(0.45).padding(.horizontal, 16) }
                        customSupplierRow(group)
                            .padding(16)
                    }
                }
            }
        }
    }

    func customSupplierRow(_ group: AIModelSwitcherViewModel.ReusableAPISupplierGroup) -> some View {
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

    func summaryMetric(title: String, value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
            Text(value)
                .font(.system(size: 16, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(tint)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
        }
    }

}
