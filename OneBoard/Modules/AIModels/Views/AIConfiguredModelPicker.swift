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

    @ObservedObject private var providers = AIModelSwitcherViewModel.shared
    @ObservedObject private var accounts = CodexAccountViewModel.shared
    @ObservedObject private var geminiAccounts = GeminiAccountViewModel.shared
    @ObservedObject private var workBuddyAccounts = WorkBuddyAccountViewModel.shared
    @ObservedObject private var deepSeekAccounts = DeepSeekAccountViewModel.shared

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

    private func normalize() {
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

    private enum ExpandedSource: Equatable {
        case codex(UUID)
        case gemini(UUID)
        case claudeOfficial(UUID)
        case workbuddy(UUID)
        case supplier(String)
    }

    @State private var expanded: ExpandedSource?
    @State private var codexModels: [UUID: [CodexTextModel]] = [:]
    @State private var workBuddyModels: [UUID: [String]] = [:]
    @State private var supplierModels: [String: [String]] = [:]
    @State private var failures: [String: String] = [:]
    @State private var loadingKey: String?
    @State private var retry = 0
    @State private var showingChoices = false
    @State private var searchText = ""
    @State private var expandedBeforeSearch: ExpandedSource?
    @State private var searchExpansionActive = false
    @State private var cachedOfficialModelIDs: [String] = []
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var activeEngineOption: BuiltInEngineOption? {
        guard let mode = engineMode?.wrappedValue else { return nil }
        return engineOptions.first { $0.id == mode }
    }

    private var effectiveSupplierGroups: [AIModelSwitcherViewModel.ReusableAPISupplierGroup] {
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

    private var hasAnySuppliers: Bool {
        !effectiveSupplierGroups.isEmpty || !accounts.isEmpty || !geminiAccounts.isEmpty || !claudeOfficialAccounts.isEmpty || !workBuddyAccounts.isEmpty
    }

    // MARK: - 搜索过滤

    private var searchQuery: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isSearching: Bool { !searchQuery.isEmpty }

    private func matchesSearch(_ values: [String]) -> Bool {
        guard isSearching else { return true }
        return values.contains { $0.localizedCaseInsensitiveContains(searchQuery) }
    }

    private var visibleEngineOptions: [BuiltInEngineOption] {
        guard isSearching else { return engineOptions }
        return engineOptions.filter { matchesSearch([$0.title, $0.badgeText]) }
    }

    /// 展开前即可显示的模型：预设 / 缓存目录，异步结果返回后由 available 方法合并。
    private func availableSupplierModels(for group: AIModelSwitcherViewModel.ReusableAPISupplierGroup) -> [String] {
        supplierModels[group.id] ?? fallbackModels(for: group)
    }

    private func visibleSupplierGroups(
        from groups: [AIModelSwitcherViewModel.ReusableAPISupplierGroup]
    ) -> [AIModelSwitcherViewModel.ReusableAPISupplierGroup] {
        guard isSearching else { return groups }
        return groups.filter { group in
            matchesSearch([group.title, group.host] + availableSupplierModels(for: group))
        }
    }

    /// 官方账号立即可选的缓存目录与当前选中模型，不编造未验证的型号。
    private func fallbackCodexModels(accountID: UUID) -> [CodexTextModel] {
        var ids = cachedOfficialModelIDs
        if let target = BuiltInAISelectionTarget(rawValue: selection),
           case let .codex(id, model) = target,
           id == accountID, !ids.contains(model) {
            ids.append(model)
        }
        return ids.map { CodexTextModel(id: $0, title: $0) }
    }

    private func availableCodexModels(for account: CodexAccountProfile) -> [CodexTextModel] {
        var result = fallbackCodexModels(accountID: account.id)
        for model in codexModels[account.id] ?? [] where !result.contains(where: { $0.id == model.id }) {
            result.append(model)
        }
        return result
    }

    private func visibleAccounts(from accounts: [CodexAccountProfile]) -> [CodexAccountProfile] {
        guard isSearching else { return accounts }
        return accounts.filter { account in
            let names = availableCodexModels(for: account).flatMap { [$0.id, $0.title] }
            return matchesSearch([account.title, account.workspaceKindLabel] + names)
        }
    }

    private func displayedSupplierModels(_ models: [String]) -> [String] {
        guard isSearching else { return models }
        let matched = models.filter { $0.localizedCaseInsensitiveContains(searchQuery) }
        return matched.isEmpty ? models : matched
    }

    private func displayedCodexModels(_ models: [CodexTextModel]) -> [CodexTextModel] {
        guard isSearching else { return models }
        let matched = models.filter {
            $0.id.localizedCaseInsensitiveContains(searchQuery) || $0.title.localizedCaseInsensitiveContains(searchQuery)
        }
        return matched.isEmpty ? models : matched
    }

    /// 输入关键词时自动展开命中的供应商；清空搜索后恢复用户原先的展开状态。
    private func updateSearchExpansion() {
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

    private var selectedSummary: (brand: AIVendorBrand, vendor: String, model: String)? {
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

    private var popoverContent: some View {
        let groups = effectiveSupplierGroups
        let visibleGroups = visibleSupplierGroups(from: groups)
        let visibleAccountList = visibleAccounts(from: accounts)
        let visibleEngines = visibleEngineOptions
        let taskKey: String = {
            switch expanded {
            case let .codex(id): return "codex::\(id.uuidString)::\(retry)"
            case let .gemini(id): return "gemini::\(id.uuidString)"
            case let .claudeOfficial(id): return "claude::\(id.uuidString)"
            case let .workbuddy(id): return "workbuddy::\(id.uuidString)"
            case let .supplier(id): return "supplier::\(id)::\(retry)"
            case nil: return "none"
            }
        }()

        return VStack(spacing: 0) {
            // 固定 Header：搜索过滤栏
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                TextField(L10n.tr("搜索引擎、供应商或模型…"), text: $searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                if !searchText.isEmpty {
                    Button {
                        searchText = ""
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

            // 独立 ScrollView Body：与 Header、Footer 物理隔离
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    if !visibleEngines.isEmpty {
                        sectionLabel(L10n.tr("基础引擎"))
                        ForEach(visibleEngines) { option in
                            engineOptionRow(option)
                        }
                    }
                    if !visibleGroups.isEmpty {
                        sectionLabel(L10n.tr("第三方 API 供应商"))
                        ForEach(visibleGroups) { group in
                            supplierGroupCard(group)
                        }
                    }
                    if !visibleAccountList.isEmpty {
                        sectionLabel(L10n.tr("OpenAI 官方账号"))
                        ForEach(visibleAccountList) { account in
                            codexAccountCard(account)
                        }
                    }
                    if !visibleGeminiAccounts.isEmpty {
                        sectionLabel(L10n.tr("Google 官方账号"))
                        ForEach(visibleGeminiAccounts) { account in
                            geminiAccountCard(account)
                        }
                    }
                    if !visibleClaudeAccounts.isEmpty {
                        sectionLabel(L10n.tr("Anthropic 官方账号"))
                        ForEach(visibleClaudeAccounts) { profile in
                            claudeOfficialCard(profile)
                        }
                    }
                    if !visibleWorkBuddyAccounts.isEmpty {
                        sectionLabel(L10n.tr("WorkBuddy 官方账号"))
                        ForEach(visibleWorkBuddyAccounts) { account in
                            workBuddyAccountCard(account)
                        }
                    }
                    if visibleEngines.isEmpty && visibleGroups.isEmpty && visibleAccountList.isEmpty && visibleGeminiAccounts.isEmpty && visibleClaudeAccounts.isEmpty && visibleWorkBuddyAccounts.isEmpty {
                        Text(L10n.tr("没有匹配的引擎或模型"))
                            .font(.system(size: 11.5))
                            .foregroundStyle(.tertiary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 18)
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(minHeight: 160, maxHeight: 320)

            Divider().opacity(0.6)

            // 固定 Footer：任何展开状态下都不被滚动裁切
            HStack(spacing: 8) {
                Button {
                    showingChoices = false
                    configure()
                } label: {
                    Text(L10n.tr("前往「供应商」添加或管理 →"))
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(SettingsPalette.accent)
                }
                .buttonStyle(.plain)
                Spacer(minLength: 4)
            }
            .padding(12)
        }
        .frame(width: 350)
        .background(SettingsPalette.surface)
        .onChange(of: searchText) { _, _ in updateSearchExpansion() }
        .task(id: taskKey) {
            await loadExpandedModels()
        }
    }

    private func sectionLabel(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 4)
            .padding(.top, 2)
    }

    @ViewBuilder
    private func engineIcon(for id: String) -> some View {
        switch id {
        case TranslationServiceType.apple.rawValue:
            Image(systemName: "apple.logo")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(.primary)
                .frame(width: 14, height: 14)
        case TranslationServiceType.google.rawValue:
            AIVendorBrandIcon(brand: .gemini, size: 13)
        case TranslationServiceType.deepL.rawValue:
            Image(systemName: "globe")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(SettingsPalette.accent)
                .frame(width: 14, height: 14)
        default:
            Image(systemName: "cpu")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(SettingsPalette.muted)
                .frame(width: 14, height: 14)
        }
    }

    private func engineOptionRow(_ option: BuiltInEngineOption) -> some View {
        let isSelected = activeEngineOption?.id == option.id
        return Button {
            engineMode?.wrappedValue = option.id
            showingChoices = false
        } label: {
            HStack(spacing: 9) {
                Image(systemName: "checkmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(SettingsPalette.accent)
                    .opacity(isSelected ? 1 : 0)
                engineIcon(for: option.id)
                Text(option.title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(isSelected ? SettingsPalette.accent : .primary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if !option.badgeText.isEmpty {
                    Text(option.badgeText)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.primary.opacity(0.05), in: Capsule())
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                isSelected ? SettingsPalette.accent.opacity(0.10) : SettingsPalette.surface,
                in: RoundedRectangle(cornerRadius: 9, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(isSelected ? SettingsPalette.accent.opacity(0.35) : SettingsPalette.border)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func selectModel(_ encoded: String) {
        selection = encoded
        if let engineMode, !aiEngineModeValue.isEmpty {
            engineMode.wrappedValue = aiEngineModeValue
        }
        showingChoices = false
    }

    private func modelSelectionRow(title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: "checkmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(SettingsPalette.accent)
                    .opacity(isSelected ? 1 : 0)
                Text(title)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(isSelected ? SettingsPalette.accent : .primary)
                    .lineLimit(1)
                Spacer(minLength: 4)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isSelected ? SettingsPalette.accent.opacity(0.10) : .clear, in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func loadingModelsRow() -> some View {
        HStack(spacing: 6) {
            ProgressView().controlSize(.small)
            Text(L10n.tr("正在获取可用模型…"))
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
    }

    private func errorRetryBar(_ message: String, onRetry: @escaping () -> Void) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 10))
                .foregroundStyle(OneBoardColors.warning)
            Text(message)
                .font(.system(size: 10.5))
                .foregroundStyle(OneBoardColors.warning)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button(action: onRetry) {
                Text(L10n.tr("重试"))
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(OneBoardColors.warning)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(OneBoardColors.warning.opacity(0.16), in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(OneBoardColors.warning.opacity(0.10), in: RoundedRectangle(cornerRadius: 7))
    }

    private func emptyModelsHint() -> some View {
        Text(L10n.tr("暂无可用模型，可点击重试或前往「供应商」配置"))
            .font(.system(size: 10.5))
            .foregroundStyle(.tertiary)
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
    }

    /// 展开区域的浅灰嵌套容器，与外层供应商卡片形成层次。
    private func nestedModelsContainer<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 2) { content() }
            .padding(6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(SettingsPalette.hover.opacity(0.55), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .padding(.horizontal, 6)
            .padding(.bottom, 6)
    }

    private func supplierGroupCard(_ group: AIModelSwitcherViewModel.ReusableAPISupplierGroup) -> some View {
        let isExpanded = expanded == .supplier(group.id)
        let brand = AIVendorBrand.from(
            presetID: group.presetID,
            title: group.title,
            baseURL: group.host,
            model: group.representative?.model ?? ""
        )
        let keyID = "supplier::\(group.id)"
        let models = availableSupplierModels(for: group)
        let visibleModels = displayedSupplierModels(models)

        return VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
                    expanded = isExpanded ? nil : .supplier(group.id)
                }
            } label: {
                HStack(spacing: 10) {
                    AIVendorBrandIcon(brand: brand, size: 15)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(group.title)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Text(group.host)
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 9)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isExpanded {
                Divider().opacity(0.5)
                nestedModelsContainer {
                    if loadingKey == keyID {
                        loadingModelsRow()
                    }
                    if let failure = failures[keyID] {
                        errorRetryBar(failure) {
                            supplierModels[group.id] = nil
                            failures[keyID] = nil
                            retry += 1
                        }
                    }
                    ForEach(visibleModels, id: \.self) { modelID in
                        let encoded = encodedSelection(for: group, model: modelID)
                        let isSelected = activeEngineOption == nil && selection == encoded
                        modelSelectionRow(title: modelID, isSelected: isSelected) {
                            selectModel(encoded)
                        }
                    }
                    if visibleModels.isEmpty && loadingKey != keyID && failures[keyID] == nil {
                        emptyModelsHint()
                    }
                }
            }
        }
        .background(SettingsPalette.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(SettingsPalette.border)
        )
    }

    private func codexAccountCard(_ account: CodexAccountProfile) -> some View {
        let isExpanded = expanded == .codex(account.id)
        let keyID = "codex::\(account.id.uuidString)"
        let models = availableCodexModels(for: account)
        let visibleModels = displayedCodexModels(models)

        return VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
                    expanded = isExpanded ? nil : .codex(account.id)
                }
            } label: {
                HStack(spacing: 10) {
                    AIVendorBrandIcon(brand: .codex, size: 15)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(account.title)
                                .font(.system(size: 12.5, weight: .semibold))
                                .lineLimit(1)
                            Text(account.workspaceKindLabel)
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                        }
                        if let status = account.status {
                            Text(quotaDescription(status))
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 4)
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 9)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isExpanded {
                Divider().opacity(0.5)
                nestedModelsContainer {
                    if loadingKey == keyID {
                        loadingModelsRow()
                    }
                    if let failure = failures[keyID] {
                        errorRetryBar(failure) {
                            codexModels[account.id] = nil
                            failures[keyID] = nil
                            retry += 1
                        }
                    }
                    ForEach(visibleModels) { model in
                        let encoded = CodexModelSelection(accountID: account.id, model: model.id).rawValue
                        let isSelected = activeEngineOption == nil && selection == encoded
                        modelSelectionRow(title: model.title, isSelected: isSelected) {
                            selectModel(encoded)
                        }
                    }
                    if visibleModels.isEmpty && loadingKey != keyID && failures[keyID] == nil {
                        emptyModelsHint()
                    }
                }
            }
        }
        .background(SettingsPalette.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(SettingsPalette.border)
        )
    }

    private func encodedSelection(for group: AIModelSwitcherViewModel.ReusableAPISupplierGroup, model: String) -> String {
        if let rep = group.representative {
            return BuiltInAISelectionTarget.providerModel(profileID: rep.id, model: model).rawValue
        }
        if let ds = group.deepSeekAccount {
            return BuiltInAISelectionTarget.deepSeekModel(accountID: ds.id, model: model).rawValue
        }
        return ""
    }

    private var visibleGeminiAccounts: [GeminiAccountProfile] {
        guard isSearching else { return geminiAccounts }
        return geminiAccounts.filter { matchesSearch([$0.primaryDisplayTitle, $0.email, "gemini", "claude", "gpt-oss"]) }
    }

    private var visibleClaudeAccounts: [AIProviderProfile] {
        guard isSearching else { return claudeOfficialAccounts }
        return claudeOfficialAccounts.filter { matchesSearch([$0.title, "claude-sonnet-4-5", "claude-3-7-sonnet-latest"]) }
    }

    private var visibleWorkBuddyAccounts: [WorkBuddyAccountProfile] {
        guard isSearching else { return workBuddyAccounts }
        return workBuddyAccounts.filter {
            let models = workBuddyModels[$0.id] ?? ["deepseek-v3", "deepseek-r1", "hunyuan-turbos"]
            return matchesSearch([$0.displayTitle, $0.email ?? ""] + models)
        }
    }

    private func geminiAccountCard(_ account: GeminiAccountProfile) -> some View {
        let isExpanded = expanded == .gemini(account.id)
        let models = [
            "gemini-2.5-pro",
            "gemini-2.5-flash",
            "gemini-2.0-flash",
            "gemini-3-pro-preview",
            "claude-sonnet-4-5",
            "claude-opus-4-1",
            "gpt-oss-120b",
        ]
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.14)) {
                    expanded = isExpanded ? nil : .gemini(account.id)
                }
            } label: {
                HStack(spacing: 9) {
                    AIVendorBrandIcon(brand: .gemini, size: 14)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(account.primaryDisplayTitle)
                            .font(.system(size: 12, weight: .semibold))
                            .lineLimit(1)
                        if let tier = account.tierBadgeText {
                            Text(tier)
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 4)
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isExpanded {
                Divider().opacity(0.45).padding(.horizontal, 10)
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(models, id: \.self) { model in
                        let rawValue = BuiltInAISelectionTarget.gemini(accountID: account.id, model: model).rawValue
                        let isSelected = selection == rawValue && activeEngineOption == nil
                        Button {
                            if let engineMode, !aiEngineModeValue.isEmpty {
                                engineMode.wrappedValue = aiEngineModeValue
                            }
                            selection = rawValue
                            showingChoices = false
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(SettingsPalette.accent)
                                    .opacity(isSelected ? 1 : 0)
                                Text(model)
                                    .font(.system(size: 11.5, design: .monospaced))
                                    .foregroundStyle(isSelected ? SettingsPalette.accent : .primary)
                                Spacer(minLength: 4)
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 6)
                            .background(isSelected ? SettingsPalette.accent.opacity(0.10) : .clear, in: RoundedRectangle(cornerRadius: 7))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(8)
            }
        }
        .background(SettingsPalette.hover.opacity(0.7), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(SettingsPalette.border.opacity(0.7)))
    }

    private func claudeOfficialCard(_ profile: AIProviderProfile) -> some View {
        let isExpanded = expanded == .claudeOfficial(profile.id)
        let models = ["claude-sonnet-4-5", "claude-3-7-sonnet-latest", "claude-3-5-haiku-latest"]
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.14)) {
                    expanded = isExpanded ? nil : .claudeOfficial(profile.id)
                }
            } label: {
                HStack(spacing: 9) {
                    AIVendorBrandIcon(brand: .claude, size: 14)
                    Text(profile.title)
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isExpanded {
                Divider().opacity(0.45).padding(.horizontal, 10)
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(models, id: \.self) { model in
                        let rawValue = BuiltInAISelectionTarget.claudeOfficial(profileID: profile.id, model: model).rawValue
                        let isSelected = selection == rawValue && activeEngineOption == nil
                        Button {
                            if let engineMode, !aiEngineModeValue.isEmpty {
                                engineMode.wrappedValue = aiEngineModeValue
                            }
                            selection = rawValue
                            showingChoices = false
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(SettingsPalette.accent)
                                    .opacity(isSelected ? 1 : 0)
                                Text(model)
                                    .font(.system(size: 11.5, design: .monospaced))
                                    .foregroundStyle(isSelected ? SettingsPalette.accent : .primary)
                                Spacer(minLength: 4)
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 6)
                            .background(isSelected ? SettingsPalette.accent.opacity(0.10) : .clear, in: RoundedRectangle(cornerRadius: 7))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(8)
            }
        }
        .background(SettingsPalette.hover.opacity(0.7), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(SettingsPalette.border.opacity(0.7)))
    }

    private func workBuddyAccountCard(_ account: WorkBuddyAccountProfile) -> some View {
        let isExpanded = expanded == .workbuddy(account.id)
        let models = workBuddyModels[account.id] ?? ["deepseek-v3", "deepseek-r1", "hunyuan-turbos"]
        let keyID = "workbuddy::\(account.id.uuidString)"
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.14)) {
                    expanded = isExpanded ? nil : .workbuddy(account.id)
                }
            } label: {
                HStack(spacing: 9) {
                    AIVendorBrandIcon(brand: .workbuddy, size: 14)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(account.displayTitle)
                            .font(.system(size: 12, weight: .semibold))
                            .lineLimit(1)
                        if let plan = account.planName ?? account.enterpriseName {
                            Text(plan)
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 4)
                    if loadingKey == keyID {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isExpanded {
                Divider().opacity(0.45).padding(.horizontal, 10)
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(models, id: \.self) { model in
                        let rawValue = BuiltInAISelectionTarget.workbuddy(accountID: account.id, model: model).rawValue
                        let isSelected = selection == rawValue && activeEngineOption == nil
                        Button {
                            if let engineMode, !aiEngineModeValue.isEmpty {
                                engineMode.wrappedValue = aiEngineModeValue
                            }
                            selection = rawValue
                            showingChoices = false
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(SettingsPalette.accent)
                                    .opacity(isSelected ? 1 : 0)
                                Text(model)
                                    .font(.system(size: 11.5, design: .monospaced))
                                    .foregroundStyle(isSelected ? SettingsPalette.accent : .primary)
                                Spacer(minLength: 4)
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 6)
                            .background(isSelected ? SettingsPalette.accent.opacity(0.10) : .clear, in: RoundedRectangle(cornerRadius: 7))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(8)
            }
        }
        .background(SettingsPalette.hover.opacity(0.7), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(SettingsPalette.border.opacity(0.7)))
    }

    private func fallbackModels(for group: AIModelSwitcherViewModel.ReusableAPISupplierGroup) -> [String] {
        var result: [String] = []
        let identity = [group.presetID ?? "", group.host, group.title].joined(separator: " ").lowercased()
        let isDeepSeek = identity.contains("deepseek")
        if let m = group.representative?.model.trimmingCharacters(in: .whitespacesAndNewlines), !m.isEmpty {
            let normalized = AIUsageViewModel.normalizedModelID(m)
            let cleaned = isDeepSeek ? normalized.replacingOccurrences(of: "[1M]", with: "") : normalized
            if !cleaned.isEmpty && !result.contains(cleaned) { result.append(cleaned) }
        }
        if isDeepSeek {
            for candidate in ["deepseek-flash", "deepseek-v4-pro"] where !result.contains(candidate) {
                result.append(candidate)
            }
        }
        return result
    }

    /// 线上目录返回后与预设 / 缓存去重合并，不覆盖立即可选的模型。
    private func mergedSupplierModels(
        _ loaded: [String],
        for group: AIModelSwitcherViewModel.ReusableAPISupplierGroup
    ) -> [String] {
        let identity = [group.presetID ?? "", group.host, group.title].joined(separator: " ").lowercased()
        let isDeepSeek = identity.contains("deepseek")
        var result = supplierModels[group.id] ?? fallbackModels(for: group)
        for candidate in loaded {
            let trimmed = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
            let cleaned = isDeepSeek ? trimmed.replacingOccurrences(of: "[1M]", with: "") : trimmed
            guard !cleaned.isEmpty, !result.contains(cleaned) else { continue }
            result.append(cleaned)
        }
        return result
    }

    private func mergedCodexModels(_ loaded: [CodexTextModel], accountID: UUID) -> [CodexTextModel] {
        var result = codexModels[accountID] ?? fallbackCodexModels(accountID: accountID)
        for model in loaded where !result.contains(where: { $0.id == model.id }) {
            result.append(model)
        }
        return result
    }

    private func loadExpandedModels() async {
        // 官方账号的本地缓存目录只在任务里读取，不在 SwiftUI body 中做磁盘 I/O。
        cachedOfficialModelIDs = OfficialModelCatalog.codexModels()
        switch expanded {
        case nil, .gemini, .claudeOfficial:
            return
        case let .workbuddy(id):
            if let existing = workBuddyModels[id], !existing.isEmpty { return }
            let keyID = "workbuddy::\(id.uuidString)"
            loadingKey = keyID
            defer { if loadingKey == keyID { loadingKey = nil } }
            guard let account = workBuddyAccounts.first(where: { $0.id == id }),
                  let cred = try? SQLiteWorkBuddyCredentialVault().load(for: id) else { return }
            let scope = account.enterpriseId?.isEmpty == false ? account.enterpriseId! : "personal"
            let base = cred.baseURL.hasSuffix("/") ? String(cred.baseURL.dropLast()) : cred.baseURL
            guard let url = URL(string: "\(base)/console/enterprises/\(scope)/models") else { return }
            var req = URLRequest(url: url)
            req.timeoutInterval = 15
            req.setValue(WorkBuddyDeviceAuthService.browserUserAgent, forHTTPHeaderField: "User-Agent")
            req.setValue("Bearer \(cred.token)", forHTTPHeaderField: "Authorization")
            if let (data, resp) = try? await URLSession.shared.data(for: req),
               let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
               let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                let rawModels = (root["models"] as? [[String: Any]])
                    ?? ((root["data"] as? [String: Any])?["models"] as? [[String: Any]])
                    ?? []
                let ids = rawModels.compactMap { $0["id"] as? String }.filter { !$0.isEmpty }
                if !ids.isEmpty && !Task.isCancelled {
                    workBuddyModels[id] = ids
                }
            }
        case let .codex(id):
            if let existing = codexModels[id], !existing.isEmpty { return }
            let keyID = "codex::\(id.uuidString)"
            loadingKey = keyID
            failures[keyID] = nil
            defer { if loadingKey == keyID { loadingKey = nil } }
            do {
                let loaded = try await CodexTextBridge.models(accountID: id)
                guard !Task.isCancelled else { return }
                codexModels[id] = mergedCodexModels(loaded, accountID: id)
            } catch is CancellationError {
            } catch {
                if !Task.isCancelled { failures[keyID] = error.localizedDescription }
            }
        case let .supplier(groupID):
            if let existing = supplierModels[groupID], !existing.isEmpty { return }
            guard let group = effectiveSupplierGroups.first(where: { $0.id == groupID }) else { return }
            let keyID = "supplier::\(groupID)"
            loadingKey = keyID
            failures[keyID] = nil
            defer { if loadingKey == keyID { loadingKey = nil } }
            do {
                let loaded = try await fetchModels(for: group)
                guard !Task.isCancelled else { return }
                if !loaded.isEmpty {
                    supplierModels[groupID] = mergedSupplierModels(loaded, for: group)
                }
            } catch is CancellationError {
            } catch {
                if !Task.isCancelled { failures[keyID] = error.localizedDescription }
            }
        }
    }

    private func fetchModels(for group: AIModelSwitcherViewModel.ReusableAPISupplierGroup) async throws -> [String] {
        let baseURL: String
        let format: AIUpstreamAPIFormat
        let keyField: ClaudeAPIKeyField
        let apiKey: String
        let customUA: String?
        let headersJSON: String?

        if let rep = group.representative {
            baseURL = rep.baseURL
            format = rep.apiFormat ?? .defaultValue(for: rep.client)
            keyField = rep.claudeAPIKeyField
            apiKey = try SQLiteAIProviderSecretVault().load(for: rep.id)
            customUA = rep.customUserAgent
            headersJSON = rep.requestHeaderOverridesJSON
        } else if let ds = group.deepSeekAccount {
            baseURL = "https://api.deepseek.com/v1"
            format = .openAIChat
            keyField = .authToken
            apiKey = try SQLiteDeepSeekCredentialVault().load(for: ds.id)
            customUA = nil
            headersJSON = nil
        } else {
            return []
        }

        guard let url = AIEndpointResolver.catalogURL(baseURL: baseURL, format: format) else { return [] }
        return try await AIModelCatalogService().fetch(
            url: url,
            format: format,
            keyField: keyField,
            key: apiKey,
            userAgent: customUA ?? "",
            headersJSON: headersJSON ?? ""
        )
    }

    private func quotaDescription(_ status: CodexAccountStatusSnapshot) -> String {
        let windows = [status.fiveHour, status.weekly].compactMap { $0 }.map { window in
            (window.windowMinutes.map { QuotaWindowDuration.label(minutes: $0) } ?? L10n.tr("额度窗口")) + " · " + L10n.format("剩余 %@%", String(window.remainingPercent))
        }.joined(separator: " · ")
        return (windows.isEmpty ? L10n.tr("暂无额度窗口") : windows) + " · " + status.fetchedAt.formatted(date: .omitted, time: .shortened)
    }
}
