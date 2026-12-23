import SwiftUI


struct AISupplierLibraryPickerSheet: View {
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


struct AntigravityOfficialAccountCard: View {
    let account: GeminiAccountProfile
    let isActive: Bool
    let isSwitching: Bool
    let isRefreshing: Bool
    let onSwitch: () -> Void
    let onRefresh: () -> Void
    let onRelogin: () -> Void

    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 只展示该账号自己额度刷新时写入的分桶；不再回退到全局 CLI 快照，
    /// 避免共享钥匙串串号时多个账号共用同一份额度。
    private var buckets: [AntigravityQuotaBucket] {
        account.status?.antigravityBuckets ?? []
    }

    private var visibleError: String? {
        guard let error = account.statusError?.trimmingCharacters(in: .whitespacesAndNewlines),
              !error.isEmpty,
              !error.contains("UNSUPPORTED_CLIENT"),
              !error.contains("HTTP 403") else {
            return nil
        }
        return error
    }

    private func subtitleText(now: Date) -> String? {
        var parts: [String] = []
        if !account.email.isEmpty,
           account.email.caseInsensitiveCompare(account.primaryDisplayTitle) != .orderedSame {
            parts.append(account.email)
        }
        if let fetchedAt = account.status?.fetchedAt {
            parts.append(AIQuotaTimeFormatter.updatedText(fetchedAt: fetchedAt, now: now, isFallback: visibleError != nil))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    var body: some View {
        let geminiBuckets = buckets.filter { $0.groupName == "Gemini Models" }
        let codexClaudeBuckets = buckets.filter { $0.groupName == "Claude and GPT models" }

        return SettingsCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    AIVendorBadgeView(brand: .antigravity, size: 38)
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
                            if isActive {
                                Text(L10n.tr("使用中"))
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(SettingsPalette.teal)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2.5)
                                    .background(SettingsPalette.teal.opacity(0.12), in: Capsule())
                            }
                        }
                        TimelineView(.periodic(from: .now, by: 60)) { context in
                            if let text = subtitleText(now: context.date) {
                                Text(text)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                    }

                    Spacer(minLength: 8)

                    Button {
                        onRefresh()
                    } label: {
                        if isRefreshing {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 12))
                        }
                    }
                    .buttonStyle(SettingsActionStyle())
                    .disabled(isRefreshing || isSwitching)
                    .help(L10n.tr("刷新额度"))

                    if account.agyHomePath != nil {
                        Button(L10n.tr("重新登录")) {
                            onRelogin()
                        }
                        .buttonStyle(SettingsActionStyle())
                        .disabled(isSwitching)
                        .help(L10n.tr("重新登录此账号"))
                    }

                    if !isActive {
                        Button(L10n.tr("切换账号")) {
                            onSwitch()
                        }
                        .buttonStyle(SettingsActionStyle(prominent: true))
                        .disabled(isSwitching)
                        .help(L10n.format("切换到 %@", account.primaryDisplayTitle))
                    }
                }

                if !geminiBuckets.isEmpty || !codexClaudeBuckets.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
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
                    }
                } else if visibleError == nil {
                    Text(L10n.tr("暂无该账号的实时额度，请刷新"))
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }

                if let error = visibleError {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .font(.system(size: 11.5))
                        .foregroundStyle(OneBoardColors.warning)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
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
                            .foregroundStyle(.secondary)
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
                            .padding(12)
                            .background(SettingsPalette.accent.opacity(0.035), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                    }
                }
            }
        }
    }
}
