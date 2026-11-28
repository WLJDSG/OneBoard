import SwiftUI

private enum AIServiceScope: String, CaseIterable, Identifiable {
    case codex
    case claude
    case builtIn

    var id: String { rawValue }

    var title: String {
        switch self {
        case .codex: return "Codex"
        case .claude: return "Claude Code"
        case .builtIn: return L10n.tr("内置功能")
        }
    }

    var systemImage: String {
        switch self {
        case .codex: return "terminal.fill"
        case .claude: return "bubble.left.and.text.bubble.right.fill"
        case .builtIn: return "wand.and.stars"
        }
    }
}

struct AIModelSettingsView: View {
    @StateObject private var viewModel = AIModelSwitcherViewModel.shared
    @StateObject private var codexAccountViewModel = CodexAccountViewModel.shared
    @StateObject private var usageViewModel = AIUsageViewModel()
    @State private var selectedScope: AIServiceScope = .codex
    @State private var editingProfile: AIProviderProfile?
    @State private var isAddingProfile = false

    @AppStorage(ConfiguredAITranslationService.selectionKey) private var translationProviderID = ""
    @AppStorage(Constants.UserDefaultsKeys.translationServiceType) private var translationServiceType = TranslationServiceType.apple.rawValue
    @AppStorage(Constants.UserDefaultsKeys.ocrAIProviderID) private var ocrProviderID = ""
    @AppStorage(Constants.UserDefaultsKeys.ocrServiceType) private var ocrServiceType = "apple"
    @AppStorage("textTools.aiProviderID") private var textToolsProviderID = ""

    private var selectedClient: AIClient {
        selectedScope == .claude ? .claude : .codex
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                HStack(spacing: 4) {
                    ForEach(AIServiceScope.allCases) { scope in
                        Button { selectedScope = scope } label: {
                            Label(scope.title, systemImage: scope.systemImage)
                        }.buttonStyle(FeatureSelectionStyle(selected: selectedScope == scope))
                    }
                }
                .padding(4)
                .featureCardStyle()
                Spacer()
                Button { isAddingProfile = true } label: {
                    Label(L10n.tr("添加供应商"), systemImage: "plus")
                }.buttonStyle(SettingsActionStyle(prominent: true))
            }
            .padding(.horizontal, InterfaceMetrics.pageInset)

            if selectedScope == .builtIn {
                builtInCapabilitiesView
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        HStack {
                            Text(selectedScope == .codex
                                 ? L10n.tr("切换 Codex CLI 底层使用的模型与供应商")
                                 : L10n.tr("切换 Claude Code 底层使用的模型与供应商"))
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                            Text("\(viewModel.profiles(for: selectedClient).count)")
                                .font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                                .padding(.horizontal, 7).padding(.vertical, 3)
                                .background(Color.primary.opacity(0.045), in: Capsule())
                            Spacer()
                            Button {
                                Task {
                                    async let official: Void = codexAccountViewModel.refreshAllAccountStatuses()
                                    await usageViewModel.refresh(viewModel.profiles)
                                    await official
                                }
                            } label: {
                                Label(usageViewModel.isRefreshing ? L10n.tr("正在刷新…") : L10n.tr("刷新额度与用量"), systemImage: "arrow.clockwise")
                            }
                            .buttonStyle(SettingsActionStyle())
                            .disabled(usageViewModel.isRefreshing || !codexAccountViewModel.refreshingAccountIDs.isEmpty)
                        }
                        .padding(.horizontal, 4)
                        if viewModel.profiles(for: selectedClient).isEmpty {
                            SettingsCard {
                                FeatureEmptyState(
                                    title: "连接你的第一个供应商",
                                    subtitle: "添加 API Key，开始管理模型、额度与用量。",
                                    icon: "square.stack.3d.up"
                                )
                            }
                        }
                        SettingsReorderList(items: viewModel.profiles(for: selectedClient), title: { $0.title }, onCommit: { ids in
                            viewModel.reorderProfiles(ids, client: selectedClient)
                        }) { profile in profileRow(profile) }
                        .id(selectedClient)
                        if let message = viewModel.statusMessage {
                            Text(message).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                        }
                        HStack(spacing: 14) {
                            Button { viewModel.importFromExternalProvider() } label: {
                                Label(L10n.tr("从 CC Switch 导入"), systemImage: "square.and.arrow.down")
                            }
                            Spacer()
                        }
                        .buttonStyle(SettingsActionStyle())
                        .padding(.top, 8)
                    }
                    .padding(.horizontal, InterfaceMetrics.pageInset)
                    .padding(.top, 4)
                    .padding(.bottom, 28)
                }.scrollIndicators(.hidden)
            }
        }
        .onAppear { codexAccountViewModel.refreshState() }
        .task { await usageViewModel.refresh(viewModel.profiles) }
        .onReceive(Timer.publish(every: 5, on: .main, in: .common).autoconnect()) { _ in
            usageViewModel.loadLocal(viewModel.profiles)
        }
        .sheet(isPresented: $isAddingProfile) {
            AIProviderEditorView(client: selectedClient, profile: nil, savedAPIKey: nil) { profile, key in
                try await viewModel.save(profile, apiKey: key)
                isAddingProfile = false
                Task { await DeepSeekAccountViewModel.shared.syncFromAIModelsIfNeeded() }
            } onSaveAndSwitch: { profile, key in
                try await viewModel.saveAndSwitch(profile, apiKey: key)
                isAddingProfile = false
                Task { await DeepSeekAccountViewModel.shared.syncFromAIModelsIfNeeded() }
            } onCancel: {
                isAddingProfile = false
            }
        }
        .sheet(item: $editingProfile) { profile in
            AIProviderEditorView(
                client: profile.client,
                profile: profile,
                savedAPIKey: viewModel.savedAPIKey(for: profile)
            ) { updated, key in
                try await viewModel.save(updated, apiKey: key)
                editingProfile = nil
                Task { await DeepSeekAccountViewModel.shared.syncFromAIModelsIfNeeded() }
            } onSaveAndSwitch: { updated, key in
                try await viewModel.saveAndSwitch(updated, apiKey: key)
                editingProfile = nil
                Task { await DeepSeekAccountViewModel.shared.syncFromAIModelsIfNeeded() }
            } onCancel: {
                editingProfile = nil
            }
        }
    }

    private var builtInCapabilitiesView: some View {
        let toolProfiles = viewModel.configuredToolProfiles
        let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]
        let translationUsesAI = translationServiceType == TranslationServiceType.deepSeek.rawValue || translationServiceType == "third_party"
        let ocrUsesAI = ocrServiceType == "third_party"

        return ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text(L10n.tr("为 OneBoard 内置 AI 功能分配默认供应商与模型"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)

                SettingsCard {
                    VStack(spacing: 0) {
                        capabilityBindingRow(
                            title: L10n.tr("AI 翻译"),
                            subtitle: L10n.tr("划词翻译与译文润色"),
                            icon: "character.bubble.fill",
                            color: .teal,
                            statusText: translationUsesAI ? L10n.tr("已启用自定义 API") : L10n.tr("当前使用系统/Google 翻译"),
                            statusActive: translationUsesAI,
                            selection: $translationProviderID
                        )
                        Divider().opacity(0.45).padding(.horizontal, 18)
                        capabilityBindingRow(
                            title: L10n.tr("AI 文字识别"),
                            subtitle: L10n.tr("复杂版面、手写与公式 OCR"),
                            icon: "text.viewfinder",
                            color: .blue,
                            statusText: ocrUsesAI ? L10n.tr("已启用 AI 识别") : L10n.tr("当前使用离线 OCR"),
                            statusActive: ocrUsesAI,
                            selection: $ocrProviderID
                        )
                        Divider().opacity(0.45).padding(.horizontal, 18)
                        capabilityBindingRow(
                            title: L10n.tr("AI 文本助手"),
                            subtitle: L10n.tr("工具箱内的润色、摘要与报错解释"),
                            icon: "wand.and.stars",
                            color: .purple,
                            statusText: L10n.tr("工具箱直连"),
                            statusActive: !textToolsProviderID.isEmpty,
                            selection: $textToolsProviderID
                        )
                    }
                }

                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text(L10n.tr("可用供应商"))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Text("\(toolProfiles.count)")
                            .font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                            .padding(.horizontal, 7).padding(.vertical, 3)
                            .background(Color.primary.opacity(0.045), in: Capsule())
                        Spacer()
                    }
                    .padding(.horizontal, 4)

                    if toolProfiles.isEmpty {
                        SettingsCard {
                            FeatureEmptyState(
                                title: "暂无可用于内置功能的供应商",
                                subtitle: "点击右上角“添加供应商”配置 API Key 后，即可在这里分配给翻译、OCR 和文本助手。",
                                icon: "sparkles"
                            )
                        }
                    } else {
                        LazyVGrid(columns: columns, spacing: 12) {
                            ForEach(toolProfiles) { profile in
                                Button { editingProfile = profile } label: {
                                    HStack(spacing: 10) {
                                        SettingsBadgeIcon(symbol: profile.client.systemImage, color: profile.client == .codex ? .green : .orange, size: 28)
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
                                        Text(profile.client.title)
                                            .font(.system(size: 10, weight: .medium))
                                            .foregroundStyle(.secondary)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(Color.primary.opacity(0.05), in: Capsule())
                                    }
                                    .padding(14)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .featureCardStyle()
                                }
                                .buttonStyle(.plain)
                            }
                        }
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
        selection: Binding<String>
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                SettingsBadgeIcon(symbol: icon, color: color, size: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 13.5, weight: .semibold))
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Text(statusText)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(statusActive ? SettingsPalette.teal : .secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background((statusActive ? SettingsPalette.teal : Color.primary).opacity(0.08), in: Capsule())
            }
            AIConfiguredModelPicker(selection: selection, showsManageButton: false)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
    }

    private func profileRow(_ profile: AIProviderProfile) -> some View {
        AIProviderSettingsCard(
            profile: profile,
            active: viewModel.activeID(for: selectedClient) == profile.id,
            switching: viewModel.isSwitching,
            snapshot: usageViewModel.snapshots[profile.id],
            error: usageViewModel.errors[profile.id],
            today: usageViewModel.localToday[profile.id],
            total: usageViewModel.localTotal[profile.id],
            officialQuota: AIProviderQuotaPresentation.make(profile: profile, activeCodexAccount: profile.officialAccountID == nil ? codexAccountViewModel.activeProfile : codexAccountViewModel.profiles.first { $0.id == profile.officialAccountID }),
            onSwitch: { Task { await viewModel.switchProfile(id: profile.id) } },
            onEdit: { editingProfile = profile },
            onDelete: { viewModel.delete(profile) }
        )
    }

}

struct AIProviderEditorView: View {
    let allowsSwitch: Bool
    let client: AIClient
    let profile: AIProviderProfile?
    let onSave: (AIProviderProfile, String?) async throws -> Void
    let onSaveAndSwitch: (AIProviderProfile, String?) async throws -> Void
    let onCancel: () -> Void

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
        onSave: @escaping (AIProviderProfile, String?) async throws -> Void,
        onSaveAndSwitch: @escaping (AIProviderProfile, String?) async throws -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.client = client
        self.allowsSwitch = allowsSwitch
        self.profile = profile
        self.onSave = onSave
        self.onSaveAndSwitch = onSaveAndSwitch
        self.onCancel = onCancel
        _officialAccountID = State(initialValue: profile?.officialAccountID)
        _kind = State(initialValue: profile?.kind ?? .custom)
        _title = State(initialValue: profile?.title ?? "")
        _note = State(initialValue: profile?.note ?? "")
        _websiteURL = State(initialValue: profile?.websiteURL ?? "")
        _baseURL = State(initialValue: profile?.baseURL ?? "")
        _model = State(initialValue: profile?.model ?? "")
        _quotaAPI = State(initialValue: profile?.quotaAPI ?? .auto)
        _apiFormat = State(
            initialValue: profile?.apiFormat
                ?? .recommendedValue(for: client, baseURL: profile?.baseURL ?? "")
        )
        _selectedPresetID = State(initialValue: profile.map { value in
            value.kind == .official ? "official" : (value.presetID ?? AIProviderPreset.matching(value)?.id ?? "custom")
        } ?? "custom")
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

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(profile == nil ? L10n.format("新增 %@ 供应商", String(describing: client.title)) : L10n.format("编辑 %@ 供应商", String(describing: client.title)))
                    .font(.system(size: 17, weight: .semibold))
                Spacer()
            }
            .padding(20)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    GroupBox {
                        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 12) {
                            editorRow(L10n.tr("供应商")) {
                                SettingsDropdownPicker(
                                    selection: $selectedPresetID,
                                    options: [
                                        SettingsPickerOption("custom", L10n.tr("自定义供应商")),
                                        SettingsPickerOption("official", L10n.tr("官方账号登录（不使用 API Key）")),
                                    ] + AIProviderPreset.all.map { SettingsPickerOption($0.id, $0.title) },
                                    width: 240
                                )
                            }
                            editorRow(L10n.tr("供应商名称")) {
                                TextField(L10n.tr("例如：Sub2API-claude"), text: $title)
                            }
                            editorRow(L10n.tr("备注")) {
                                TextField(L10n.tr("例如：公司专用账号"), text: $note)
                            }
                            editorRow(L10n.tr("官网链接")) {
                                TextField("https://provider.example", text: $websiteURL)
                            }
                            editorRow(L10n.tr("默认模型")) {
                                VStack(alignment: .leading, spacing: 5) {
                                    if discoveredModels.isEmpty {
                                        TextField(L10n.tr("输入模型 ID"), text: $model)
                                        Text(isFetchingModels ? L10n.tr("正在获取模型目录…") : L10n.tr("暂无模型目录，可手动输入模型 ID"))
                                            .font(.caption).foregroundStyle(.secondary)
                                    } else {
                                        AIModelComboBox(text: $model, models: discoveredModels).frame(minHeight: 24)
                                        if kind == .official && client == .codex {
                                            Text(L10n.tr("来自本机 Codex 缓存目录，实际可用模型以账号为准")).font(.caption).foregroundStyle(.secondary)
                                        }
                                    }
                                }
                            }
                            if kind == .official {
                                editorRow(L10n.tr("官方账号")) {
                                    VStack(alignment: .leading, spacing: 8) {
                                        if client == .codex {
                                            SettingsDropdownPicker(
                                                selection: $officialAccountID,
                                                options: [SettingsPickerOption(nil as UUID?, L10n.tr("使用 Codex 当前账号"))]
                                                    + accounts.profiles.map { SettingsPickerOption(Optional($0.id), $0.title) },
                                                width: 220
                                            )
                                        } else {
                                            Text(claudeCredential != nil || profile?.officialAccountID != nil ? L10n.tr("已保存 Claude Code 授权") : L10n.tr("尚未连接 Claude Code 账号"))
                                        }
                                        Button(L10n.tr("登录官方账号…")) { showOfficialLogin = true }
                                    }
                                }
                            }
                        }
                    } label: {
                        Label(L10n.tr("基本信息"), systemImage: "info.circle")
                    }

                    if kind == .custom {
                        GroupBox {
                            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 12) {
                                editorRow(L10n.tr("请求地址")) {
                                    HStack {
                                        if selectedPreset != nil {
                                            Text(baseURL).font(.callout).textSelection(.enabled)
                                            Spacer()
                                        } else {
                                            TextField(L10n.tr("基础地址或完整请求 URL"), text: $baseURL)
                                        }
                                        Button(isTestingEndpoint ? L10n.tr("测试中…") : L10n.tr("测速")) { testEndpoints() }
                                            .disabled(isTestingEndpoint || baseURL.isEmpty)
                                    }
                                }
                                editorRow(L10n.tr("地址识别")) {
                                    Text(isFullURL ? L10n.tr("已识别完整请求地址，直接使用") : L10n.tr("已识别基础地址，自动补全请求路径"))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                editorRow(L10n.tr("额度查询")) {
                                    if let preset = selectedPreset {
                                        VStack(alignment: .leading, spacing: 4) {
                                            Text(preset.quota == .none ? L10n.tr("暂未接入，请在供应商控制台查看") : L10n.tr("已自动配置 ") + preset.quota.title)
                                            if let address = presetQuotaURL { Text(address).textSelection(.enabled) }
                                        }.font(.caption).foregroundStyle(.secondary)
                                    } else {
                                        Toggle(L10n.tr("自动识别额度接口"), isOn: $automaticQuota)
                                    }
                                }
                                if selectedPreset == nil && !automaticQuota {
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
                                    editorRow(L10n.tr("查询说明")) {
                                        Text(L10n.tr("向此地址发送只读 GET 请求，使用当前 API Key 鉴权；自动格式识别支持已接入的额度响应。"))
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                                editorRow(L10n.tr("模型目录")) {
                                    Button(isFetchingModels ? L10n.tr("获取中…") : L10n.tr("获取模型")) { fetchModels() }
                                        .disabled(isFetchingModels || baseURL.isEmpty)
                                }
                                editorRow("API Key") {
                                    HStack(spacing: 8) {
                                        Group {
                                            if isAPIKeyVisible {
                                                TextField(L10n.tr("输入供应商 API Key"), text: $apiKey)
                                            } else {
                                                SecureField(L10n.tr("输入供应商 API Key"), text: $apiKey)
                                            }
                                        }
                                        Button {
                                            NSPasteboard.general.clearContents()
                                            NSPasteboard.general.setString(apiKey, forType: .string)
                                        } label: { Image(systemName: "doc.on.doc") }
                                        .buttonStyle(.borderless).help(L10n.tr("复制 API Key")).disabled(apiKey.isEmpty)
                                        Button {
                                            if let value = NSPasteboard.general.string(forType: .string) {
                                                apiKey = value.trimmingCharacters(in: .whitespacesAndNewlines)
                                            }
                                        } label: { Image(systemName: "doc.on.clipboard") }
                                        .buttonStyle(.borderless).help(L10n.tr("粘贴 API Key"))
                                        Button {
                                            isAPIKeyVisible.toggle()
                                        } label: {
                                            Image(systemName: isAPIKeyVisible ? "eye.slash" : "eye")
                                        }
                                        .buttonStyle(.borderless)
                                        .help(isAPIKeyVisible ? L10n.tr("隐藏 API Key") : L10n.tr("显示 API Key"))
                                    }
                                }
                            }

                            if let endpointTestMessage {
                                Text(endpointTestMessage)
                                    .font(.caption)
                                    .foregroundColor(SettingsPalette.muted)
                                    .padding(.top, 4)
                            }
                        } label: {
                            Label(L10n.tr("连接与鉴权"), systemImage: "key.horizontal")
                        }
                    }

                    if kind == .custom && selectedPreset == nil {
                        GroupBox {
                            DisclosureGroup(isExpanded: $isProxyAdvancedExpanded) {
                                VStack(alignment: .leading, spacing: 12) {
                                    Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 10) {
                                        editorRow(L10n.tr("上游格式")) {
                                            apiFormatPicker
                                        }
                                        if client == .claude {
                                            editorRow(L10n.tr("鉴权字段")) {
                                                SettingsDropdownPicker(
                                                    selection: $keyField,
                                                    options: ClaudeAPIKeyField.allCases.map { SettingsPickerOption($0, $0.title) },
                                                    width: 220
                                                )
                                            }
                                        }
                                        editorRow("User-Agent") {
                                            TextField(L10n.tr("留空使用客户端默认值"), text: $customUserAgent)
                                        }
                                        editorRow(L10n.tr("备用端点")) {
                                            TextEditor(text: $customEndpointsText)
                                                .font(.system(.body, design: .monospaced))
                                                .frame(height: 58)
                                                .overlay(RoundedRectangle(cornerRadius: 5).stroke(OneBoardColors.border))
                                        }
                                        editorRow(L10n.tr("自动择优")) {
                                            Toggle(L10n.tr("测速后使用最快可用端点"), isOn: $endpointAutoSelect)
                                        }
                                        editorRow(L10n.tr("请求头覆盖")) {
                                            TextEditor(text: $requestHeadersJSON)
                                                .font(.system(.body, design: .monospaced))
                                                .frame(height: 70)
                                                .overlay(RoundedRectangle(cornerRadius: 5).stroke(OneBoardColors.border))
                                        }
                                        editorRow(L10n.tr("请求体覆盖")) {
                                            TextEditor(text: $requestBodyJSON)
                                                .font(.system(.body, design: .monospaced))
                                                .frame(height: 70)
                                                .overlay(RoundedRectangle(cornerRadius: 5).stroke(OneBoardColors.border))
                                        }
                                        if apiFormat == .openAIResponses {
                                            editorRow(L10n.tr("缓存 Key")) {
                                                TextField(L10n.tr("可选；覆盖 prompt_cache_key"), text: $promptCacheKey)
                                            }
                                        }
                                        if client == .codex {
                                            editorRow(L10n.tr("缓存路由")) {
                                                promptCacheRoutingPicker
                                            }
                                        }
                                        if client == .codex, apiFormat == .anthropic {
                                            editorRow(L10n.tr("模拟 Claude")) {
                                                Toggle(L10n.tr("注入 Claude Code 请求头与系统提示"), isOn: $impersonateClaudeCode)
                                            }
                                            editorRow(L10n.tr("最大输出")) {
                                                TextField(L10n.tr("例如：16384"), text: $maxOutputTokens)
                                            }
                                        }
                                    }
                                    Text(L10n.tr("仅当供应商要求特殊协议、鉴权字段或请求头时修改。常规连接无需设置请求覆盖；JSON 留空表示不覆盖，备用端点每行一个 URL。"))
                                        .font(.caption)
                                        .foregroundColor(SettingsPalette.muted)
                                }
                                .padding(.top, 10)
                            } label: {
                                Text(L10n.tr("自定义协议与兼容选项"))
                                    .font(.body.weight(.medium))
                            }
                        } label: {
                            Label(L10n.tr("高级兼容设置"), systemImage: "slider.horizontal.3")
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
        .frame(width: client == .claude ? 860 : 780)
        .frame(minHeight: 600, idealHeight: 740, maxHeight: 800)
        .onAppear {
            accounts.refreshState()
            if kind == .official { loadOfficialModels() }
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
                    id: profile?.id ?? UUID(),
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
                if activate {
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
        client == .claude
            ? [.anthropic, .openAIChat, .openAIResponses, .geminiNative]
            : [.openAIResponses, .openAIChat, .anthropic]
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
