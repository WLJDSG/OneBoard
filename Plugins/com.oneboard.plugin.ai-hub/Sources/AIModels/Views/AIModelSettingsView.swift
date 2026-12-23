import SwiftUI

private enum AIServiceScope: String, CaseIterable, Identifiable {
    case codex
    case claude
    case antigravity
    case workbuddy

    var id: String { rawValue }

    var title: String {
        switch self {
        case .codex: return "ChatGPT"
        case .claude: return "Claude Code"
        case .antigravity: return "Antigravity"
        case .workbuddy: return "WorkBuddy"
        }
    }

    var brand: AIVendorBrand? {
        switch self {
        case .codex: return .codex
        case .claude: return .claude
        case .antigravity: return .antigravity
        case .workbuddy: return .workbuddy
        }
    }

    var systemImage: String {
        switch self {
        case .codex: return "terminal.fill"
        case .claude: return "bubble.left.and.text.bubble.right.fill"
        case .antigravity: return "sparkles"
        case .workbuddy: return "desktopcomputer"
        }
    }

    var iconColor: Color {
        switch self {
        case .codex: return AIVendorBrand.codex.tintColor
        case .claude: return AIVendorBrand.claude.tintColor
        case .antigravity: return AIVendorBrand.antigravity.tintColor
        case .workbuddy: return AIVendorBrand.workbuddy.tintColor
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
    @State private var isPageVisible = false
    @State private var lastUsageRefreshAt: Date = .distantPast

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
        case .codex:
            return codexAccountViewModel.profiles.count + viewModel.customProfiles(for: .codex).count
        case .claude:
            return viewModel.claudeOfficialProfiles.count + viewModel.customProfiles(for: .claude).count
        case .antigravity:
            return geminiViewModel.profiles.count + viewModel.customProfiles(for: .antigravity).count
        case .workbuddy:
            return workBuddyViewModel.profiles.count + viewModel.customProfiles(for: .workbuddy).count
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

            if selectedScope == .antigravity {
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
            isPageVisible = true
            codexAccountViewModel.refreshState()
            viewModel.pruneOrphanedCodexOfficialProfiles(
                validAccountIDs: Set(codexAccountViewModel.profiles.map(\.id))
            )
            geminiViewModel.refreshState()
            usageViewModel.loadLocal(viewModel.profiles)
            triggerScopeRefresh(force: false)
        }
        .onDisappear {
            isPageVisible = false
        }
        .onChange(of: selectedScope) { _, _ in
            guard isPageVisible else { return }
            triggerScopeRefresh(force: false)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            guard isPageVisible else { return }
            triggerScopeRefresh(force: false)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            guard isPageVisible else { return }
            triggerScopeRefresh(force: false)
        }
        .onChange(of: viewModel.statusMessage) { _, message in
            guard let message, !message.isEmpty else { return }
            showSwitchToast(message)
            viewModel.statusMessage = nil
        }
        .task(id: "\(selectedScope.rawValue)-\(isPageVisible)") {
            guard isPageVisible else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60), tolerance: .seconds(5))
                guard !Task.isCancelled, isPageVisible, NSApp.isActive else { continue }
                triggerScopeRefresh(force: false)
            }
        }
        .task(id: isPageVisible) {
            guard isPageVisible else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5), tolerance: .seconds(1))
                guard !Task.isCancelled, isPageVisible else { continue }
                usageViewModel.loadLocal(viewModel.profiles)
            }
        }
        .sheet(isPresented: antigravityLoginPresented) {
            AntigravityLoginSheet(viewModel: geminiViewModel)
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
            Text(L10n.format("移除「%@」在 %@ 中的模型配置？", String(describing: profile.title), selectedScope.title))
        }
    }

    private func triggerScopeRefresh(force: Bool) {
        switch selectedScope {
        case .antigravity:
            if force {
                Task { await geminiViewModel.refreshAllAccountStatuses(includeInactiveAntigravity: true, skipFreshAntigravity: false) }
            } else {
                Task { await geminiViewModel.syncExternalAntigravityAccount() }
                geminiViewModel.refreshStatusesInBackground()
            }
        case .codex:
            if force {
                Task { await codexAccountViewModel.refreshAllAccountStatuses() }
            } else {
                codexAccountViewModel.refreshStatusesInBackground(skipFreshSeconds: 60)
            }
        case .workbuddy:
            Task {
                await workBuddyViewModel.refreshStatusesIfStale(maxAge: force ? 0 : 300)
            }
        case .claude:
            break
        }
        if force || Date().timeIntervalSince(lastUsageRefreshAt) >= 180 {
            lastUsageRefreshAt = Date()
            Task { await usageViewModel.refresh(viewModel.profiles) }
        }
    }

    private func refreshAllButton(isRefreshing: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if isRefreshing {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11, weight: .medium))
                }
                Text(isRefreshing ? L10n.tr("刷新中…") : L10n.tr("全部刷新"))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
        }
        .buttonStyle(SettingsActionStyle())
        .disabled(isRefreshing)
    }

    /// 账号切换成功由卡片上的“使用中”反馈，不再弹底部提示；失败才提示。
    private func showSwitchResultToast(_ message: String) {
        guard !message.hasPrefix(L10n.tr("已切换")) else { return }
        showSwitchToast(message)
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

        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(L10n.tr("Antigravity 官方账号"))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        if !officialAccounts.isEmpty {
                            let refreshing = geminiViewModel.isRefreshingAll || !geminiViewModel.refreshingAccountIDs.isEmpty
                            refreshAllButton(isRefreshing: refreshing) {
                                triggerScopeRefresh(force: true)
                            }
                        }
                    }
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
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(officialAccounts) { account in
                                AntigravityOfficialAccountCard(
                                    account: account,
                                    isActive: !hasActiveCustom && geminiViewModel.activeAccountID == account.id,
                                    isSwitching: geminiViewModel.isSwitching,
                                    isRefreshing: geminiViewModel.refreshingAccountIDs.contains(account.id),
                                    onSwitch: {
                                        Task {
                                            let message = await geminiViewModel.switchAccount(id: account.id)
                                            showSwitchResultToast(message)
                                        }
                                    },
                                    onRefresh: {
                                        Task {
                                            await geminiViewModel.refreshAccountStatus(id: account.id)
                                        }
                                    },
                                    onRelogin: {
                                        Task {
                                            let ok = await geminiViewModel.reloginAccount(id: account.id)
                                            showSwitchToast(ok ? L10n.tr("已授权") : L10n.tr("重新登录未完成"))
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

    private var antigravityLoginPresented: Binding<Bool> {
        Binding(
            get: { geminiViewModel.isLoggingInAntigravityCLI },
            set: { isPresented in
                if !isPresented, geminiViewModel.isLoggingInAntigravityCLI {
                    geminiViewModel.cancelAntigravityLogin()
                }
            }
        )
    }

    @ViewBuilder
    private var workBuddyClientView: some View {
        let accounts = workBuddyViewModel.profiles
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(L10n.tr("WorkBuddy 账号"))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        if !accounts.isEmpty {
                            refreshAllButton(isRefreshing: !workBuddyViewModel.checkingInIDs.isEmpty) {
                                triggerScopeRefresh(force: true)
                            }
                        }
                    }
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
                                        showSwitchResultToast(message)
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
            HStack {
                Text(L10n.format("%@ 官方账号", selectedScope.title))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if selectedClient == .codex && !codexAccountViewModel.profiles.isEmpty {
                    refreshAllButton(isRefreshing: !codexAccountViewModel.refreshingAccountIDs.isEmpty) {
                        triggerScopeRefresh(force: true)
                    }
                }
            }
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
                let claudeOfficials = viewModel.claudeOfficialProfiles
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
        let customProfiles = viewModel.customProfiles(for: selectedClient)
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
            VStack(spacing: 10) {
                AIVendorBadgeView(brand: selectedScope.brand ?? .generic, size: 40)
                Text(L10n.format("暂未为 %@ 添加第三方模型", selectedScope.title))
                    .font(.system(size: 13.5, weight: .semibold))
            }
            .frame(maxWidth: .infinity)
            .padding(24)
        }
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


