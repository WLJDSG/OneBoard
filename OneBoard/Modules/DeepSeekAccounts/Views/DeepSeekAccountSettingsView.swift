import AppKit
import SwiftUI

struct DeepSeekAccountSettingsView: View {
    @StateObject private var viewModel = DeepSeekAccountViewModel.shared
    @ObservedObject private var aiModels = AIModelSwitcherViewModel.shared
    @StateObject private var usageViewModel = AIUsageViewModel()
    @State private var isAdding = false
    @State private var editingProfile: DeepSeekAccountProfile?
    @State private var deletingProfile: DeepSeekAccountProfile?

    var body: some View {
        AccountSettingsPageTemplate(
            accountCount: viewModel.profiles.count,
            onAdd: { isAdding = true },
            errorMessage: viewModel.errorMessage,
            statusMessage: viewModel.statusMessage,
            emptyTitle: "还没有保存 DeepSeek 账号",
            emptySubtitle: "DeepSeek 官方仅支持 API Key 鉴权（暂不提供 OAuth 订阅登录）；添加后可在 Codex / Claude Code / 内置功能中复用",
            emptyIcon: "creditcard",
            extraActions: {
                if !viewModel.profiles.isEmpty {
                    Button {
                        Task { await viewModel.refreshAllAccountStatuses() }
                    } label: {
                        Label(L10n.tr("刷新额度"), systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(SettingsActionStyle())
                    .disabled(!viewModel.refreshingAccountIDs.isEmpty)
                }
            },
            listContent: {
                SettingsReorderList(
                    items: viewModel.profiles,
                    title: { $0.title },
                    onCommit: { viewModel.reorderAccounts($0) },
                    showsSeparators: true
                ) { profile in
                    accountRow(profile)
                }
            }
        )
        .onAppear {
            viewModel.refreshState()
            viewModel.refreshStatusesInBackground()
            usageViewModel.loadLocal(aiModels.profiles)
            Task { await viewModel.syncFromAIModelsIfNeeded() }
        }
        .sheet(isPresented: $isAdding) {
            DeepSeekAccountEditorView(isNew: true, initialTitle: "") { title, key in
                isAdding = false
                Task { await viewModel.addAccount(title: title, apiKey: key) }
            } onCancel: { isAdding = false }
        }
        .sheet(item: $editingProfile) { profile in
            DeepSeekAccountEditorView(isNew: false, initialTitle: profile.title) { title, key in
                let oldKey = viewModel.apiKey(for: profile.id)
                let linked = oldKey.map { linkedProfiles(key: $0) } ?? []
                editingProfile = nil
                Task {
                    await viewModel.updateAccount(id: profile.id, title: title, apiKey: key.isEmpty ? nil : key)
                    guard viewModel.errorMessage == nil else { return }
                    if !key.isEmpty, key != oldKey {
                        for linkedProfile in linked {
                            try? await aiModels.save(linkedProfile, apiKey: key)
                        }
                    }
                }
            } onCancel: { editingProfile = nil }
        }
        .alert(L10n.tr("删除 DeepSeek 账号？"), isPresented: Binding(
            get: { deletingProfile != nil },
            set: { if !$0 { deletingProfile = nil } }
        ), presenting: deletingProfile) { profile in
            Button(L10n.tr("取消"), role: .cancel) {}
            Button(L10n.tr("删除"), role: .destructive) {
                for linked in linkedAIProfiles(for: profile) {
                    aiModels.delete(linked)
                }
                viewModel.deleteAccount(id: profile.id)
                deletingProfile = nil
            }
        } message: { profile in
            Text(linkedAIProfiles(for: profile).isEmpty
                ? L10n.format("将删除“%@”及其本地保存的 API Key。", profile.title)
                : L10n.format("将删除“%@”、API Key 及已接入的 Codex/Claude Code/Antigravity 连接。", profile.title))
        }
    }

    private func accountRow(_ profile: DeepSeekAccountProfile) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                AIVendorBadgeView(brand: .deepseek, size: 42)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text(profile.title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                        if let status = profile.status {
                            Text(status.isAvailable ? L10n.tr("可用") : L10n.tr("不可用"))
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 7).padding(.vertical, 2)
                                .background((status.isAvailable ? OneBoardColors.success : OneBoardColors.warning).opacity(0.12), in: Capsule())
                                .foregroundColor(status.isAvailable ? OneBoardColors.success : OneBoardColors.warning)
                        }
                    }
                    Text(profile.maskedKey).font(.caption.monospaced()).foregroundColor(SettingsPalette.muted)
                    HStack(spacing: 5) {
                        Text(L10n.tr("可用模型")).font(.system(size: 9.5)).foregroundColor(SettingsPalette.muted)
                        ForEach(["deepseek-flash", "deepseek-v4-pro"], id: \.self) { model in
                            Text(model)
                                .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                                .foregroundColor(FeaturePalette.accent)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1.5)
                                .background(FeaturePalette.accent.opacity(0.08), in: Capsule())
                        }
                    }
                    .padding(.top, 2)
                }
                Spacer(minLength: 8)
                if viewModel.refreshingAccountIDs.contains(profile.id) {
                    ProgressView().controlSize(.small)
                }
                Menu {
                    Button(L10n.tr("编辑")) { editingProfile = profile }
                    Divider()
                    Button(L10n.tr("删除账号"), role: .destructive) { deletingProfile = profile }
                } label: {
                    Image(systemName: "ellipsis")
                        .frame(width: InterfaceMetrics.controlHeight, height: InterfaceMetrics.controlHeight)
                }
                .menuStyle(.borderlessButton).fixedSize()
            }

            let localUsage = localUsageTotals(for: profile)

            if let status = profile.status, let primary = status.balanceInfos.first {
                AIUnifiedBalanceMetricsStrip(
                    balanceText: "\(primary.formatted(primary.totalBalance)) \(primary.currency)",
                    balanceAccent: status.isAvailable,
                    todayTokens: localUsage?.today.total,
                    totalTokens: localUsage?.total.total,
                    cacheHitTokens: localUsage?.total.cacheRead
                )

                HStack {
                    Spacer()
                    Text("\(profile.statusError == nil ? L10n.tr("更新于") : L10n.tr("上次成功")) \(status.fetchedAt.formatted(date: .omitted, time: .shortened))")
                }
                .font(.caption)
                .foregroundColor(SettingsPalette.muted)
            } else {
                AIUnifiedBalanceMetricsStrip(
                    balanceText: viewModel.refreshingAccountIDs.contains(profile.id) ? L10n.tr("读取中…") : L10n.tr("待刷新"),
                    balanceAccent: false,
                    todayTokens: localUsage?.today.total,
                    totalTokens: localUsage?.total.total,
                    cacheHitTokens: localUsage?.total.cacheRead
                )
            }
            if let error = profile.statusError {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundColor(OneBoardColors.warning).textSelection(.enabled)
            }
        }
    }

    /// 本地统计按账号 Key 直接聚合，不要求该账号已接入某个第三方模型。
    private func localUsageTotals(for account: DeepSeekAccountProfile) -> (today: AITokenTotals, total: AITokenTotals)? {
        guard let key = viewModel.apiKey(for: account.id) else { return nil }
        let synthetic = AIProviderProfile(
            client: .codex,
            kind: .custom,
            title: account.title,
            baseURL: "https://api.deepseek.com/v1",
            model: ""
        )
        let identity = AIUsageIdentity.make(profile: synthetic, key: key)
        guard let today = try? AIUsageStore.shared.totals(credentialID: identity, day: Date()),
              let total = try? AIUsageStore.shared.totals(credentialID: identity) else {
            return nil
        }
        return (today, total)
    }

    private func linkedAIProfiles(for account: DeepSeekAccountProfile) -> [AIProviderProfile] {
        guard let key = viewModel.apiKey(for: account.id) else { return [] }
        return linkedProfiles(key: key)
    }

    private func linkedProfiles(key: String) -> [AIProviderProfile] {
        aiModels.profiles.filter { profile in
            isDeepSeekProfile(profile) && aiModels.savedAPIKey(for: profile) == key
        }
    }

    private func isDeepSeekProfile(_ profile: AIProviderProfile) -> Bool {
        guard profile.kind == .custom else { return false }
        let host = URLComponents(string: profile.baseURL)?.host?.lowercased() ?? ""
        return host.contains("deepseek") || profile.presetID == "deepseek" || profile.quotaAPI == .deepseek
    }

}

struct DeepSeekAccountEditorView: View {
    let isNew: Bool
    let onSave: (String, String) -> Void
    let onCancel: () -> Void
    @State private var title: String
    @State private var apiKey = ""
    @State private var showsKey = false
    @FocusState private var titleFocused: Bool

    init(isNew: Bool, initialTitle: String, onSave: @escaping (String, String) -> Void, onCancel: @escaping () -> Void) {
        self.isNew = isNew
        self.onSave = onSave
        self.onCancel = onCancel
        _title = State(initialValue: initialTitle)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().opacity(0.6)
            VStack(alignment: .leading, spacing: 15) {
                fieldLabel(L10n.tr("账号名称（可选）"))
                TextField(L10n.tr("例如：个人 DeepSeek"), text: $title)
                    .textFieldStyle(.plain)
                    .focused($titleFocused)
                    .font(.system(size: 13))
                    .padding(.horizontal, 11)
                    .frame(height: 36)
                    .background(FeaturePalette.surface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(titleFocused ? FeaturePalette.accent.opacity(0.65) : FeaturePalette.border, lineWidth: 1))

                fieldLabel("API Key")
                HStack(spacing: 8) {
                    Group {
                        if showsKey { TextField("sk-…", text: $apiKey) } else { SecureField("sk-…", text: $apiKey) }
                    }
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .padding(.horizontal, 11)
                    .frame(height: 36)
                    .background(FeaturePalette.surface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(FeaturePalette.border, lineWidth: 1))

                    Button { showsKey.toggle() } label: {
                        Image(systemName: showsKey ? "eye.slash" : "eye")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.secondary)
                            .frame(width: 36, height: 36)
                            .background(FeaturePalette.surface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(FeaturePalette.border, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(showsKey ? L10n.tr("隐藏 API Key") : L10n.tr("显示 API Key"))
                }

                if !isNew {
                    Text(L10n.tr("留空则保持原 API Key"))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }

                Link(destination: URL(string: "https://platform.deepseek.com/api_keys")!) {
                    Label(L10n.tr("在 DeepSeek 开放平台获取 API Key"), systemImage: "arrow.up.right")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .buttonStyle(.plain)
                .foregroundStyle(FeaturePalette.accent)
            }
            .padding(22)

            Divider().opacity(0.6)
            HStack(spacing: 10) {
                Spacer()
                Button(L10n.tr("取消"), action: onCancel)
                    .buttonStyle(SettingsActionStyle())
                    .keyboardShortcut(.cancelAction)
                Button(L10n.tr("保存")) { onSave(title, apiKey) }
                    .buttonStyle(SettingsActionStyle(prominent: true))
                    .keyboardShortcut(.defaultAction)
                    .disabled(isNew && apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 14)
        }
        .frame(width: 500)
        .onAppear { if isNew { titleFocused = true } }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            AIVendorBadgeView(brand: .deepseek, size: 42)
            VStack(alignment: .leading, spacing: 3) {
                Text(isNew ? L10n.tr("添加 DeepSeek 账号") : L10n.tr("编辑 DeepSeek 账号"))
                    .font(.system(size: 17, weight: .semibold))
                Text(isNew ? L10n.tr("使用官方 API Key 接入 DeepSeek") : L10n.tr("更新账号名称或 API Key"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 18)
    }

    private func fieldLabel(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(.secondary)
    }
}
