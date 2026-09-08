import SwiftUI

struct CodexAccountSettingsView: View {
    @StateObject private var viewModel = CodexAccountViewModel.shared
    @State private var isAddingAccount = false
    @State private var editingProfile: CodexAccountProfile?
    @State private var deletingProfile: CodexAccountProfile?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(L10n.format("已保存 %@ 个账号 / 工作区", String(describing: viewModel.profiles.count))).font(.system(size: 13)).foregroundStyle(.secondary)
                Spacer()
                Button { isAddingAccount = true } label: { Label(L10n.tr("添加账号"), systemImage: "plus") }
                    .buttonStyle(SettingsActionStyle(prominent: true))
            }.padding(.horizontal, InterfaceMetrics.pageInset)
            SettingsForm {
                Section {
                    LabeledContent(L10n.tr("Codex 状态"), value: viewModel.isCodexRunning ? L10n.tr("正在运行") : L10n.tr("未运行"))
                    LabeledContent(L10n.tr("当前账号"), value: viewModel.activeProfile?.displayTitle ?? L10n.tr("尚未保存"))
                    LabeledContent(L10n.tr("登录凭据"), value: viewModel.hasCurrentAuthCache ? L10n.tr("已检测到") : L10n.tr("未检测到"))

                    if viewModel.activeProfile != nil {
                        Button(L10n.tr("更新当前账号凭据")) {
                            viewModel.refreshActiveAuthCache()
                        }
                        .disabled(!viewModel.hasCurrentAuthCache)
                    }
                } header: {
                    Text(L10n.tr("账号授权"))
                } footer: {
                    Text(L10n.tr("填写账号邮箱后打开 Codex 官方授权页。同一邮箱可添加多个工作区，分别保存凭据与额度。OneBoard 不会读取或保存密码和验证码。"))
                }

                Section {
                    if profilesAreEmpty {
                        Text(L10n.tr("还没有保存 Codex 账号"))
                            .foregroundColor(SettingsPalette.muted)
                    } else {
                        SettingsReorderList(items: viewModel.profiles, title: { $0.displayTitle }, onCommit: { viewModel.reorderAccounts($0) }, showsSeparators: true) { profile in
                            accountRow(profile)
                        }
                    }
                } header: {
                    HStack {
                        Text(L10n.tr("已保存账号"))
                        Spacer()
                        Button {
                            Task { await viewModel.refreshAllAccountStatuses() }
                        } label: {
                            Label(L10n.tr("刷新额度"), systemImage: "arrow.clockwise")
                        }
                        .buttonStyle(SettingsActionStyle())
                        .disabled(!viewModel.refreshingAccountIDs.isEmpty)
                    }
                } footer: {
                    Text(L10n.tr("点击切换后，OneBoard 会先退出 Codex，确认旧进程完全结束后替换认证缓存，再自动重新打开。"))
                }

                if let pendingProfile = viewModel.pendingProfile {
                    Section {
                        HStack {
                            ProgressView()
                                .controlSize(.small)
                            Text(L10n.format("正在切换到 %@", String(describing: pendingProfile.title)))
                            Spacer()
                        }
                    } header: {
                        Text(L10n.tr("正在切换"))
                    }
                }
            }

            if let statusMessage = viewModel.statusMessage {
                Text(statusMessage)
                    .font(.caption)
                    .foregroundColor(SettingsPalette.muted)
                    .padding(.horizontal)
            }
        }
        .onAppear {
            viewModel.refreshState()
            viewModel.refreshStatusesInBackground()
        }
        .sheet(isPresented: $isAddingAccount) {
            CodexOAuthAccountView(
                viewModel: viewModel,
                onClose: { isAddingAccount = false }
            )
        }
        .sheet(item: $editingProfile) { profile in
            CodexAccountEditorView(
                viewModel: CodexAccountEditorViewModel(profile: profile),
                onSave: { title in
                    viewModel.updateProfile(id: profile.id, title: title)
                    editingProfile = nil
                },
                onCancel: { editingProfile = nil }
            )
        }
        .alert(L10n.tr("删除 Codex 账号？"), isPresented: deleteAlertBinding, presenting: deletingProfile) { profile in
            Button(L10n.tr("取消"), role: .cancel) {}
            Button(L10n.tr("删除"), role: .destructive) {
                viewModel.deleteAccount(id: profile.id)
                deletingProfile = nil
            }
        } message: { profile in
            Text(L10n.format("将删除“%@”及其数据库登录凭据。仅切换账号时才会退出并重新打开 Codex。", String(describing: profile.title)))
        }
    }

    private var profilesAreEmpty: Bool {
        viewModel.profiles.isEmpty
    }

    private var deleteAlertBinding: Binding<Bool> {
        Binding(
            get: { deletingProfile != nil },
            set: { if !$0 { deletingProfile = nil } }
        )
    }

    private func accountRow(_ profile: CodexAccountProfile) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: viewModel.activeAccountID == profile.id ? "person.crop.circle.fill.badge.checkmark" : "person.crop.circle")
                    .font(.system(size: 23))
                    .frame(width: 44, height: 44)
                    .background(SettingsPalette.accent.opacity(0.07), in: RoundedRectangle(cornerRadius: 13))
                    .foregroundColor(viewModel.activeAccountID == profile.id ? OneBoardColors.success : SettingsPalette.muted)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text(profile.title).font(.system(size: 15, weight: .semibold))
                        if let planType = profile.planType, !planType.isEmpty {
                            Text(planType.uppercased())
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(SettingsPalette.accent.opacity(0.12), in: Capsule())
                                .foregroundColor(SettingsPalette.accent)
                        }
                    }
                    if let email = profile.email, email != profile.title {
                        Text(email)
                            .font(.caption)
                            .foregroundColor(SettingsPalette.muted)
                    }
                    Label(profile.workspaceLabel, systemImage: "building.2")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(SettingsPalette.accent)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(SettingsPalette.accent.opacity(0.07), in: RoundedRectangle(cornerRadius: 6))
                        .help(profile.accountID ?? L10n.tr("请在官方授权页面选择工作区"))
                    Text(L10n.format("凭据更新于 %@", String(describing: profile.updatedAt.formatted(date: .abbreviated, time: .shortened))))
                        .font(.caption)
                        .foregroundColor(SettingsPalette.muted)
                }

                Spacer()

                if viewModel.refreshingAccountIDs.contains(profile.id) {
                    ProgressView().controlSize(.small)
                } else if viewModel.pendingAccountID == profile.id {
                    Text(L10n.tr("切换中"))
                        .font(.caption)
                        .foregroundColor(SettingsPalette.accent)
                } else if viewModel.activeAccountID == profile.id {
                    Text(L10n.tr("当前"))
                        .font(.caption)
                        .foregroundColor(OneBoardColors.success)
                }

                Button(L10n.tr("切换")) {
                    Task { await viewModel.requestSwitch(id: profile.id) }
                }
                    .disabled(viewModel.activeAccountID == profile.id || viewModel.isSwitching)
                Button(L10n.tr("编辑")) { editingProfile = profile }
                    .disabled(viewModel.isSwitching)
                Button(role: .destructive) {
                    deletingProfile = profile
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.borderless)
                .disabled(viewModel.isSwitching)
            }

            if profile.status?.fiveHour == nil && profile.status?.weekly == nil {
                HStack(spacing: 8) {
                    Label(quotaPlaceholder(profile), systemImage: "chart.bar")
                        .font(.system(size: 12))
                        .foregroundStyle(SettingsPalette.muted)
                    Spacer()
                    Button(L10n.tr("刷新")) {
                        Task { await viewModel.refreshAccountStatus(id: profile.id) }
                    }
                    .buttonStyle(SettingsActionStyle())
                    .disabled(viewModel.refreshingAccountIDs.contains(profile.id))
                }
                .padding(12)
                .background(SettingsPalette.accent.opacity(0.035), in: RoundedRectangle(cornerRadius: 12))
            }

            if let status = profile.status {
                HStack(spacing: 18) {
                    if let window = status.fiveHour { usageMeter(title: L10n.tr("5 小时"), window: window) }
                    if let window = status.weekly { usageMeter(title: L10n.tr("每周"), window: window) }
                }

                HStack(spacing: 18) {
                    Label(subscriptionText(status.subscriptionActiveUntil), systemImage: "calendar")
                    Label(resetCreditText(status.resetCreditsAvailable), systemImage: "arrow.counterclockwise.circle")
                    Spacer()
                    Text("\(profile.statusError == nil ? L10n.tr("更新于") : L10n.tr("上次成功")) \(status.fetchedAt.formatted(date: .omitted, time: .shortened))")
                }
                .font(.caption)
                .foregroundColor(SettingsPalette.muted)
            }

            if let error = profile.statusError {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundColor(OneBoardColors.warning)
            }
        }
    }

    private func quotaPlaceholder(_ profile: CodexAccountProfile) -> String {
        if viewModel.refreshingAccountIDs.contains(profile.id) { return L10n.tr("正在读取额度…") }
        if profile.statusError != nil { return L10n.tr("额度读取失败，请重试") }
        if profile.status != nil { return L10n.tr("服务端未返回可展示的额度窗口") }
        return L10n.tr("尚未获取额度")
    }

    private func usageMeter(title: String, window: CodexUsageWindowSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).font(.caption.weight(.semibold))
                Spacer()
                Text(L10n.format("剩余 %@%", String(describing: window.remainingPercent)))
                    .font(.caption.monospacedDigit())
            }
            ProgressView(value: Double(window.remainingPercent), total: 100)
                .tint(SettingsPalette.accent)
            Text(window.resetAt.map { L10n.format("重置：%@", String(describing: $0.formatted(date: .abbreviated, time: .shortened))) } ?? "重置时间未知")
                .font(.caption2)
                .foregroundColor(SettingsPalette.muted)
        }
        .frame(maxWidth: .infinity)
        .padding(15)
        .background(SettingsPalette.accent.opacity(0.035), in: RoundedRectangle(cornerRadius: 12))
    }

    private func subscriptionText(_ date: Date?) -> String {
        guard let date else { return L10n.tr("订阅到期时间未知") }
        return L10n.format("订阅至 %@", String(describing: date.formatted(date: .abbreviated, time: .shortened)))
    }

    private func resetCreditText(_ count: Int?) -> String {
        count.map { L10n.format("剩余重置 %@ 次", String(describing: $0)) } ?? "重置次数未知"
    }
}
