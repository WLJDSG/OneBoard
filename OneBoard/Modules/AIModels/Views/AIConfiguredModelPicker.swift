import SwiftUI

struct BuiltInEngineOption: Identifiable, Equatable {
    let id: String
    let title: String
    let badgeText: String
}

struct AIConfiguredModelPicker: View {
    @Binding var selection: String
    var showsManageButton = true
    var engineOptions: [BuiltInEngineOption] = []
    var engineMode: Binding<String>? = nil
    var aiEngineModeValue: String = ""

    @ObservedObject var providers = AIModelSwitcherViewModel.shared
    @ObservedObject var accounts = CodexAccountViewModel.shared
    @ObservedObject var geminiAccounts = GeminiAccountViewModel.shared
    @ObservedObject var workBuddyAccounts = WorkBuddyAccountViewModel.shared
    @ObservedObject var deepSeekAccounts = DeepSeekAccountViewModel.shared

    var body: some View {
        AIConfiguredModelPickerContent(
            selection: $selection,
            profiles: providers.configuredToolProfiles,
            supplierGroups: providers.customSupplierGroups,
            accounts: accounts.profiles.filter { $0.accountID != nil },
            geminiAccounts: geminiAccounts.profiles,
            claudeOfficialAccounts: providers.profiles(for: .claude).filter { $0.kind == .official && $0.officialAccountID != nil },
            workBuddyAccounts: workBuddyAccounts.profiles,
            showsManageButton: showsManageButton,
            engineOptions: engineOptions,
            engineMode: engineMode,
            aiEngineModeValue: aiEngineModeValue
        ) {
            UserDefaults.standard.set(AIAccountPlatform.overview.rawValue, forKey: AIAccountPlatform.selectedPlatformKey)
            SettingsWindowManager.shared.show(selectedTab: .aiAccounts)
        }
        .onAppear {
            normalize()
            deepSeekAccounts.refreshState()
            workBuddyAccounts.refreshState()
        }
        .onChange(of: providers.profiles.map(\.id)) { _, _ in normalize() }
        .onChange(of: accounts.profiles.map(\.id)) { _, _ in normalize() }
        .onChange(of: geminiAccounts.profiles.map(\.id)) { _, _ in normalize() }
        .onChange(of: workBuddyAccounts.profiles.map(\.id)) { _, _ in normalize() }
        .onChange(of: deepSeekAccounts.profiles.map(\.id)) { _, _ in normalize() }
    }

    func normalize() {
        guard !selection.isEmpty else { return }
        let normalized = AIConfiguredModelSelection.normalized(selection, available: providers.profiles)
        if normalized != selection { selection = normalized }
    }
}

/// 独立内容视图便于验证无配置与已有配置的真实视觉状态。
struct AIConfiguredModelPickerContent: View {
    @Binding var selection: String
    let profiles: [AIProviderProfile]
    var supplierGroups: [AIModelSwitcherViewModel.ReusableAPISupplierGroup] = []
    var accounts: [CodexAccountProfile] = []
    var geminiAccounts: [GeminiAccountProfile] = []
    var claudeOfficialAccounts: [AIProviderProfile] = []
    var workBuddyAccounts: [WorkBuddyAccountProfile] = []
    var showsManageButton = true
    var engineOptions: [BuiltInEngineOption] = []
    var engineMode: Binding<String>? = nil
    var aiEngineModeValue: String = ""
    let configure: () -> Void

    enum ExpandedSource: Equatable {
        case codex(UUID)
        case gemini(UUID)
        case claudeOfficial(UUID)
        case workbuddy(UUID)
        case supplier(String)
    }

    @State var expanded: ExpandedSource?
    @State var codexModels: [UUID: [CodexTextModel]] = [:]
    @State var workBuddyModels: [UUID: [String]] = [:]
    @State var supplierModels: [String: [String]] = [:]
    @State var failures: [String: String] = [:]
    @State var loadingKey: String?
    @State var retry = 0
    @State var showingChoices = false
    @State var searchText = ""
    @State var expandedBeforeSearch: ExpandedSource?
    @State var searchExpansionActive = false
    @State var cachedOfficialModelIDs: [String] = []
    @Environment(\.accessibilityReduceMotion) var reduceMotion

    var activeEngineOption: BuiltInEngineOption? {
        guard let mode = engineMode?.wrappedValue else { return nil }
        return engineOptions.first { $0.id == mode }
    }

    var effectiveSupplierGroups: [AIModelSwitcherViewModel.ReusableAPISupplierGroup] {
        if !supplierGroups.isEmpty { return supplierGroups }
        // 兼容直接传入 `profiles` 的单测或预览调用方。
        return profiles.filter { $0.kind == .custom }.map { profile in
            let host = URLComponents(string: profile.baseURL)?.host ?? profile.baseURL
            return AIModelSwitcherViewModel.ReusableAPISupplierGroup(
                id: profile.id.uuidString,
                title: profile.title,
                host: host,
                presetID: profile.presetID,
                profilesByClient: [profile.client: profile],
                representative: profile,
                deepSeekAccount: nil
            )
        }
    }

    var hasAnySuppliers: Bool {
        !effectiveSupplierGroups.isEmpty || !accounts.isEmpty || !geminiAccounts.isEmpty || !claudeOfficialAccounts.isEmpty || !workBuddyAccounts.isEmpty
    }

    // MARK: - 搜索过滤

    var searchQuery: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var isSearching: Bool { !searchQuery.isEmpty }

    func matchesSearch(_ values: [String]) -> Bool {
        guard isSearching else { return true }
        return values.contains { $0.localizedCaseInsensitiveContains(searchQuery) }
    }

    var visibleEngineOptions: [BuiltInEngineOption] {
        guard isSearching else { return engineOptions }
        return engineOptions.filter { matchesSearch([$0.title, $0.badgeText]) }
    }

    /// 展开前即可显示的模型：预设 / 缓存目录，异步结果返回后由 available 方法合并。
    func availableSupplierModels(for group: AIModelSwitcherViewModel.ReusableAPISupplierGroup) -> [String] {
        supplierModels[group.id] ?? fallbackModels(for: group)
    }

    func visibleSupplierGroups(
        from groups: [AIModelSwitcherViewModel.ReusableAPISupplierGroup]
    ) -> [AIModelSwitcherViewModel.ReusableAPISupplierGroup] {
        guard isSearching else { return groups }
        return groups.filter { group in
            matchesSearch([group.title, group.host] + availableSupplierModels(for: group))
        }
    }

    /// 官方账号立即可选的缓存目录与当前选中模型，不编造未验证的型号。
    func fallbackCodexModels(accountID: UUID) -> [CodexTextModel] {
        var ids = cachedOfficialModelIDs
        if let target = BuiltInAISelectionTarget(rawValue: selection),
           case let .codex(id, model) = target,
           id == accountID, !ids.contains(model) {
            ids.append(model)
        }
        return ids.map { CodexTextModel(id: $0, title: $0) }
    }

    func availableCodexModels(for account: CodexAccountProfile) -> [CodexTextModel] {
        var result = fallbackCodexModels(accountID: account.id)
        for model in codexModels[account.id] ?? [] where !result.contains(where: { $0.id == model.id }) {
            result.append(model)
        }
        return result
    }

    func visibleAccounts(from accounts: [CodexAccountProfile]) -> [CodexAccountProfile] {
        guard isSearching else { return accounts }
        return accounts.filter { account in
            let names = availableCodexModels(for: account).flatMap { [$0.id, $0.title] }
            return matchesSearch([account.title, account.workspaceKindLabel] + names)
        }
    }

    func displayedSupplierModels(_ models: [String]) -> [String] {
        guard isSearching else { return models }
        let matched = models.filter { $0.localizedCaseInsensitiveContains(searchQuery) }
        return matched.isEmpty ? models : matched
    }

    func displayedCodexModels(_ models: [CodexTextModel]) -> [CodexTextModel] {
        guard isSearching else { return models }
        let matched = models.filter {
            $0.id.localizedCaseInsensitiveContains(searchQuery) || $0.title.localizedCaseInsensitiveContains(searchQuery)
        }
        return matched.isEmpty ? models : matched
    }

    /// 输入关键词时自动展开命中的供应商；清空搜索后恢复用户原先的展开状态。
    func updateSearchExpansion() {
        if searchQuery.isEmpty {
            if searchExpansionActive {
                expanded = expandedBeforeSearch
                expandedBeforeSearch = nil
                searchExpansionActive = false
            }
            return
        }
        if !searchExpansionActive {
            expandedBeforeSearch = expanded
            searchExpansionActive = true
        }
        if let group = visibleSupplierGroups(from: effectiveSupplierGroups).first {
            expanded = .supplier(group.id)
        } else if let account = visibleAccounts(from: accounts).first {
            expanded = .codex(account.id)
        } else {
            expanded = nil
        }
    }

    var selectedSummary: (brand: AIVendorBrand, vendor: String, model: String)? {
        guard let target = BuiltInAISelectionTarget(rawValue: selection) else { return nil }
        switch target {
        case let .codex(accountID, model):
            guard let account = accounts.first(where: { $0.id == accountID }) else { return nil }
            return (.codex, account.title, model)
        case let .gemini(accountID, model):
            guard let account = geminiAccounts.first(where: { $0.id == accountID }) else { return nil }
            return (.gemini, account.primaryDisplayTitle, model)
        case let .claudeOfficial(profileID, model):
            guard let profile = claudeOfficialAccounts.first(where: { $0.id == profileID }) else { return nil }
            return (.claude, profile.title, model)
        case let .workbuddy(accountID, model):
            guard let account = workBuddyAccounts.first(where: { $0.id == accountID }) else { return nil }
            return (.workbuddy, account.displayTitle, model)
        case let .providerModel(profileID, model):
            guard let profile = (profiles + supplierGroups.compactMap(\.representative)).first(where: { $0.id == profileID })
                ?? AIProviderStore.shared.profiles.first(where: { $0.id == profileID }) else { return nil }
            return (AIVendorBrand.from(profile: profile), profile.title, model)
        case let .deepSeekModel(accountID, model):
            guard let ds = (supplierGroups.compactMap(\.deepSeekAccount) + DeepSeekAccountStore.shared.profiles).first(where: { $0.id == accountID }) else { return nil }
            return (.deepseek, ds.title, model)
        case let .legacyProfile(profileID):
            guard let profile = (profiles + supplierGroups.compactMap(\.representative)).first(where: { $0.id == profileID })
                ?? AIProviderStore.shared.profiles.first(where: { $0.id == profileID }) else { return nil }
            return (AIVendorBrand.from(profile: profile), profile.title, profile.model)
        }
    }

    var body: some View {
        HStack(spacing: 10) {
            Button { showingChoices.toggle() } label: {
                HStack(spacing: 8) {
                    if let engineOption = activeEngineOption {
                        engineIcon(for: engineOption.id)
                        Text(engineOption.title)
                            .fontWeight(.medium)
                            .lineLimit(1)
                    } else if let summary = selectedSummary {
                        AIVendorBrandIcon(brand: summary.brand, size: 13)
                        Text(summary.vendor)
                            .fontWeight(.medium)
                            .lineLimit(1)
                        Text(summary.model)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    } else {
                        Image(systemName: "sparkles")
                            .foregroundStyle(SettingsPalette.muted)
                        Text(hasAnySuppliers || !engineOptions.isEmpty ? L10n.tr("请选择 AI 模型") : L10n.tr("请先在「供应商」添加"))
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .font(.system(size: 12))
                .padding(.horizontal, 12)
                .frame(height: 36)
                .background(SettingsPalette.hover, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(SettingsPalette.border))
            }
            .buttonStyle(.plain)
            .disabled(engineOptions.isEmpty && !hasAnySuppliers)
            .accessibilityLabel(L10n.tr("AI 模型"))
            .popover(isPresented: $showingChoices, arrowEdge: .bottom) {
                popoverContent
            }

            if showsManageButton {
                Button(!hasAnySuppliers ? L10n.tr("去配置") : L10n.tr("管理")) { configure() }
                    .buttonStyle(.borderless)
                    .font(.system(size: 11))
                    .fixedSize()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

}
