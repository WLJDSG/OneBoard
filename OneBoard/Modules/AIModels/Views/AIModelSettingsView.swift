import SwiftUI

private enum AIServiceScope: String, CaseIterable, Identifiable {
    case codex
    case claude
    case antigravity
    case workbuddy
    case builtIn

    var id: String { rawValue }

    var title: String {
        switch self {
        case .codex: return "ChatGPT"
        case .claude: return "Claude Code"
        case .antigravity: return "Antigravity"
        case .workbuddy: return "WorkBuddy"
        case .builtIn: return L10n.tr("OneBoard 内置")
        }
    }

    var brand: AIVendorBrand? {
        switch self {
        case .codex: return .codex
        case .claude: return .claude
        case .antigravity: return .antigravity
        case .workbuddy: return .workbuddy
        case .builtIn: return nil
        }
    }

    var systemImage: String {
        switch self {
        case .codex: return "terminal.fill"
        case .claude: return "bubble.left.and.text.bubble.right.fill"
        case .antigravity: return "sparkles"
        case .workbuddy: return "desktopcomputer"
        case .builtIn: return "wand.and.stars"
        }
    }

    var iconColor: Color {
        switch self {
        case .codex: return AIVendorBrand.codex.tintColor
        case .claude: return AIVendorBrand.claude.tintColor
        case .antigravity: return AIVendorBrand.antigravity.tintColor
        case .workbuddy: return AIVendorBrand.workbuddy.tintColor
        case .builtIn: return .purple
        }
    }
}

private struct EditorSheetState: Identifiable {
    let id = UUID()
    let client: AIClient
    let profile: AIProviderProfile?
    let savedAPIKey: String?
    let initialPresetID: String?
    let isCloning: Bool
}

struct AIModelSettingsView: View {
    @StateObject private var viewModel = AIModelSwitcherViewModel.shared
    @StateObject private var codexAccountViewModel = CodexAccountViewModel.shared
    @StateObject private var geminiViewModel = GeminiAccountViewModel.shared
    @StateObject private var workBuddyViewModel = WorkBuddyAccountViewModel.shared
    @StateObject private var usageViewModel = AIUsageViewModel()
    @State private var selectedScope: AIServiceScope = .codex
    @State private var editorDraft: EditorSheetState?
    @State private var showLibraryPicker = false
    @State private var deletingProfile: AIProviderProfile?
    @State private var toolsMenuHovered = false
    @State private var toastMessage: String?
    @State private var toastDismissTask: Task<Void, Never>?

    @AppStorage(ConfiguredAITranslationService.selectionKey) private var translationProviderID = ""
    @AppStorage(Constants.UserDefaultsKeys.translationServiceType) private var translationServiceType = TranslationServiceType.apple.rawValue
    @AppStorage(Constants.UserDefaultsKeys.ocrAIProviderID) private var ocrProviderID = ""
    @AppStorage(Constants.UserDefaultsKeys.ocrServiceType) private var ocrServiceType = "apple"
    @AppStorage("textTools.aiProviderID") private var textToolsProviderID = ""

    private var selectedClient: AIClient {
        switch selectedScope {
        case .claude: return .claude
        case .antigravity: return .antigravity
        case .workbuddy: return .workbuddy
        default: return .codex
        }
    }

    private func scopeCount(for scope: AIServiceScope) -> Int {
        switch scope {
        case .codex: return viewModel.profiles(for: .codex).count
        case .claude: return viewModel.profiles(for: .claude).count
        case .antigravity: return geminiViewModel.profiles.count + viewModel.profiles(for: .antigravity).count
        case .workbuddy: return workBuddyViewModel.profiles.count + viewModel.profiles(for: .workbuddy).count
        case .builtIn: return 0
        }
    }

    private var isRefreshingAny: Bool {
        usageViewModel.isRefreshing
            || !codexAccountViewModel.refreshingAccountIDs.isEmpty
            || !geminiViewModel.refreshingAccountIDs.isEmpty
            || geminiViewModel.isRefreshingAntigravityQuota
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 10) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(AIServiceScope.allCases) { scope in
                            let isSelected = selectedScope == scope
                            let count = scopeCount(for: scope)
                            Button { selectedScope = scope } label: {
                                HStack(spacing: 6) {
                                    if let brand = scope.brand {
                                        AIVendorBrandIcon(brand: brand, size: 14)
                                    } else {
                                        Image(systemName: scope.systemImage)
                                            .font(.system(size: 11, weight: .semibold))
                                            .foregroundStyle(isSelected ? SettingsPalette.accent : scope.iconColor)
                                    }
                                    Text(scope.title)
                                        .lineLimit(1)
                                        .fixedSize(horizontal: true, vertical: false)
                                    if count > 0 {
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
            .padding(.horizontal, InterfaceMetrics.pageInset)

            if selectedScope == .builtIn {
                builtInCapabilitiesView
            } else if selectedScope == .antigravity {
                antigravityClientView
            } else if selectedScope == .workbuddy {
                workBuddyClientView
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        officialAccountsClientSection

                        customProvidersSection
                    }
                    .padding(.horizontal, InterfaceMetrics.pageInset)
                    .padding(.top, 2)
                    .padding(.bottom, 28)
                }
                .scrollIndicators(.hidden)
            }
        }
        .overlay(alignment: .top) {
            if let toastMessage {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(SettingsPalette.teal)
                    Text(toastMessage)
                        .font(.system(size: 12.5, weight: .medium))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(.ultraThickMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(FeaturePalette.border, lineWidth: 1))
                .shadow(color: .black.opacity(0.12), radius: 10, y: 4)
                .padding(.top, 8)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .onAppear {
            codexAccountViewModel.refreshState()
            geminiViewModel.refreshState()
            geminiViewModel.refreshStatusesInBackground()
        }
        .onChange(of: viewModel.statusMessage) { _, message in
            guard let message, !message.isEmpty else { return }
            showSwitchToast(message)
            viewModel.statusMessage = nil
        }
        .task { await usageViewModel.refresh(viewModel.profiles) }
        .onReceive(Timer.publish(every: 5, on: .main, in: .common).autoconnect()) { _ in
            usageViewModel.loadLocal(viewModel.profiles)
        }
        .sheet(isPresented: $showLibraryPicker) {
            AISupplierLibraryPickerSheet(
                targetClient: selectedClient,
                clientDisplayTitle: selectedScope.title,
                groups: viewModel.customSupplierGroups,
                usageViewModel: usageViewModel,
                onSelectSupplier: { group, modelOverride in
                    Task {
                        if let rep = group.representative {
                            _ = try? await viewModel.linkSupplier(from: rep, to: selectedClient, modelOverride: modelOverride)
                        } else if let ds = group.deepSeekAccount {
                            _ = try? await viewModel.linkDeepSeekAccount(ds, to: selectedClient, modelOverride: modelOverride)
                        }
                        showLibraryPicker = false
                        await usageViewModel.refresh(viewModel.profiles)
                    }
                },
                onOpenSuppliers: {
                    showLibraryPicker = false
                    UserDefaults.standard.set(AIAccountPlatform.customAPI.rawValue, forKey: AIAccountPlatform.selectedPlatformKey)
                    SettingsWindowManager.shared.show(selectedTab: .aiAccounts)
                },
                onClose: { showLibraryPicker = false }
            )
        }
        .sheet(item: $editorDraft) { draft in
            AIProviderEditorView(
                client: draft.client,
                profile: draft.profile,
                savedAPIKey: draft.savedAPIKey,
                initialPresetID: draft.initialPresetID,
                isCloning: draft.isCloning
            ) { savedProfile, key in
                try await viewModel.save(savedProfile, apiKey: key)
                editorDraft = nil
                Task { await DeepSeekAccountViewModel.shared.syncFromAIModelsIfNeeded() }
            } onSaveAndSwitch: { savedProfile, key in
                try await viewModel.saveAndSwitch(savedProfile, apiKey: key)
                editorDraft = nil
                Task { await DeepSeekAccountViewModel.shared.syncFromAIModelsIfNeeded() }
            } onCancel: {
                editorDraft = nil
            }
        }
        .alert(L10n.tr("移除模型配置？"), isPresented: deleteAlertBinding, presenting: deletingProfile) { profile in
            Button(L10n.tr("取消"), role: .cancel) {}
            Button(L10n.tr("移除"), role: .destructive) {
                viewModel.delete(profile)
                deletingProfile = nil
            }
        } message: { profile in
            Text(L10n.format("仅从 %@ 移除“%@”，不会删除「供应商」库中保存的账号与 API Key。", selectedScope.title, String(describing: profile.title)))
        }
    }

    private func showSwitchToast(_ message: String) {
        toastDismissTask?.cancel()
        withAnimation(.easeOut(duration: 0.2)) {
            toastMessage = message
        }
        toastDismissTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(2.2))
            guard !Task.isCancelled else { return }
            withAnimation(.easeIn(duration: 0.2)) {
                toastMessage = nil
            }
        }
    }

    private var deleteAlertBinding: Binding<Bool> {
        Binding(
            get: { deletingProfile != nil },
            set: { if !$0 { deletingProfile = nil } }
        )
    }

    private var activeSummaryLine: some View {
        let clientProfiles = viewModel.profiles(for: selectedClient)
        let activeID = viewModel.activeID(for: selectedClient)
        let activeProfile = clientProfiles.first { $0.id == activeID }

        return HStack(spacing: 8) {
            Circle()
                .fill(activeProfile != nil ? SettingsPalette.teal : Color.secondary.opacity(0.4))
                .frame(width: 6, height: 6)
            if let activeProfile {
                Text(L10n.format("生效中：%@ · %@", activeProfile.title, activeProfile.model))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            } else {
                Text(L10n.format("%@ 使用默认官方登录或尚未选择模型", selectedScope.title))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Text(selectedScope == .codex ? L10n.tr("切换将写入 ChatGPT / Codex 配置") : L10n.tr("切换后新会话生效"))
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
        }
    }

    private func statusBanner(_ message: String, dismissable: Bool = true) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "info.circle.fill")
                .font(.system(size: 12))
                .foregroundStyle(SettingsPalette.accent)
            Text(message)
                .font(.system(size: 12))
                .foregroundStyle(.primary)
                .textSelection(.enabled)
            Spacer(minLength: 8)
            if dismissable {
                Button {
                    viewModel.statusMessage = nil
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 20, height: 20)
                }
                .buttonStyle(.plain)
                .help(L10n.tr("关闭提示"))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(SettingsPalette.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(SettingsPalette.accent.opacity(0.18), lineWidth: 1)
        )
    }

    @ViewBuilder
    private var antigravityClientView: some View {
        let hasActiveCustom = viewModel.activeID(for: .antigravity) != nil
        let officialAccounts = geminiViewModel.profiles
        let columns = [
            GridItem(.flexible(minimum: 240), spacing: 12),
            GridItem(.flexible(minimum: 240), spacing: 12),
        ]

        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(L10n.tr("Antigravity 官方账号"))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4)

                    if officialAccounts.isEmpty {
                        SettingsCard {
                            HStack(spacing: 12) {
                                AIVendorBadgeView(brand: .antigravity, size: 38)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(L10n.tr("还没有 Google / Antigravity 账号"))
                                        .font(.system(size: 13.5, weight: .semibold))
                                    Text(L10n.tr("请在「供应商 → Google」中添加官方账号，即可在此一键切换账号与查看 Gemini 及 Codex/Claude 额度。"))
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button(L10n.tr("前往添加")) {
                                    UserDefaults.standard.set(AIAccountPlatform.gemini.rawValue, forKey: AIAccountPlatform.selectedPlatformKey)
                                    SettingsWindowManager.shared.show(selectedTab: .aiAccounts)
                                }
                                .buttonStyle(SettingsActionStyle(prominent: true))
                            }
                            .padding(16)
                        }
                    } else {
                        LazyVGrid(columns: columns, spacing: 12) {
                            ForEach(officialAccounts) { account in
                                    AntigravityOfficialAccountCard(
                                        account: account,
                                        isActive: !hasActiveCustom && geminiViewModel.activeAccountID == account.id,
                                        isSwitching: geminiViewModel.isSwitching,
                                        onSwitch: {
                                            Task {
                                                let message = await geminiViewModel.switchAccount(id: account.id)
                                                showSwitchToast(message)
                                            }
                                        },
                                        onRelogin: {
                                            Task {
                                                let ok = await geminiViewModel.reloginAccount(id: account.id)
                                                showSwitchToast(ok ? L10n.tr("已重新登录，额度已更新") : L10n.tr("重新登录未完成"))
                                            }
                                        }
                                    )
                            }
                        }
                    }
                }

                customProvidersSection
            }
            .padding(.horizontal, InterfaceMetrics.pageInset)
            .padding(.top, 2)
            .padding(.bottom, 28)
        }
        .scrollIndicators(.hidden)
    }

    @ViewBuilder
    private var workBuddyClientView: some View {
        let accounts = workBuddyViewModel.profiles
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(L10n.tr("WorkBuddy 账号"))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4)

                    if accounts.isEmpty {
                        SettingsCard {
                            HStack(spacing: 12) {
                                AIVendorBadgeView(brand: .workbuddy, size: 38)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(L10n.tr("还没有 WorkBuddy 账号"))
                                        .font(.system(size: 13.5, weight: .semibold))
                                    Text(L10n.tr("请在「供应商 → WorkBuddy」中添加登录凭证，即可在此切换账号并开启每日自动签到。"))
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button(L10n.tr("前往添加")) {
                                    UserDefaults.standard.set(AIAccountPlatform.workbuddy.rawValue, forKey: AIAccountPlatform.selectedPlatformKey)
                                    SettingsWindowManager.shared.show(selectedTab: .aiAccounts)
                                }
                                .buttonStyle(SettingsActionStyle(prominent: true))
                            }
                            .padding(16)
                        }
                    } else {
                        LazyVGrid(columns: [GridItem(.flexible(minimum: 240), spacing: 12), GridItem(.flexible(minimum: 240), spacing: 12)], spacing: 12) {
                            ForEach(accounts) { account in
                                let isActive = workBuddyViewModel.activeAccountID == account.id
                                let subscription = account.quotaSnapshot?.subscriptionPackages.first
                                let fixedRemaining = account.quotaSnapshot?.fixedRemainingCredits
                                SettingsCard {
                                    VStack(alignment: .leading, spacing: 10) {
                                        HStack(spacing: 10) {
                                            if let raw = account.avatarURL, let url = URL(string: raw) {
                                                AsyncImage(url: url) { phase in
                                                    if case let .success(image) = phase {
                                                        image
                                                            .resizable()
                                                            .scaledToFill()
                                                            .frame(width: 34, height: 34)
                                                            .clipShape(Circle())
                                                    } else {
                                                        AIVendorBadgeView(brand: .workbuddy, size: 34)
                                                    }
                                                }
                                            } else {
                                                AIVendorBadgeView(brand: .workbuddy, size: 34)
                                            }
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(account.displayTitle)
                                                    .font(.system(size: 13.5, weight: .semibold))
                                                    .lineLimit(1)
                                                if let status = account.checkinStatus {
                                                    Text(status.todayCheckedIn
                                                        ? L10n.format("今日已签 +%@ · 连签 %@ 天", String(status.todayCredit), String(status.streakDays))
                                                        : L10n.format("今日待签到 · 连签 %@ 天", String(status.streakDays)))
                                                        .font(.system(size: 11))
                                                        .foregroundStyle(status.todayCheckedIn ? SettingsPalette.teal : .secondary)
                                                } else {
                                                    Text(L10n.tr("已保存登录凭证"))
                                                        .font(.system(size: 11))
                                                        .foregroundStyle(.secondary)
                                                }
                                            }
                                            Spacer(minLength: 6)
                                            if isActive {
                                                Text(L10n.tr("使用中"))
                                                    .font(.system(size: 11, weight: .semibold))
                                                    .foregroundStyle(SettingsPalette.teal)
                                                    .padding(.horizontal, 10)
                                                    .padding(.vertical, 4)
                                                    .background(SettingsPalette.teal.opacity(0.12), in: Capsule())
                                            } else {
                                                Text(L10n.tr("切换账号"))
                                                    .font(.system(size: 11, weight: .medium))
                                                    .foregroundStyle(SettingsPalette.accent)
                                                    .padding(.horizontal, 10)
                                                    .padding(.vertical, 4)
                                                    .background(SettingsPalette.accent.opacity(0.10), in: Capsule())
                                            }
                                        }

                                        if subscription != nil || fixedRemaining != nil {
                                            HStack(spacing: 10) {
                                                if let subscription {
                                                    HStack(spacing: 8) {
                                                        AIUnifiedQuotaRingView(
                                                            percent: subscription.remainingPercent,
                                                            tint: subscription.remainingPercent <= 20 ? OneBoardColors.warning : SettingsPalette.accent,
                                                            size: 32,
                                                            lineWidth: 3.5
                                                        )
                                                        VStack(alignment: .leading, spacing: 1) {
                                                            Text(subscription.packageName)
                                                                .font(.system(size: 11.5, weight: .semibold))
                                                                .lineLimit(1)
                                                            Text(subscription.isUnlimited
                                                                ? L10n.tr("无限额度")
                                                                : L10n.format("剩余 %@ / %@", String(Int(subscription.remainingCapacity)), String(Int(subscription.totalCapacity))))
                                                                .font(.system(size: 10.5))
                                                                .foregroundStyle(.secondary)
                                                        }
                                                    }
                                                }
                                                if let fixedRemaining {
                                                    Text(L10n.format("固定积分剩余 %@ 积分", String(Int(fixedRemaining))))
                                                        .font(.system(size: 11, weight: .medium))
                                                        .foregroundStyle(SettingsPalette.muted)
                                                        .padding(.horizontal, 9)
                                                        .padding(.vertical, 5)
                                                        .background(Color.primary.opacity(0.04), in: Capsule())
                                                }
                                                Spacer(minLength: 0)
                                            }
                                        }
                                    }
                                    .padding(14)
                                }
                                .overlay(
                                    RoundedRectangle(cornerRadius: InterfaceMetrics.cardRadius)
                                        .strokeBorder(isActive ? SettingsPalette.teal.opacity(0.55) : .clear, lineWidth: 1.3)
                                )
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    guard !isActive, !workBuddyViewModel.isSwitching else { return }
                                    Task {
                                        let message = await workBuddyViewModel.switchAccount(id: account.id)
                                        showSwitchToast(message)
                                    }
                                }
                            }
                        }
                    }
                }

                customProvidersSection
            }
            .padding(.horizontal, InterfaceMetrics.pageInset)
            .padding(.top, 2)
            .padding(.bottom, 28)
        }
        .scrollIndicators(.hidden)
    }

    @ViewBuilder
    private var officialAccountsClientSection: some View {
        let activeProfile = viewModel.activeID(for: selectedClient).flatMap { id in
            viewModel.profiles.first(where: { $0.id == id })
        }

        VStack(alignment: .leading, spacing: 10) {
            Text(L10n.format("%@ 官方账号", selectedScope.title))
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)

            if selectedClient == .codex {
                if codexAccountViewModel.profiles.isEmpty {
                    officialEmptyCard(client: .codex)
                } else {
                    let personal = codexAccountViewModel.profiles.filter(\.isPersonalWorkspace)
                    let organization = codexAccountViewModel.profiles.filter { !$0.isPersonalWorkspace }
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(personal) { account in
                            codexOfficialCard(account, activeProfile: activeProfile)
                        }
                        ForEach(organization) { account in
                            codexOfficialCard(account, activeProfile: activeProfile)
                        }
                    }
                }
            } else {
                let claudeOfficials = viewModel.profiles(for: .claude).filter { $0.kind == .official }
                if claudeOfficials.isEmpty {
                    officialEmptyCard(client: .claude)
                } else {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(claudeOfficials) { account in
                            claudeOfficialCard(account, isActive: activeProfile?.id == account.id)
                        }
                    }
                }
            }
        }
    }

    private func codexOfficialCard(_ account: CodexAccountProfile, activeProfile: AIProviderProfile?) -> some View {
        let isUsingOfficial: Bool = {
            guard let activeProfile else {
                return codexAccountViewModel.activeAccountID == account.id
            }
            guard activeProfile.kind == .official else { return false }
            if let linkedID = activeProfile.officialAccountID {
                return linkedID == account.id
            }
            return codexAccountViewModel.activeAccountID == account.id
        }()

        return SettingsCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    AIVendorBadgeView(brand: .codex, size: 38)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(account.title)
                                .font(.system(size: 14, weight: .semibold))
                                .lineLimit(1)
                            AIWorkspaceRoleBadge(isPersonal: account.isPersonalWorkspace, workspaceLabel: account.workspaceKindLabel)
                            if let plan = account.planType, !plan.isEmpty {
                                Text(plan.uppercased())
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(SettingsPalette.accent)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(SettingsPalette.accent.opacity(0.1), in: Capsule())
                            }
                            if isUsingOfficial {
                                Text(L10n.tr("使用中"))
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(SettingsPalette.teal)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2.5)
                                    .background(SettingsPalette.teal.opacity(0.12), in: Capsule())
                            }
                        }
                        if let email = account.email, !email.isEmpty, email != account.title {
                            Text(email)
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()

                    Button {
                        Task { await codexAccountViewModel.refreshAccountStatus(id: account.id) }
                    } label: {
                        if codexAccountViewModel.refreshingAccountIDs.contains(account.id) {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 12))
                        }
                    }
                    .buttonStyle(SettingsActionStyle())
                    .help(L10n.tr("刷新官方额度"))

                    if !isUsingOfficial {
                        Button(L10n.tr("使用此账号")) {
                            Task { await viewModel.activateOfficialAccount(for: .codex, accountID: account.id) }
                        }
                        .buttonStyle(SettingsActionStyle(prominent: true))
                        .disabled(viewModel.isSwitching)
                    }
                }

                if let status = account.status, (status.fiveHour != nil || status.weekly != nil) {
                    HStack(spacing: 14) {
                        if let fiveHour = status.fiveHour {
                            AIUnifiedQuotaBarRow(
                                label: QuotaWindowDuration.label(minutes: fiveHour.windowMinutes),
                                percent: fiveHour.remainingPercent,
                                resetAt: fiveHour.resetAt
                            )
                            .padding(14)
                            .background(SettingsPalette.accent.opacity(0.035), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        if let weekly = status.weekly {
                            AIUnifiedQuotaBarRow(
                                label: QuotaWindowDuration.label(minutes: weekly.windowMinutes),
                                percent: weekly.remainingPercent,
                                resetAt: weekly.resetAt
                            )
                            .padding(14)
                            .background(SettingsPalette.accent.opacity(0.035), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                    }
                } else {
                    Text(account.statusError ?? L10n.tr("点击右侧刷新按钮获取 5 小时与 1 周额度"))
                        .font(.system(size: 11.5))
                        .foregroundStyle(account.statusError == nil ? Color.secondary : OneBoardColors.warning)
                }
            }
            .padding(16)
        }
        .overlay(
            RoundedRectangle(cornerRadius: InterfaceMetrics.cardRadius)
                .strokeBorder(isUsingOfficial ? SettingsPalette.teal.opacity(0.45) : .clear, lineWidth: 1.2)
        )
    }

    private func claudeOfficialCard(_ profile: AIProviderProfile, isActive: Bool) -> some View {
        SettingsCard {
            HStack(spacing: 10) {
                AIVendorBadgeView(brand: .claude, size: 36)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(profile.title)
                            .font(.system(size: 14, weight: .semibold))
                        if isActive {
                            Text(L10n.tr("使用中"))
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(SettingsPalette.teal)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(SettingsPalette.teal.opacity(0.12), in: Capsule())
                        }
                    }
                    Text("\(profile.model) · \(L10n.tr("Anthropic 官方 OAuth 订阅"))")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if !isActive {
                    Button(L10n.tr("使用此账号")) {
                        Task { await viewModel.switchProfile(id: profile.id) }
                    }
                    .buttonStyle(SettingsActionStyle(prominent: true))
                    .disabled(viewModel.isSwitching)
                }
            }
            .padding(16)
        }
        .overlay(
            RoundedRectangle(cornerRadius: InterfaceMetrics.cardRadius)
                .strokeBorder(isActive ? SettingsPalette.teal.opacity(0.45) : .clear, lineWidth: 1.2)
        )
    }

    private func officialEmptyCard(client: AIClient) -> some View {
        SettingsCard {
            HStack(spacing: 12) {
                AIVendorBadgeView(brand: AIVendorBrand.from(client: client), size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.format("尚未登录 %@ 官方账号", client == .codex ? "OpenAI / ChatGPT" : "Anthropic"))
                        .font(.system(size: 13.5, weight: .semibold))
                }
                Spacer()
                Button(L10n.tr("去「供应商」登录")) {
                    UserDefaults.standard.set(
                        client == .codex ? AIAccountPlatform.codex.rawValue : AIAccountPlatform.claude.rawValue,
                        forKey: AIAccountPlatform.selectedPlatformKey
                    )
                    SettingsWindowManager.shared.show(selectedTab: .aiAccounts)
                }
                .buttonStyle(SettingsActionStyle(prominent: true))
            }
            .padding(16)
        }
    }

    private var customProvidersSection: some View {
        let customProfiles = viewModel.profiles(for: selectedClient).filter { $0.kind == .custom }
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(L10n.tr("已添加的第三方模型"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                Text("\(customProfiles.count)")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.primary.opacity(0.05), in: Capsule())
                Spacer()
                Button {
                    showLibraryPicker = true
                } label: {
                    Label(L10n.tr("添加模型"), systemImage: "plus")
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
                .buttonStyle(SettingsActionStyle(prominent: true))
                .fixedSize(horizontal: true, vertical: false)
            }
            .padding(.horizontal, 4)

            if customProfiles.isEmpty {
                guidedEmptyState
            } else {
                SettingsReorderList(
                    items: customProfiles,
                    title: { $0.title },
                    onCommit: { ids in
                        let officialIDs = viewModel.profiles(for: selectedClient).filter { $0.kind == .official }.map(\.id)
                        viewModel.reorderProfiles(officialIDs + ids, client: selectedClient)
                    }
                ) { profile, dragHandle in
                    profileRow(profile, dragHandle: dragHandle)
                }
                .id(selectedClient)
            }
        }
    }

    private var guidedEmptyState: some View {
        SettingsCard {
            VStack(spacing: 12) {
                AIVendorBadgeView(brand: selectedScope.brand ?? .generic, size: 40)
                Text(L10n.format("暂未为 %@ 添加第三方模型", selectedScope.title))
                    .font(.system(size: 13.5, weight: .semibold))
                Text(L10n.tr("只允许从「供应商」库选用已配好的模型与 Key；若需新增供应商请先前往「供应商」页添加。"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                HStack(spacing: 10) {
                    Button {
                        showLibraryPicker = true
                    } label: {
                        Label(L10n.tr("添加供应商模型"), systemImage: "plus.circle")
                    }
                    .buttonStyle(SettingsActionStyle(prominent: true))

                    Button {
                        UserDefaults.standard.set(AIAccountPlatform.customAPI.rawValue, forKey: AIAccountPlatform.selectedPlatformKey)
                        SettingsWindowManager.shared.show(selectedTab: .aiAccounts)
                    } label: {
                        Label(L10n.tr("前往「供应商」"), systemImage: "arrow.up.right")
                    }
                    .buttonStyle(SettingsActionStyle())
                }
                .padding(.top, 2)
            }
            .frame(maxWidth: .infinity)
            .padding(22)
        }
    }

    private var builtInCapabilitiesView: some View {
        let translationUsesAIMode = translationServiceType == TranslationServiceType.deepSeek.rawValue || translationServiceType == "third_party"
        let translationSummary = ConfiguredAISelectionService.displaySummary(for: translationProviderID)
        let translationBadge: (text: String, active: Bool) = {
            if translationUsesAIMode {
                if let translationSummary {
                    return ("\(translationSummary.vendor) · \(translationSummary.model)", true)
                }
                return (L10n.tr("待选择 AI 模型"), false)
            }
            if translationServiceType == TranslationServiceType.google.rawValue {
                return ("Google 翻译", true)
            }
            if translationServiceType == TranslationServiceType.deepL.rawValue {
                return ("DeepL 翻译", true)
            }
            return (L10n.tr("Apple 系统翻译"), false)
        }()

        let ocrSummary = ConfiguredAISelectionService.displaySummary(for: ocrProviderID)
        let ocrBadge: (text: String, active: Bool) = {
            if ocrServiceType == "third_party" {
                if let ocrSummary {
                    return ("\(ocrSummary.vendor) · \(ocrSummary.model)", true)
                }
                return (L10n.tr("待选择 AI 模型"), false)
            }
            return (L10n.tr("Apple Vision（离线）"), false)
        }()

        let textSummary = ConfiguredAISelectionService.displaySummary(for: textToolsProviderID)
        let textBadge: (text: String, active: Bool) = {
            if let textSummary {
                return ("\(textSummary.vendor) · \(textSummary.model)", true)
            }
            return (L10n.tr("待选择模型"), false)
        }()

        return ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                SettingsCard {
                    VStack(spacing: 0) {
                        capabilityBindingRow(
                            title: L10n.tr("AI 翻译"),
                            subtitle: L10n.tr("划词翻译、译文润色，与「翻译」设置双向同步"),
                            icon: "character.bubble.fill",
                            color: .teal,
                            statusText: translationBadge.text,
                            statusActive: translationBadge.active,
                            selection: $translationProviderID,
                            engineOptions: [
                                BuiltInEngineOption(id: TranslationServiceType.apple.rawValue, title: L10n.tr("Apple 系统翻译"), badgeText: L10n.tr("系统翻译")),
                                BuiltInEngineOption(id: TranslationServiceType.google.rawValue, title: "Google 翻译", badgeText: "Google"),
                                BuiltInEngineOption(id: TranslationServiceType.deepL.rawValue, title: "DeepL 翻译", badgeText: "DeepL"),
                            ],
                            engineMode: $translationServiceType,
                            aiEngineModeValue: TranslationServiceType.deepSeek.rawValue
                        )
                        Divider().opacity(0.45).padding(.horizontal, 18)
                        capabilityBindingRow(
                            title: L10n.tr("AI 文字识别"),
                            subtitle: L10n.tr("复杂版面、手写与公式 OCR，与「文字识别」设置双向同步"),
                            icon: "text.viewfinder",
                            color: .blue,
                            statusText: ocrBadge.text,
                            statusActive: ocrBadge.active,
                            selection: $ocrProviderID,
                            engineOptions: [
                                BuiltInEngineOption(id: "apple", title: L10n.tr("Apple Vision（离线免费）"), badgeText: L10n.tr("离线 OCR")),
                            ],
                            engineMode: $ocrServiceType,
                            aiEngineModeValue: "third_party"
                        )
                        Divider().opacity(0.45).padding(.horizontal, 18)
                        capabilityBindingRow(
                            title: L10n.tr("AI 文本助手"),
                            subtitle: L10n.tr("工具箱内的润色、摘要与报错解释"),
                            icon: "wand.and.stars",
                            color: .purple,
                            statusText: textBadge.text,
                            statusActive: textBadge.active,
                            selection: $textToolsProviderID,
                            engineOptions: [],
                            engineMode: nil,
                            aiEngineModeValue: ""
                        )
                    }
                }
            }
            .padding(.horizontal, InterfaceMetrics.pageInset)
            .padding(.top, 4)
            .padding(.bottom, 28)
        }
        .scrollIndicators(.hidden)
    }

    private func capabilityBindingRow(
        title: String,
        subtitle: String,
        icon: String,
        color: Color,
        statusText: String,
        statusActive: Bool,
        selection: Binding<String>,
        engineOptions: [BuiltInEngineOption],
        engineMode: Binding<String>?,
        aiEngineModeValue: String
    ) -> some View {
        HStack(alignment: .center, spacing: 14) {
            SettingsBadgeIcon(symbol: icon, color: color, size: 28)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(title)
                        .font(.system(size: 13.5, weight: .semibold))
                    Text(statusText)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(statusActive ? SettingsPalette.teal : .secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background((statusActive ? SettingsPalette.teal : Color.primary).opacity(0.07), in: Capsule())
                        .lineLimit(1)
                }
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 10)
            AIConfiguredModelPicker(
                selection: selection,
                showsManageButton: false,
                engineOptions: engineOptions,
                engineMode: engineMode,
                aiEngineModeValue: aiEngineModeValue
            )
            .frame(width: 260)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 13)
    }

    private func profileRow(_ profile: AIProviderProfile, dragHandle: AnyView) -> some View {
        let linkedCodexAccount: CodexAccountProfile? = profile.client == .codex && profile.kind == .official
            ? (profile.officialAccountID == nil
                ? codexAccountViewModel.activeProfile
                : codexAccountViewModel.profiles.first { $0.id == profile.officialAccountID })
            : nil
        let isRefreshingCard: Bool = {
            if profile.kind == .official {
                if let accountID = linkedCodexAccount?.id {
                    return codexAccountViewModel.refreshingAccountIDs.contains(accountID)
                }
                return false
            }
            return usageViewModel.refreshingProfileIDs.contains(profile.id)
        }()

        return AIProviderSettingsCard(
            profile: profile,
            active: viewModel.activeID(for: selectedClient) == profile.id,
            switching: viewModel.isSwitching,
            isSwitchingThis: viewModel.switchingProfileID == profile.id,
            isRefreshing: isRefreshingCard,
            snapshot: usageViewModel.snapshots[profile.id],
            error: usageViewModel.errors[profile.id],
            today: usageViewModel.localToday[profile.id],
            total: usageViewModel.localTotal[profile.id],
            codexAccount: linkedCodexAccount,
            officialQuota: AIProviderQuotaPresentation.make(profile: profile, activeCodexAccount: linkedCodexAccount),
            quickModels: usageViewModel.quickModels[profile.id] ?? [],
            isLoadingModels: usageViewModel.loadingModelProfileIDs.contains(profile.id),
            dragHandle: dragHandle,
            allowsEditSupplier: false,
            removeActionTitle: L10n.tr("移除模型"),
            onSwitch: { Task { await viewModel.switchProfile(id: profile.id) } },
            onRefresh: {
                Task {
                    if profile.kind == .official, profile.client == .codex {
                        if let accountID = linkedCodexAccount?.id {
                            await codexAccountViewModel.refreshAccountStatus(id: accountID)
                        } else {
                            await codexAccountViewModel.refreshAllAccountStatuses()
                        }
                    } else {
                        await usageViewModel.refresh(profile: profile)
                    }
                }
            },
            onEdit: {
                editorDraft = EditorSheetState(
                    client: profile.client,
                    profile: profile,
                    savedAPIKey: viewModel.savedAPIKey(for: profile),
                    initialPresetID: nil,
                    isCloning: false
                )
            },
            onClone: {
                let draft = viewModel.cloneDraft(from: profile)
                editorDraft = EditorSheetState(
                    client: draft.client,
                    profile: draft,
                    savedAPIKey: viewModel.savedAPIKey(for: profile),
                    initialPresetID: nil,
                    isCloning: true
                )
            },
            onDelete: { deletingProfile = profile },
            onManageAccount: profile.kind == .official ? {
                SettingsWindowManager.shared.show(selectedTab: profile.client == .codex ? .codexAccounts : .claudeAccounts)
            } : nil,
            onQuickSelectModel: { newModel in
                Task { await viewModel.quickSwitchModel(newModel, for: profile) }
            },
            onLoadQuickModels: {
                Task { await usageViewModel.loadQuickModels(for: profile) }
            },
            quickModelError: usageViewModel.quickModelErrors[profile.id],
            onRetryQuickModels: {
                Task { await usageViewModel.loadQuickModels(for: profile, force: true) }
            }
        )
    }

}

private struct ToolProviderMiniCard: View {
    let profile: AIProviderProfile
    let onTap: () -> Void

    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 10) {
                AIVendorBadgeView(brand: AIVendorBrand.from(profile: profile), size: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text(profile.title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(profile.model)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 4)
                Text(profile.client == .codex ? "ChatGPT" : "Claude Code")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.primary.opacity(0.05), in: Capsule())
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .featureCardStyle()
            .overlay(
                RoundedRectangle(cornerRadius: InterfaceMetrics.cardRadius)
                    .strokeBorder(hovered ? SettingsPalette.accent.opacity(0.35) : .clear, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .animation(reduceMotion ? nil : InterfaceMotion.feedback, value: hovered)
        .onHover { hovered = $0 }
    }
}

private struct AISupplierLibraryPickerSheet: View {
    let targetClient: AIClient
    let clientDisplayTitle: String
    let groups: [AIModelSwitcherViewModel.ReusableAPISupplierGroup]
    @ObservedObject var usageViewModel: AIUsageViewModel
    let onSelectSupplier: (AIModelSwitcherViewModel.ReusableAPISupplierGroup, String?) -> Void
    let onOpenSuppliers: () -> Void
    let onClose: () -> Void

    @State private var modelOverrides: [String: String] = [:]
    @State private var manualEditingGroups: Set<String> = []

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(L10n.format("为 %@ 添加供应商模型", clientDisplayTitle))
                        .font(.system(size: 16, weight: .semibold))
                    Text(L10n.tr("选择「供应商」库中已配置的 Key 并从下拉列表选择模型。"))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(20)

            Divider()

            ScrollView {
                if groups.isEmpty {
                    FeatureEmptyState(
                        title: L10n.tr("「供应商」库中暂无第三方 API Key"),
                        subtitle: L10n.tr("请前往左侧「供应商 → 自定义 API / DeepSeek」先添加供应商，再回到此处选用模型。"),
                        icon: "tray"
                    )
                    .padding(32)
                } else {
                    VStack(spacing: 10) {
                        ForEach(groups) { group in
                            supplierRow(group)
                        }
                    }
                    .padding(20)
                }
            }

            Divider()
            HStack {
                Button(L10n.tr("前往「供应商」添加新 Key →"), action: onOpenSuppliers)
                    .buttonStyle(.borderless)
                    .foregroundStyle(SettingsPalette.accent)
                Spacer()
                Button(L10n.tr("关闭"), action: onClose)
                    .keyboardShortcut(.cancelAction)
            }
            .padding(14)
        }
        .background(SettingsBackdrop())
        .frame(width: 660, height: 460)
        .task {
            for group in groups {
                if let rep = group.representative {
                    await usageViewModel.loadQuickModels(for: rep)
                }
            }
        }
    }

    private func availableModels(for group: AIModelSwitcherViewModel.ReusableAPISupplierGroup, defaultModel: String) -> [String] {
        var list: [String] = []
        if let rep = group.representative, let loaded = usageViewModel.quickModels[rep.id] {
            list.append(contentsOf: loaded)
        }
        if group.presetID == "deepseek" || group.host.lowercased().contains("deepseek") {
            for fallback in ["deepseek-flash", "deepseek-v4-pro"] where !list.contains(fallback) {
                list.append(fallback)
            }
        }
        if !defaultModel.isEmpty && !list.contains(defaultModel) {
            list.insert(defaultModel, at: 0)
        }
        return list
    }

    private func supplierRow(_ group: AIModelSwitcherViewModel.ReusableAPISupplierGroup) -> some View {
        let defaultModel = group.representative?.model ?? "deepseek-flash"
        let models = availableModels(for: group, defaultModel: defaultModel)
        let selectedModel = modelOverrides[group.id] ?? models.first ?? defaultModel
        let isLoading = group.representative.map { usageViewModel.loadingModelProfileIDs.contains($0.id) } ?? false
        let isManual = manualEditingGroups.contains(group.id)
        let modelBinding = Binding<String>(
            get: { modelOverrides[group.id] ?? selectedModel },
            set: { modelOverrides[group.id] = $0 }
        )
        let snap = group.representative.flatMap { usageViewModel.snapshots[$0.id] }
        let dsBalance = group.deepSeekAccount?.status?.balanceInfos.first
        let balanceText = snap?.balance ?? dsBalance.map { "\($0.formatted($0.totalBalance)) \($0.currency)" } ?? L10n.tr("余额待刷新")
        let brand = AIVendorBrand.from(
            presetID: group.presetID,
            title: group.title,
            baseURL: group.host,
            model: defaultModel
        )

        return SettingsCard {
            HStack(spacing: 12) {
                AIVendorBadgeView(brand: brand, size: 36)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(group.title)
                            .font(.system(size: 14, weight: .semibold))
                        Text(balanceText)
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(SettingsPalette.teal)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(SettingsPalette.teal.opacity(0.1), in: Capsule())
                    }
                    Text(group.host)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                Spacer()

                if isLoading {
                    ProgressView().controlSize(.small)
                }

                if isManual {
                    HStack(spacing: 4) {
                        TextField(L10n.tr("模型 ID"), text: modelBinding)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12, design: .monospaced))
                            .frame(width: 155)
                        Button {
                            manualEditingGroups.remove(group.id)
                        } label: {
                            Image(systemName: "chevron.down.circle")
                                .font(.system(size: 13))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .help(L10n.tr("切换回下拉列表"))
                    }
                } else {
                    Menu {
                        ForEach(models, id: \.self) { m in
                            Button {
                                modelOverrides[group.id] = m
                            } label: {
                                if m == selectedModel {
                                    Label(m, systemImage: "checkmark")
                                } else {
                                    Text(m)
                                }
                            }
                        }
                        Divider()
                        Button(L10n.tr("手动输入模型 ID…")) {
                            modelOverrides[group.id] = selectedModel
                            manualEditingGroups.insert(group.id)
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Text(selectedModel)
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer(minLength: 4)
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 10)
                        .frame(width: 180, height: 30)
                        .background(SettingsPalette.surface, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .strokeBorder(SettingsPalette.border, lineWidth: 1)
                        )
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                }

                Button(L10n.tr("添加")) {
                    onSelectSupplier(group, selectedModel)
                }
                .buttonStyle(SettingsActionStyle(prominent: true))
                .fixedSize(horizontal: true, vertical: false)
            }
            .padding(14)
        }
    }
}

struct AIProviderEditorView: View {
    let allowsSwitch: Bool
    let isCloning: Bool
    let showsMultiClientSelection: Bool
    let client: AIClient
    let profile: AIProviderProfile?
    let onSave: (AIProviderProfile, String?) async throws -> Void
    let onSaveAndSwitch: (AIProviderProfile, String?) async throws -> Void
    let onSaveMultiClient: ((AIProviderProfile, String?, Set<AIClient>) async throws -> Void)?
    let onCancel: () -> Void

    @State private var targetClients: Set<AIClient>
    @State private var showOfficialLogin = false
    @State private var officialAccountID: UUID?
    @State private var claudeCredential: ClaudeAccountCredential?
    @StateObject private var accounts = CodexAccountViewModel.shared
    @State private var kind: AIProviderKind
    @State private var title: String
    @State private var note: String
    @State private var websiteURL: String
    @State private var baseURL: String
    @State private var model: String
    @State private var quotaAPI: AIQuotaAPI
    @State private var apiFormat: AIUpstreamAPIFormat
    @State private var selectedPresetID: String
    @State private var automaticQuota: Bool
    @State private var quotaURL: String
    private var selectedPreset: AIProviderPreset? { AIProviderPreset.find(selectedPresetID) }
    private var isFullURL: Bool { AIEndpointResolver.isComplete(baseURL) || (profile?.isFullURL == true && profile?.baseURL == baseURL) }
    @State private var customUserAgent: String
    @State private var requestHeadersJSON: String
    @State private var requestBodyJSON: String
    @State private var promptCacheKey: String
    @State private var promptCacheRouting: AIPromptCacheRouting
    @State private var impersonateClaudeCode: Bool
    @State private var maxOutputTokens: String
    @State private var endpointAutoSelect: Bool
    @State private var customEndpointsText: String
    @State private var endpointTestMessage: String?
    @State private var isTestingEndpoint = false
    @State private var discoveredModels: [String] = []
    @State private var isFetchingModels = false
    @State private var modelRequestID = UUID()
    @State private var isSaving = false
    @State private var apiKey: String
    @State private var isAPIKeyVisible = false
    @State private var isAdvancedExpanded = false
    @State private var isProxyAdvancedExpanded = false
    @State private var keyField: ClaudeAPIKeyField
    @State private var haikuModel: String
    @State private var haikuModelName: String
    @State private var sonnetModel: String
    @State private var sonnetModelName: String
    @State private var opusModel: String
    @State private var opusModelName: String
    @State private var fableModel: String
    @State private var fableModelName: String
    @State private var subagentModel: String
    @State private var bulkClaudeModel: String
    @State private var errorMessage: String?

    init(
        client: AIClient,
        profile: AIProviderProfile?,
        savedAPIKey: String?,
        allowsSwitch: Bool = true,
        initialPresetID: String? = nil,
        isCloning: Bool = false,
        showsMultiClientSelection: Bool = false,
        onSave: @escaping (AIProviderProfile, String?) async throws -> Void,
        onSaveAndSwitch: @escaping (AIProviderProfile, String?) async throws -> Void,
        onSaveMultiClient: ((AIProviderProfile, String?, Set<AIClient>) async throws -> Void)? = nil,
        onCancel: @escaping () -> Void
    ) {
        self.client = client
        self.allowsSwitch = allowsSwitch
        self.isCloning = isCloning
        self.showsMultiClientSelection = showsMultiClientSelection
        self.profile = profile
        self.onSave = onSave
        self.onSaveAndSwitch = onSaveAndSwitch
        self.onSaveMultiClient = onSaveMultiClient
        self.onCancel = onCancel
        _targetClients = State(initialValue: [client])
        let resolvedKind: AIProviderKind = profile?.kind ?? (initialPresetID == "official" ? .official : .custom)
        let resolvedPresetID: String = profile.map { value in
            value.kind == .official ? "official" : (value.presetID ?? AIProviderPreset.matching(value)?.id ?? "custom")
        } ?? (initialPresetID ?? "custom")
        let defaultOfficialTitle = profile == nil && initialPresetID == "official"
            ? client.title + L10n.tr(" 官方账号")
            : ""
        _officialAccountID = State(initialValue: profile?.officialAccountID)
        _kind = State(initialValue: resolvedKind)
        _title = State(initialValue: profile?.title ?? defaultOfficialTitle)
        _note = State(initialValue: profile?.note ?? "")
        _websiteURL = State(initialValue: profile?.websiteURL ?? "")
        _baseURL = State(initialValue: profile?.baseURL ?? "")
        _model = State(initialValue: profile?.model ?? "")
        _quotaAPI = State(initialValue: profile?.quotaAPI ?? .auto)
        _apiFormat = State(
            initialValue: profile?.apiFormat
                ?? .recommendedValue(for: client, baseURL: profile?.baseURL ?? "")
        )
        _selectedPresetID = State(initialValue: resolvedPresetID)
        _automaticQuota = State(initialValue: profile?.quotaURL == nil)
        _quotaURL = State(initialValue: profile?.quotaURL ?? "")
        _customUserAgent = State(initialValue: profile?.customUserAgent ?? "")
        _requestHeadersJSON = State(initialValue: profile?.requestHeaderOverridesJSON ?? "")
        _requestBodyJSON = State(initialValue: profile?.requestBodyOverridesJSON ?? "")
        _promptCacheKey = State(initialValue: profile?.promptCacheKey ?? "")
        _promptCacheRouting = State(initialValue: profile?.promptCacheRouting ?? .auto)
        _impersonateClaudeCode = State(initialValue: profile?.impersonateClaudeCode ?? false)
        _maxOutputTokens = State(initialValue: profile?.maxOutputTokens.map(String.init) ?? "")
        _endpointAutoSelect = State(initialValue: profile?.endpointAutoSelect ?? false)
        _customEndpointsText = State(initialValue: profile?.customEndpoints?.joined(separator: "\n") ?? "")
        _apiKey = State(initialValue: savedAPIKey ?? "")
        _keyField = State(initialValue: profile?.claudeAPIKeyField ?? .authToken)
        _haikuModel = State(initialValue: profile?.claudeHaikuModel ?? "")
        _haikuModelName = State(initialValue: profile?.claudeHaikuModelName ?? "")
        _sonnetModel = State(initialValue: profile?.claudeSonnetModel ?? "")
        _sonnetModelName = State(initialValue: profile?.claudeSonnetModelName ?? "")
        _opusModel = State(initialValue: profile?.claudeOpusModel ?? "")
        _opusModelName = State(initialValue: profile?.claudeOpusModelName ?? "")
        _fableModel = State(initialValue: profile?.claudeFableModel ?? "")
        _fableModelName = State(initialValue: profile?.claudeFableModelName ?? "")
        _subagentModel = State(initialValue: profile?.claudeSubagentModel ?? "")
        _bulkClaudeModel = State(initialValue: profile?.model ?? "")
    }

    private static let featuredPresetIDs = [
        "deepseek", "openai", "anthropic", "gemini",
        "openrouter", "siliconflow-cn", "zhipu-coding", "custom"
    ]

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(
                        isCloning
                            ? L10n.tr("克隆供应商")
                            : (profile == nil ? L10n.tr("新增 API 供应商") : L10n.tr("编辑供应商"))
                    )
                    .font(.system(size: 17, weight: .semibold))
                    Text(L10n.tr("配置完成后保存至「供应商」库，稍后可在 Agent 客户端中直接选用"))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 16)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if kind == .custom {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text(L10n.tr("选择服务商"))
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Menu {
                                    ForEach(AIProviderPreset.all) { preset in
                                        Button(preset.title) { selectedPresetID = preset.id }
                                    }
                                    Divider()
                                    Button(L10n.tr("自定义 URL")) { selectedPresetID = "custom" }
                                } label: {
                                    Text(L10n.tr("更多服务商 ▾"))
                                        .font(.system(size: 11.5, weight: .medium))
                                        .foregroundStyle(SettingsPalette.accent)
                                }
                                .menuStyle(.borderlessButton)
                                .fixedSize()
                            }

                            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                                ForEach(Self.featuredPresetIDs, id: \.self) { pid in
                                    presetTileButton(presetID: pid)
                                }
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: 12) {
                        HStack(alignment: .top, spacing: 12) {
                            compactField(label: L10n.tr("供应商名称")) {
                                TextField(L10n.tr("例如：DeepSeek / 主力中转"), text: $title)
                            }
                            compactField(
                                label: L10n.tr("默认模型"),
                                trailingAction: {
                                    Button(isFetchingModels ? L10n.tr("拉取中…") : L10n.tr("拉取目录")) { fetchModels() }
                                        .font(.system(size: 11, weight: .medium))
                                        .buttonStyle(.borderless)
                                        .foregroundStyle(SettingsPalette.accent)
                                        .disabled(isFetchingModels || baseURL.isEmpty)
                                }
                            ) {
                                if discoveredModels.isEmpty {
                                    TextField(L10n.tr("例如：deepseek-flash"), text: $model)
                                } else {
                                    AIModelComboBox(text: $model, models: discoveredModels).frame(minHeight: 24)
                                }
                            }
                        }

                        if kind == .official {
                            compactField(label: L10n.tr("官方账号")) {
                                HStack(spacing: 10) {
                                    if client == .codex {
                                        SettingsDropdownPicker(
                                            selection: $officialAccountID,
                                            options: [SettingsPickerOption(nil as UUID?, L10n.tr("使用当前账号"))]
                                                + accounts.profiles.map { SettingsPickerOption(Optional($0.id), $0.title) },
                                            width: 240
                                        )
                                    } else {
                                        Text(claudeCredential != nil || profile?.officialAccountID != nil ? L10n.tr("已保存 Claude 授权") : L10n.tr("尚未连接账号"))
                                            .font(.system(size: 12))
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Button(L10n.tr("登录官方账号…")) { showOfficialLogin = true }
                                }
                            }
                        } else {
                            compactField(label: "API Key") {
                                HStack(spacing: 6) {
                                    Group {
                                        if isAPIKeyVisible {
                                            TextField(L10n.tr("粘贴或输入 API Key"), text: $apiKey)
                                        } else {
                                            SecureField(L10n.tr("粘贴或输入 API Key"), text: $apiKey)
                                        }
                                    }
                                    Button {
                                        NSPasteboard.general.clearContents()
                                        NSPasteboard.general.setString(apiKey, forType: .string)
                                    } label: { Image(systemName: "doc.on.doc") }
                                    .buttonStyle(.borderless).help(L10n.tr("复制")).disabled(apiKey.isEmpty)
                                    Button {
                                        if let value = NSPasteboard.general.string(forType: .string) {
                                            apiKey = value.trimmingCharacters(in: .whitespacesAndNewlines)
                                        }
                                    } label: { Image(systemName: "doc.on.clipboard") }
                                    .buttonStyle(.borderless).help(L10n.tr("粘贴"))
                                    Button {
                                        isAPIKeyVisible.toggle()
                                    } label: { Image(systemName: isAPIKeyVisible ? "eye.slash" : "eye") }
                                    .buttonStyle(.borderless)
                                }
                            }

                            compactField(label: L10n.tr("接口地址（Base URL）")) {
                                HStack(spacing: 8) {
                                    TextField("https://api.example.com/v1", text: $baseURL)
                                        .disabled(selectedPreset != nil)
                                        .foregroundStyle(selectedPreset != nil ? .secondary : .primary)
                                    Button(isTestingEndpoint ? L10n.tr("测试中…") : L10n.tr("测速")) { testEndpoints() }
                                        .disabled(isTestingEndpoint || baseURL.isEmpty)
                                }
                            }
                            if let endpointTestMessage {
                                Text(endpointTestMessage)
                                    .font(.caption)
                                    .foregroundStyle(SettingsPalette.muted)
                            }
                        }
                    }
                    .padding(16)
                    .background(FeaturePalette.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(FeaturePalette.border, lineWidth: 1))

                    if kind == .custom {
                        GroupBox {
                            DisclosureGroup(isExpanded: $isProxyAdvancedExpanded) {
                                VStack(alignment: .leading, spacing: 10) {
                                    Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 10) {
                                        editorRow(L10n.tr("备注")) {
                                            TextField(L10n.tr("可选，例如：个人额度 / 公司账号"), text: $note)
                                        }
                                        editorRow(L10n.tr("官网链接")) {
                                            TextField("https://provider.example", text: $websiteURL)
                                        }
                                        editorRow(L10n.tr("上游格式")) {
                                            apiFormatPicker
                                        }
                                        if selectedPreset == nil {
                                            editorRow(L10n.tr("额度查询")) {
                                                Toggle(L10n.tr("自动识别额度接口"), isOn: $automaticQuota)
                                            }
                                            if !automaticQuota {
                                                editorRow(L10n.tr("额度地址")) {
                                                    TextField("https://provider.example/v1/usage", text: $quotaURL)
                                                }
                                                editorRow(L10n.tr("响应格式")) {
                                                    SettingsDropdownPicker(
                                                        selection: $quotaAPI,
                                                        options: AIQuotaAPI.allCases.filter { $0 != .none }.map { SettingsPickerOption($0, $0.title) },
                                                        width: 220
                                                    )
                                                }
                                            }
                                            editorRow("User-Agent") {
                                                TextField(L10n.tr("留空使用默认值"), text: $customUserAgent)
                                            }
                                            editorRow(L10n.tr("备用端点")) {
                                                TextEditor(text: $customEndpointsText)
                                                    .font(.system(.body, design: .monospaced))
                                                    .frame(height: 52)
                                                    .overlay(RoundedRectangle(cornerRadius: 5).stroke(OneBoardColors.border))
                                            }
                                            editorRow(L10n.tr("请求头覆盖")) {
                                                TextEditor(text: $requestHeadersJSON)
                                                    .font(.system(.body, design: .monospaced))
                                                    .frame(height: 60)
                                                    .overlay(RoundedRectangle(cornerRadius: 5).stroke(OneBoardColors.border))
                                            }
                                            editorRow(L10n.tr("请求体覆盖")) {
                                                TextEditor(text: $requestBodyJSON)
                                                    .font(.system(.body, design: .monospaced))
                                                    .frame(height: 60)
                                                    .overlay(RoundedRectangle(cornerRadius: 5).stroke(OneBoardColors.border))
                                            }
                                        }
                                    }
                                }
                                .padding(.top, 10)
                            } label: {
                                Text(L10n.tr("高级兼容选项（备注 · 协议 · 手动额度 · 覆盖）"))
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }

                    if client == .claude {
                        claudeModelSettings
                    }

                    if let errorMessage {
                        Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundColor(.red)
                    }
                }
                .padding(20)
            }

            Divider()
            HStack {
                Spacer()
                Button(L10n.tr("取消"), action: onCancel)
                    .disabled(isSaving)
                Button(L10n.tr("保存")) { save(activate: false) }
                    .buttonStyle(SettingsActionStyle(prominent: !allowsSwitch))
                    .disabled(isSaving)
                if allowsSwitch {
                    Button(L10n.tr("保存并切换")) { save(activate: true) }
                        .buttonStyle(SettingsActionStyle(prominent: true))
                        .keyboardShortcut(.defaultAction)
                        .disabled(isSaving)
                }
            }
            .padding(16)
        }
        .background(SettingsBackdrop())
        .groupBoxStyle(SettingsEditorGroupStyle())
        .buttonStyle(SettingsActionStyle())
        .textFieldStyle(.roundedBorder)
        .tint(SettingsPalette.accent)
        .frame(width: 640)
        .frame(minHeight: 500, idealHeight: 580, maxHeight: 740)
        .onAppear {
            accounts.refreshState()
            if kind == .official { loadOfficialModels() }
            if profile == nil && selectedPreset != nil && baseURL.isEmpty {
                applyPreset()
            }
        }
        .task(id: baseURL + apiKey + apiFormat.rawValue + kind.rawValue) {
            guard kind == .custom, !baseURL.isEmpty, !apiKey.isEmpty else { return }
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            fetchModels()
        }
        .sheet(isPresented: $showOfficialLogin) {
            if client == .codex {
                CodexOAuthAccountView(viewModel: accounts, onClose: { showOfficialLogin = false }, onAuthorized: { id in
                    officialAccountID = id
                    title = accounts.profiles.first { $0.id == id }?.title ?? title
                    loadOfficialModels()
                })
            } else {
                ClaudeOAuthAccountView(onSave: { credential in
                    claudeCredential = credential
                    showOfficialLogin = false
                    if model.isEmpty { model = "sonnet" }
                }, onCancel: { showOfficialLogin = false })
            }
        }
        .onChange(of: selectedPresetID) { _, _ in applyPreset() }
        .onChange(of: apiFormat) { _, _ in invalidateModels() }
        .onChange(of: keyField) { _, _ in invalidateModels() }
        .onChange(of: customUserAgent) { _, _ in invalidateModels() }
        .onChange(of: requestHeadersJSON) { _, _ in invalidateModels() }
        .onChange(of: kind) { _, _ in invalidateModels() }
        .onChange(of: apiKey) { _, _ in invalidateModels() }
        .onChange(of: isFullURL) { _, _ in invalidateModels() }
        .onChange(of: baseURL) { _, newValue in
            invalidateModels()
            guard profile?.apiFormat == nil,
                  apiFormat == .defaultValue(for: client) else { return }
            apiFormat = .recommendedValue(for: client, baseURL: newValue)
        }
    }

    @ViewBuilder
    private func compactField<Trailing: View, Content: View>(
        label: String,
        @ViewBuilder trailingAction: () -> Trailing = { EmptyView() },
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(label)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                trailingAction()
            }
            content()
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func presetTileButton(presetID: String) -> some View {
        let isSelected = selectedPresetID == presetID
        let preset = AIProviderPreset.find(presetID)
        let label: String = {
            switch presetID {
            case "deepseek": return "DeepSeek"
            case "openai": return "OpenAI API"
            case "anthropic": return "Anthropic"
            case "gemini": return "Google Gemini"
            case "openrouter": return "OpenRouter"
            case "siliconflow-cn": return L10n.tr("硅基流动")
            case "zhipu-coding": return L10n.tr("智谱 GLM")
            default: return L10n.tr("自定义 URL")
            }
        }()
        let brand = AIVendorBrand.from(presetID: presetID, title: label, baseURL: preset?.baseURL ?? "")

        return Button {
            selectedPresetID = presetID
        } label: {
            HStack(spacing: 6) {
                AIVendorBrandIcon(brand: brand, size: 13)
                Text(label)
                    .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? SettingsPalette.accent : .primary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                isSelected ? SettingsPalette.accent.opacity(0.10) : FeaturePalette.surface,
                in: RoundedRectangle(cornerRadius: 9, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(isSelected ? SettingsPalette.accent.opacity(0.65) : FeaturePalette.border, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func editorRow<Content: View>(
        _ title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        GridRow {
            Text(title)
                .foregroundColor(SettingsPalette.muted)
                .frame(width: 92, alignment: .leading)
            content()
                .frame(maxWidth: .infinity)
        }
    }

    private var claudeModelSettings: some View {
        GroupBox {
            DisclosureGroup(isExpanded: $isAdvancedExpanded) {
                VStack(alignment: .leading, spacing: 12) {
                    Text(L10n.tr("空槽位自动使用默认模型；Fable 为空时优先使用 Opus。模型 ID 可带 [1M] 后缀。"))
                        .font(.caption).foregroundColor(SettingsPalette.muted)
                    HStack {
                        Text(L10n.tr("模型映射")).font(.body.weight(.medium))
                        Spacer()
                        AIModelComboBox(text: $bulkClaudeModel, models: discoveredModels).frame(width: 220).frame(minHeight: 24)
                        Button(action: applyOneModelToAllRoles) { Label(L10n.tr("一键设置"), systemImage: "wand.and.stars") }
                            .disabled(bulkClaudeModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                        GridRow { Text(L10n.tr("模型角色")); Text(L10n.tr("显示名称")); Text(L10n.tr("实际请求模型")); Text("1M") }
                            .font(.caption.weight(.medium)).foregroundColor(SettingsPalette.muted)
                        modelMappingRow("Sonnet", model: $sonnetModel, name: $sonnetModelName)
                        modelMappingRow("Opus", model: $opusModel, name: $opusModelName)
                        modelMappingRow("Fable", model: $fableModel, name: $fableModelName)
                        modelMappingRow("Haiku", model: $haikuModel, name: $haikuModelName, supportsOneM: false)
                        GridRow { Text(L10n.tr("子代理")); Text(L10n.tr("不显示在 /model 菜单")); modelSelector($subagentModel); Toggle("", isOn: oneMBinding($subagentModel)).labelsHidden() }
                        GridRow { Divider().gridCellColumns(4) }
                        GridRow { Text(L10n.tr("默认兜底")); Text(L10n.tr("未匹配角色时使用")); modelSelector($model); Toggle("", isOn: oneMBinding($model)).labelsHidden() }
                    }
                }.padding(.top, 10)
            } label: { Text(L10n.tr("高级选项")).font(.body.weight(.medium)) }
        } label: { Label(L10n.tr("Claude Code 模型槽位"), systemImage: "slider.horizontal.3") }
    }

    @ViewBuilder
    private func modelMappingRow(
        _ title: String,
        model: Binding<String>,
        name: Binding<String>,
        supportsOneM: Bool = true
    ) -> some View {
        GridRow {
            Text(title)
                .foregroundColor(SettingsPalette.muted)
                .frame(width: 92, alignment: .leading)
            TextField(L10n.tr("显示名（可选）"), text: name)
                .frame(minWidth: 150)
            modelSelector(model)
            if supportsOneM {
                Toggle("", isOn: oneMBinding(model))
                    .labelsHidden()
            } else {
                Text("—")
                    .foregroundColor(SettingsPalette.muted)
            }
        }
    }

    private func modelSelector(_ value: Binding<String>) -> some View {
        AIModelComboBox(text: modelBaseBinding(value), models: discoveredModels)
            .frame(minWidth: 180, minHeight: 24)
            .accessibilityLabel(L10n.tr("实际请求模型"))
    }

    private func invalidateModels() {
        modelRequestID = UUID()
        discoveredModels = []
        isFetchingModels = false
        endpointTestMessage = nil
        if kind == .official { loadOfficialModels() }
    }

    private func applyOneModelToAllRoles() {
        let value = bulkClaudeModel.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        let base = Self.stripOneMMarker(value)
        model = value
        sonnetModel = value
        sonnetModelName = base
        opusModel = value
        opusModelName = base
        fableModel = value
        fableModelName = base
        haikuModel = base
        haikuModelName = base
        subagentModel = value
    }

    private func modelBaseBinding(_ value: Binding<String>) -> Binding<String> {
        Binding(
            get: { Self.stripOneMMarker(value.wrappedValue) },
            set: { newValue in
                let usesOneM = Self.hasOneMMarker(value.wrappedValue)
                value.wrappedValue = usesOneM && !newValue.isEmpty ? "\(newValue)[1M]" : newValue
            }
        )
    }

    private func oneMBinding(_ value: Binding<String>) -> Binding<Bool> {
        Binding(
            get: { Self.hasOneMMarker(value.wrappedValue) },
            set: { enabled in
                let base = Self.stripOneMMarker(value.wrappedValue)
                value.wrappedValue = enabled && !base.isEmpty ? "\(base)[1M]" : base
            }
        )
    }

    private static func hasOneMMarker(_ value: String) -> Bool {
        value.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("[1M]")
    }

    private static func stripOneMMarker(_ value: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasSuffix("[1M]") else { return trimmed }
        return String(trimmed.dropLast(4)).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func save(activate: Bool) {
        isSaving = true
        Task {
            defer { isSaving = false }
            do {
                if kind == .custom && selectedPreset == nil && !automaticQuota && quotaURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    throw AIModelSwitchError.invalidProfile(L10n.tr("请填写额度地址，或勾选自动识别"))
                }
                let now = Date()
                var value = AIProviderProfile(
                    id: isCloning ? UUID() : (profile?.id ?? UUID()),
                    client: client,
                    kind: kind,
                    title: title,
                    note: note,
                    websiteURL: websiteURL,
                    baseURL: baseURL,
                    model: model,
                    quotaAPI: selectedPreset?.quota ?? (automaticQuota ? .auto : quotaAPI),
                    quotaURL: selectedPreset == nil && !automaticQuota ? quotaURL : nil,
                    presetID: selectedPreset?.id,
                    apiFormat: apiFormat,
                    isFullURL: isFullURL,
                    customUserAgent: customUserAgent,
                    requestHeaderOverridesJSON: requestHeadersJSON,
                    requestBodyOverridesJSON: requestBodyJSON,
                    promptCacheKey: promptCacheKey,
                    promptCacheRouting: promptCacheRouting,
                    impersonateClaudeCode: impersonateClaudeCode,
                    maxOutputTokens: Int(maxOutputTokens),
                    endpointAutoSelect: endpointAutoSelect,
                    customEndpoints: customEndpointsText.components(separatedBy: .newlines),
                    runtimeSettingsJSON: selectedPreset == nil ? profile?.runtimeSettingsJSON : nil,
                    runtimeMetadataJSON: selectedPreset == nil ? profile?.runtimeMetadataJSON : nil,
                    claudeAPIKeyField: keyField,
                    claudeHaikuModel: haikuModel,
                    claudeHaikuModelName: haikuModelName,
                    claudeSonnetModel: sonnetModel,
                    claudeSonnetModelName: sonnetModelName,
                    claudeOpusModel: opusModel,
                    claudeOpusModelName: opusModelName,
                    claudeFableModel: fableModel,
                    claudeFableModelName: fableModelName,
                    claudeSubagentModel: subagentModel,
                    sourceIdentifier: profile?.sourceIdentifier,
                    createdAt: profile?.createdAt ?? now,
                    updatedAt: now
                )
                value.officialAccountID = kind == .official ? officialAccountID : nil
                if kind == .official, client == .claude, let credential = claudeCredential {
                    value.officialAccountID = value.id
                    value = try value.validated()
                    try ClaudeAccountCredentialStore().save(credential, id: value.id)
                }
                if kind == .custom,
                   showsMultiClientSelection,
                   let onSaveMultiClient,
                   targetClients.count > 1 || !targetClients.contains(client) {
                    try await onSaveMultiClient(value, apiKey.isEmpty ? nil : apiKey, targetClients)
                } else if activate {
                    try await onSaveAndSwitch(value, apiKey.isEmpty ? nil : apiKey)
                } else {
                    try await onSave(value, apiKey.isEmpty ? nil : apiKey)
                }
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private var availableAPIFormats: [AIUpstreamAPIFormat] {
        switch client {
        case .claude: return [.anthropic, .openAIChat, .openAIResponses, .geminiNative]
        case .antigravity: return [.geminiNative, .openAIChat]
        case .codex: return [.openAIResponses, .openAIChat, .anthropic]
        case .workbuddy: return [.openAIChat, .openAIResponses, .anthropic]
        }
    }

    private var apiFormatPicker: some View {
        SettingsDropdownPicker(
            selection: $apiFormat,
            options: availableAPIFormats.map { SettingsPickerOption($0, $0.title) },
            width: 220
        )
    }

    private var promptCacheRoutingPicker: some View {
        SettingsDropdownPicker(
            selection: $promptCacheRouting,
            options: AIPromptCacheRouting.allCases.map { SettingsPickerOption($0, $0.title) },
            width: 220
        )
    }

    private func testEndpoints() {
        isTestingEndpoint = true
        endpointTestMessage = nil
        let candidates = ([baseURL] + customEndpointsText.components(separatedBy: .newlines))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        Task {
            var measurements: [(String, Int)] = []
            for candidate in candidates {
                guard let url = URL(string: candidate) else { continue }
                var request = URLRequest(url: url)
                request.timeoutInterval = 8
                request.httpMethod = "GET"
                if !apiKey.isEmpty {
                    request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
                    request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
                }
                if !customUserAgent.isEmpty { request.setValue(customUserAgent, forHTTPHeaderField: "User-Agent") }
                let started = Date()
                do {
                    let (_, response) = try await URLSession.shared.data(for: request)
                    guard response is HTTPURLResponse else { continue }
                    measurements.append((candidate, Int(Date().timeIntervalSince(started) * 1_000)))
                } catch { continue }
            }
            await MainActor.run {
                isTestingEndpoint = false
                guard let fastest = measurements.min(by: { $0.1 < $1.1 }) else {
                    endpointTestMessage = L10n.tr("所有端点均不可达")
                    return
                }
                endpointTestMessage = L10n.format("最快：%@ · %@ ms", String(describing: fastest.0), String(describing: fastest.1))
                if endpointAutoSelect { baseURL = fastest.0 }
            }
        }
    }

    private func fetchModels() {
        guard let url = modelCatalogURL else {
            endpointTestMessage = L10n.tr("请求地址无效")
            return
        }
        isFetchingModels = true
        discoveredModels = []
        let requestID = UUID()
        modelRequestID = requestID
        endpointTestMessage = nil
        let requestKey = apiKey
        let requestFormat = apiFormat
        let requestKeyField = keyField
        let userAgent = customUserAgent
        let headers = requestHeadersJSON
        Task {
            do {
                let models = try await AIModelCatalogService().fetch(url: url, format: requestFormat, keyField: requestKeyField,
                    key: requestKey, userAgent: userAgent, headersJSON: headers)
                await MainActor.run {
                    guard modelRequestID == requestID else { return }
                    discoveredModels = models
                    endpointTestMessage = models.isEmpty ? L10n.tr("未识别到模型 ID") : "已获取 \(models.count) 个模型"
                    isFetchingModels = false
                }
            } catch {
                await MainActor.run {
                    guard modelRequestID == requestID else { return }
                    endpointTestMessage = L10n.format("获取模型失败：%@", String(describing: error.localizedDescription))
                    isFetchingModels = false
                }
            }
        }
    }

    private var modelCatalogURL: URL? {
        AIEndpointResolver.catalogURL(baseURL: baseURL, format: apiFormat)
    }

    static func modelCatalogURL(baseURL: String, isFullURL: Bool = false) -> URL? {
        AIEndpointResolver.catalogURL(baseURL: baseURL)
    }

    private var presetQuotaURL: String? {
        guard let preset = selectedPreset, preset.quota != .none else { return nil }
        return try? AIProviderUsageService.endpoint(AIProviderProfile(client: client, title: title, baseURL: baseURL, model: model, quotaAPI: preset.quota)).0.absoluteString
    }

    private func applyPreset() {
        invalidateModels()
        errorMessage = nil
        if selectedPresetID == "custom" { kind = .custom; return }
        kind = selectedPresetID == "official" ? .official : .custom
        apiKey = ""
        model = ""
        bulkClaudeModel = ""
        haikuModel = ""; sonnetModel = ""; opusModel = ""; fableModel = ""; subagentModel = ""
        haikuModelName = ""; sonnetModelName = ""; opusModelName = ""; fableModelName = ""
        quotaURL = ""; automaticQuota = true
        customUserAgent = ""; requestHeadersJSON = ""; requestBodyJSON = ""
        promptCacheKey = ""; promptCacheRouting = .auto; impersonateClaudeCode = false
        maxOutputTokens = ""; endpointAutoSelect = false; customEndpointsText = ""
        if let preset = selectedPreset {
            title = preset.title
            baseURL = preset.address(for: client)
            websiteURL = preset.websiteURL
            apiFormat = preset.apiFormat(for: client)
            quotaAPI = preset.quota
            keyField = apiFormat == .anthropic && preset.id == "anthropic" ? .apiKey : .authToken
        } else {
            title = client.title + L10n.tr(" 官方账号")
            baseURL = ""; websiteURL = ""
            apiFormat = .defaultValue(for: client)
            loadOfficialModels()
            showOfficialLogin = true
        }
    }

    private func loadOfficialModels() {
        discoveredModels = client == .codex ? OfficialModelCatalog.codexModels() : ["sonnet", "opus", "haiku"]
    }

    static func parseModelIDs(_ data: Data) -> [String] {
        guard let root = try? JSONSerialization.jsonObject(with: data) else { return [] }
        let entries: [Any]
        if let object = root as? [String: Any] {
            entries = (object["data"] as? [Any]) ?? (object["models"] as? [Any]) ?? []
        } else {
            entries = root as? [Any] ?? []
        }
        return Array(Set(entries.compactMap { entry -> String? in
            if let value = entry as? String { return value }
            guard let object = entry as? [String: Any] else { return nil }
            return (object["id"] as? String) ?? (object["name"] as? String)
        })).sorted()
    }
}

private struct AntigravityOfficialAccountCard: View {
    let account: GeminiAccountProfile
    let isActive: Bool
    let isSwitching: Bool
    let onSwitch: () -> Void
    let onRelogin: () -> Void

    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 只展示该账号自己额度刷新时写入的分桶；不再回退到全局 CLI 快照，
    /// 避免共享钥匙串串号时多个账号共用同一份额度。
    private var buckets: [AntigravityQuotaBucket] {
        account.status?.antigravityBuckets ?? []
    }

    var body: some View {
        let geminiBuckets = buckets.filter { $0.groupName == "Gemini Models" }
        let codexClaudeBuckets = buckets.filter { $0.groupName == "Claude and GPT models" }

        return SettingsCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    AIVendorBadgeView(brand: .antigravity, size: 36)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(account.primaryDisplayTitle)
                                .font(.system(size: 14, weight: .semibold))
                                .lineLimit(1)
                                .help(account.primaryDisplayTitle)
                            if let tier = account.tierBadgeText {
                                Text(tier)
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(SettingsPalette.accent)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(SettingsPalette.accent.opacity(0.1), in: Capsule())
                            }
                            Spacer(minLength: 4)
                            if isActive {
                                Text(L10n.tr("使用中"))
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(SettingsPalette.teal)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 4)
                                    .background(SettingsPalette.teal.opacity(0.12), in: Capsule())
                            } else {
                                Text(L10n.tr("切换账号"))
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(SettingsPalette.accent)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 4)
                                    .background(SettingsPalette.accent.opacity(0.10), in: Capsule())
                            }
                            if account.agyHomePath != nil {
                                Button {
                                    onRelogin()
                                } label: {
                                    Image(systemName: "arrow.clockwise")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(SettingsPalette.muted)
                                        .frame(width: 24, height: 24)
                                        .background(Color.primary.opacity(0.05), in: Circle())
                                }
                                .buttonStyle(.plain)
                                .disabled(isSwitching)
                                .help(L10n.tr("重新登录此账号"))
                            }
                        }
                        if !account.email.isEmpty,
                           account.email.caseInsensitiveCompare(account.primaryDisplayTitle) != .orderedSame {
                            Text(account.email)
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                }

                if !geminiBuckets.isEmpty || !codexClaudeBuckets.isEmpty {
                    quotaSection(
                        title: L10n.tr("Gemini 模型（5 小时 / 7 天）"),
                        symbol: "sparkles",
                        buckets: geminiBuckets,
                        tint: SettingsPalette.accent
                    )
                    quotaSection(
                        title: L10n.tr("Codex / Claude 模型（5 小时 / 7 天）"),
                        symbol: "cpu",
                        buckets: codexClaudeBuckets,
                        tint: Color.purple
                    )
                } else if let error = account.statusError, !error.isEmpty {
                    Text(error)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text(L10n.tr("暂无该账号的实时额度，请刷新"))
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(16)
        }
        .overlay(
            RoundedRectangle(cornerRadius: InterfaceMetrics.cardRadius)
                .strokeBorder(
                    isActive ? SettingsPalette.teal.opacity(0.55)
                        : (hovered ? SettingsPalette.accent.opacity(0.35) : .clear),
                    lineWidth: isActive ? 1.3 : 1
                )
        )
        .contentShape(Rectangle())
        .onTapGesture {
            guard !isActive, !isSwitching else { return }
            onSwitch()
        }
        .onHover { hovered = $0 }
        .animation(reduceMotion ? nil : InterfaceMotion.feedback, value: hovered)
    }

    private func quotaSection(
        title: String,
        symbol: String,
        buckets: [AntigravityQuotaBucket],
        tint: Color = SettingsPalette.accent
    ) -> some View {
        Group {
            if !buckets.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 5) {
                        Image(systemName: symbol)
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(tint)
                        Text(title)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(tint)
                    }
                    HStack(spacing: 12) {
                        ForEach(buckets) { bucket in
                            let label = bucket.window.lowercased() == "5h" ? L10n.tr("5 小时") : L10n.tr("7 天")
                            AIUnifiedQuotaBarRow(
                                label: label,
                                percent: bucket.remainingPercent,
                                resetAt: bucket.resetAt,
                                isDisabled: bucket.isDisabled,
                                tint: bucket.isDisabled || bucket.remainingPercent == 0 ? .secondary : tint
                            )
                        }
                    }
                }
                .padding(10)
                .background(tint.opacity(0.045), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(tint.opacity(0.12)))
            }
        }
    }
}
