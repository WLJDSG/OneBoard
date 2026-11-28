import AppKit
import SwiftUI

struct DeepSeekAccountSettingsView: View {
    @StateObject private var viewModel = DeepSeekAccountViewModel.shared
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
            emptySubtitle: "在「AI 服务」配置 DeepSeek 后会自动同步，也可点击右上角添加独立 API Key",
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
                Image(systemName: "creditcard.fill")
                    .font(.system(size: 19))
                    .frame(width: 44, height: 44)
                    .background(Color.cyan.opacity(0.1), in: RoundedRectangle(cornerRadius: InterfaceMetrics.cardRadius))
                    .foregroundStyle(Color.cyan)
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

            if let status = profile.status, !status.balanceInfos.isEmpty {
                LazyVGrid(columns: [GridItem(.flexible(minimum: 180), spacing: 14), GridItem(.flexible(minimum: 180), spacing: 14)],
                          alignment: .leading, spacing: 12) {
                    ForEach(status.balanceInfos) { info in balanceCard(info) }
                }
                HStack {
                    Spacer()
                    Text("\(profile.statusError == nil ? L10n.tr("更新于") : L10n.tr("上次成功")) \(status.fetchedAt.formatted(date: .omitted, time: .shortened))")
                }
                .font(.caption).foregroundColor(SettingsPalette.muted)
            } else {
                HStack {
                    Label(viewModel.refreshingAccountIDs.contains(profile.id) ? L10n.tr("正在读取额度…") : L10n.tr("尚未获取额度"), systemImage: "chart.bar")
                        .font(.system(size: 12)).foregroundStyle(SettingsPalette.muted)
                    Spacer()
                    Button(L10n.tr("刷新")) { Task { await viewModel.refreshAccountStatus(id: profile.id) } }
                        .buttonStyle(SettingsActionStyle())
                        .disabled(viewModel.refreshingAccountIDs.contains(profile.id))
                }
                .padding(12)
                .background(SettingsPalette.accent.opacity(0.035), in: RoundedRectangle(cornerRadius: 12))
            }
            if let error = profile.statusError {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundColor(OneBoardColors.warning).textSelection(.enabled)
            }
        }
    }

    private func balanceCard(_ info: DeepSeekBalanceInfo) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L10n.format("总余额（%@）", info.currency)).font(.caption.weight(.semibold)).foregroundColor(SettingsPalette.muted)
            Text(info.formatted(info.totalBalance))
                .font(.system(size: 22, weight: .semibold, design: .rounded)).monospacedDigit()
            HStack(spacing: 12) {
                Text(L10n.format("充值 %@", info.formatted(info.toppedUpBalance)))
                Text(L10n.format("赠送 %@", info.formatted(info.grantedBalance)))
            }
            .font(.caption2.monospacedDigit()).foregroundColor(SettingsPalette.muted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(SettingsPalette.accent.opacity(0.035), in: RoundedRectangle(cornerRadius: 12))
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
