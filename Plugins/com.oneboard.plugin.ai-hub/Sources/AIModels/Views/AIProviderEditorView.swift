import SwiftUI


struct AIProviderEditorView: View {
    let allowsSwitch: Bool
    let isCloning: Bool
    let excludedPresetIDs: Set<String>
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
    @State private var isAdvancedExpanded = true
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
        excludedPresetIDs: Set<String> = [],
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
        self.excludedPresetIDs = excludedPresetIDs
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

    private var featuredPresetIDs: [String] {
        var ids = [
            "deepseek", "openai", "anthropic", "gemini",
            "openrouter", "siliconflow-cn", "zhipu-coding", "moonshot", "custom"
        ]
        ids.removeAll { excludedPresetIDs.contains($0) }
        if !ids.contains("custom") { ids.append("custom") }
        return Array(ids.prefix(8))
    }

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
                                Text(L10n.tr("选择供应商"))
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Menu {
                                    ForEach(AIProviderPreset.all.filter {
                                        !featuredPresetIDs.contains($0.id)
                                            && !excludedPresetIDs.contains($0.id)
                                    }) { preset in
                                        Button(preset.title) { selectedPresetID = preset.id }
                                    }
                                } label: {
                                    Text(L10n.tr("更多供应商"))
                                        .font(.system(size: 11.5, weight: .medium))
                                        .foregroundStyle(SettingsPalette.accent)
                                }
                                .menuStyle(.borderlessButton)
                                .fixedSize()
                            }

                            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                                ForEach(featuredPresetIDs, id: \.self) { pid in
                                    presetTileButton(presetID: pid)
                                }
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: 12) {
                        compactField(label: L10n.tr("供应商名称")) {
                            TextField(L10n.tr("例如：DeepSeek / 主力中转"), text: $title)
                        }

                        if kind == .official {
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
                            compactField(
                                label: L10n.tr("支持的模型"),
                                trailingAction: {
                                    Button(isFetchingModels ? L10n.tr("拉取中…") : L10n.tr("刷新")) { fetchModels() }
                                        .font(.system(size: 11, weight: .medium))
                                        .buttonStyle(.borderless)
                                        .foregroundStyle(SettingsPalette.accent)
                                        .disabled(isFetchingModels || apiKey.isEmpty || baseURL.isEmpty)
                                }
                            ) {
                                if discoveredModels.isEmpty {
                                    Text(L10n.tr("保存 API Key 后可拉取模型目录"))
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(SettingsPalette.muted)
                                } else {
                                    ScrollView(.horizontal, showsIndicators: false) {
                                        HStack(spacing: 6) {
                                            ForEach(discoveredModels.prefix(24), id: \.self) { modelID in
                                                Text(modelID)
                                                    .font(.system(size: 10.5, weight: .medium))
                                                    .foregroundStyle(SettingsPalette.accent)
                                                    .padding(.horizontal, 7)
                                                    .padding(.vertical, 3)
                                                    .background(SettingsPalette.accent.opacity(0.08), in: Capsule())
                                            }
                                        }
                                    }
                                    .frame(height: 24)
                                }
                            }

                        }
                    }
                    .padding(16)
                    .background(FeaturePalette.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(FeaturePalette.border, lineWidth: 1))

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
        .frame(width: 680)
        .frame(minHeight: 320, idealHeight: 400, maxHeight: 620)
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
            case "moonshot": return "Kimi / Moonshot"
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
                if kind == .custom, excludedPresetIDs.contains("deepseek"),
                   selectedPresetID == "deepseek"
                    || (URLComponents(string: baseURL)?.host?.lowercased().contains("deepseek") == true) {
                    throw AIModelSwitchError.invalidProfile(L10n.tr("DeepSeek 账号请在「供应商 → DeepSeek」中管理"))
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

    nonisolated static func parseModelIDs(_ data: Data) -> [String] {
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

