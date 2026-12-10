import SwiftUI


extension AIConfiguredModelPickerContent {
    var popoverContent: some View {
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

    func sectionLabel(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 4)
            .padding(.top, 2)
    }

    @ViewBuilder
    func engineIcon(for id: String) -> some View {
        switch id {
        case TranslationServiceType.apple.rawValue:
            Image(systemName: "apple.logo")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(.primary)
                .frame(width: 14, height: 14)
        case TranslationServiceType.google.rawValue:
            AIVendorBrandIcon(brand: .gemini, size: 13)
        default:
            Image(systemName: "cpu")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(SettingsPalette.muted)
                .frame(width: 14, height: 14)
        }
    }

    func engineOptionRow(_ option: BuiltInEngineOption) -> some View {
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

    func selectModel(_ encoded: String) {
        selection = encoded
        if let engineMode, !aiEngineModeValue.isEmpty {
            engineMode.wrappedValue = aiEngineModeValue
        }
        showingChoices = false
    }

    func modelSelectionRow(title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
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

    func loadingModelsRow() -> some View {
        HStack(spacing: 6) {
            ProgressView().controlSize(.small)
            Text(L10n.tr("正在获取可用模型…"))
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
    }

    func errorRetryBar(_ message: String, onRetry: @escaping () -> Void) -> some View {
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

    func emptyModelsHint() -> some View {
        Text(L10n.tr("暂无可用模型，可点击重试或前往「供应商」配置"))
            .font(.system(size: 10.5))
            .foregroundStyle(.tertiary)
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
    }

    /// 展开区域的浅灰嵌套容器，与外层供应商卡片形成层次。
    func nestedModelsContainer<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 2) { content() }
            .padding(6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(SettingsPalette.hover.opacity(0.55), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .padding(.horizontal, 6)
            .padding(.bottom, 6)
    }

    func supplierGroupCard(_ group: AIModelSwitcherViewModel.ReusableAPISupplierGroup) -> some View {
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

    func codexAccountCard(_ account: CodexAccountProfile) -> some View {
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

    func encodedSelection(for group: AIModelSwitcherViewModel.ReusableAPISupplierGroup, model: String) -> String {
        if let rep = group.representative {
            return BuiltInAISelectionTarget.providerModel(profileID: rep.id, model: model).rawValue
        }
        if let ds = group.deepSeekAccount {
            return BuiltInAISelectionTarget.deepSeekModel(accountID: ds.id, model: model).rawValue
        }
        return ""
    }

    var visibleGeminiAccounts: [GeminiAccountProfile] {
        guard isSearching else { return geminiAccounts }
        return geminiAccounts.filter { matchesSearch([$0.primaryDisplayTitle, $0.email, "gemini", "claude", "gpt-oss"]) }
    }

    var visibleClaudeAccounts: [AIProviderProfile] {
        guard isSearching else { return claudeOfficialAccounts }
        return claudeOfficialAccounts.filter { matchesSearch([$0.title, "claude-sonnet-4-5", "claude-3-7-sonnet-latest"]) }
    }

    var visibleWorkBuddyAccounts: [WorkBuddyAccountProfile] {
        guard isSearching else { return workBuddyAccounts }
        return workBuddyAccounts.filter {
            let models = workBuddyModels[$0.id] ?? ["deepseek-v3", "deepseek-r1", "hunyuan-turbos"]
            return matchesSearch([$0.displayTitle, $0.email ?? ""] + models)
        }
    }

    func geminiAccountCard(_ account: GeminiAccountProfile) -> some View {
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

    func claudeOfficialCard(_ profile: AIProviderProfile) -> some View {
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

    func workBuddyAccountCard(_ account: WorkBuddyAccountProfile) -> some View {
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

}
