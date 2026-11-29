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
                editingProfile = nil
                Task { await viewModel.updateAccount(id: profile.id, title: title, apiKey: key.isEmpty ? nil : key) }
            } onCancel: { editingProfile = nil }
        }
        .alert(L10n.tr("删除 DeepSeek 账号？"), isPresented: Binding(
            get: { deletingProfile != nil },
            set: { if !$0 { deletingProfile = nil } }
        ), presenting: deletingProfile) { profile in
            Button(L10n.tr("取消"), role: .cancel) {}
            Button(L10n.tr("删除"), role: .destructive) {
                viewModel.deleteAccount(id: profile.id)
                deletingProfile = nil
            }
        } message: { profile in
            Text(L10n.format("将删除“%@”及其本地保存的 API Key。", profile.title))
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
                }
                Spacer(minLength: 8)
                if viewModel.refreshingAccountIDs.contains(profile.id) {
                    ProgressView().controlSize(.small)
                }
                Menu {
                    Button(L10n.tr("刷新额度")) { Task { await viewModel.refreshAccountStatus(id: profile.id) } }
                    Button(L10n.tr("编辑")) { editingProfile = profile }
                    Divider()
                    Button(L10n.tr("删除账号"), role: .destructive) { deletingProfile = profile }
                } label: {
                    Image(systemName: "ellipsis")
                        .frame(width: InterfaceMetrics.controlHeight, height: InterfaceMetrics.controlHeight)
                }
                .menuStyle(.borderlessButton).fixedSize()
            }

            let matchedProfiles = linkedAIProfiles(for: profile)
            let totalToday: Int64 = matchedProfiles.reduce(0) { $0 + (usageViewModel.localToday[$1.id]?.total ?? 0) }
            let totalAll: Int64 = matchedProfiles.reduce(0) { $0 + (usageViewModel.localTotal[$1.id]?.total ?? 0) }
            let totalCache: Int64 = matchedProfiles.reduce(0) { $0 + (usageViewModel.localTotal[$1.id]?.cacheRead ?? 0) }

            if let status = profile.status, let primary = status.balanceInfos.first {
                AIUnifiedBalanceMetricsStrip(
                    balanceText: "\(primary.formatted(primary.totalBalance)) \(primary.currency)",
                    balanceAccent: status.isAvailable,
                    todayTokens: matchedProfiles.isEmpty ? nil : totalToday,
                    totalTokens: matchedProfiles.isEmpty ? nil : totalAll,
                    cacheHitTokens: matchedProfiles.isEmpty ? nil : totalCache
                )

                HStack(spacing: 12) {
                    Text(L10n.format("充值 %@ · 赠送 %@", primary.formatted(primary.toppedUpBalance), primary.formatted(primary.grantedBalance)))
                        .monospacedDigit()
                    if !matchedProfiles.isEmpty {
                        Text("·")
                        Text(L10n.format("已接入：%@", matchedProfiles.map(\.client.title).joined(separator: "、")))
                    }
                    Spacer()
                    Text("\(profile.statusError == nil ? L10n.tr("更新于") : L10n.tr("上次成功")) \(status.fetchedAt.formatted(date: .omitted, time: .shortened))")
                }
                .font(.caption)
                .foregroundColor(SettingsPalette.muted)
            } else {
                AIUnifiedBalanceMetricsStrip(
                    balanceText: viewModel.refreshingAccountIDs.contains(profile.id) ? L10n.tr("读取中…") : L10n.tr("待刷新"),
                    balanceAccent: false,
                    todayTokens: matchedProfiles.isEmpty ? nil : totalToday,
                    totalTokens: matchedProfiles.isEmpty ? nil : totalAll,
                    cacheHitTokens: matchedProfiles.isEmpty ? nil : totalCache
                )
            }
            if let error = profile.statusError {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundColor(OneBoardColors.warning).textSelection(.enabled)
            }
        }
    }

    private func linkedAIProfiles(for account: DeepSeekAccountProfile) -> [AIProviderProfile] {
        let key = viewModel.apiKey(for: account.id)
        return aiModels.profiles.filter { profile in
            guard profile.kind == .custom else { return false }
            let host = URLComponents(string: profile.baseURL)?.host?.lowercased() ?? ""
            let isDeepSeek = host.contains("deepseek") || profile.presetID == "deepseek"
            guard isDeepSeek else { return false }
            if let key, let profileKey = aiModels.savedAPIKey(for: profile), profileKey == key {
                return true
            }
            return profile.title.localizedCaseInsensitiveCompare(account.title) == .orderedSame
        }
    }
}

struct DeepSeekAccountEditorView: View {
    let isNew: Bool
    let onSave: (String, String) -> Void
    let onCancel: () -> Void
    @State private var title: String
    @State private var apiKey = ""
    @State private var showsKey = false

    init(isNew: Bool, initialTitle: String, onSave: @escaping (String, String) -> Void, onCancel: @escaping () -> Void) {
        self.isNew = isNew
        self.onSave = onSave
        self.onCancel = onCancel
        _title = State(initialValue: initialTitle)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(isNew ? L10n.tr("添加 DeepSeek 账号") : L10n.tr("编辑 DeepSeek 账号")).font(.headline)
            TextField(L10n.tr("账号名称（可选）"), text: $title)
            HStack {
                Group {
                    if showsKey { TextField("sk-…", text: $apiKey) } else { SecureField("sk-…", text: $apiKey) }
                }
                Button { showsKey.toggle() } label: { Image(systemName: showsKey ? "eye.slash" : "eye") }
                    .buttonStyle(.borderless)
            }
            if !isNew {
                Text(L10n.tr("留空则保持原 API Key")).font(.caption).foregroundStyle(.secondary)
            }
            Link(L10n.tr("在 DeepSeek 开放平台获取 API Key"), destination: URL(string: "https://platform.deepseek.com/api_keys")!)
                .font(.caption)
            HStack {
                Spacer()
                Button(L10n.tr("取消"), action: onCancel)
                Button(L10n.tr("保存")) { onSave(title, apiKey) }
                    .buttonStyle(SettingsActionStyle(prominent: true))
                    .disabled(isNew && apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .textFieldStyle(.roundedBorder)
        .padding(22)
        .frame(width: 380)
    }
}
