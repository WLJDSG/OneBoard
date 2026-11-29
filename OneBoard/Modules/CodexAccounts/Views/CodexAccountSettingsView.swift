import SwiftUI

struct CodexAccountSettingsView: View {
    @StateObject private var viewModel = CodexAccountViewModel.shared
    @State private var editingProfile: CodexAccountProfile?
    @State private var deletingProfile: CodexAccountProfile?

    var body: some View {
        AccountSettingsPageTemplate(
            accountCount: viewModel.profiles.count,
            addDisabled: viewModel.isAuthorizing,
            onAdd: { Task { _ = await viewModel.authorizeAccount() } },
            authBanner: viewModel.isAuthorizing ? AccountAuthBannerState(
                title: L10n.tr("等待浏览器授权…"),
                cancelTitle: L10n.tr("取消授权"),
                authorizationURL: viewModel.authorizationURL,
                onCancel: { viewModel.cancelAuthorization() }
            ) : nil,
            pendingMessage: viewModel.pendingProfile.map {
                L10n.format("正在切换到 %@", String(describing: $0.title))
            },
            statusMessage: viewModel.statusMessage,
            emptyTitle: "还没有保存 Codex 账号",
            emptyIcon: "person.crop.circle.badge.plus",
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
                let personal = viewModel.profiles.filter(\.isPersonalWorkspace)
                let organization = viewModel.profiles.filter { !$0.isPersonalWorkspace }

                VStack(alignment: .leading, spacing: 14) {
                    if !personal.isEmpty {
                        sectionHeader(L10n.tr("个人账号"), count: personal.count, symbol: "person.fill", tint: SettingsPalette.accent)
                        SettingsCard {
                            VStack(spacing: 0) {
                                ForEach(Array(personal.enumerated()), id: \.element.id) { index, profile in
                                    if index > 0 { Divider().opacity(0.45).padding(.horizontal, 16) }
                                    accountRow(profile)
                                        .padding(16)
                                }
                            }
                        }
                    }

                    if !organization.isEmpty {
                        sectionHeader(L10n.tr("团队与组织账号"), count: organization.count, symbol: "building.2.fill", tint: .indigo)
                        SettingsCard {
                            VStack(spacing: 0) {
                                ForEach(Array(organization.enumerated()), id: \.element.id) { index, profile in
                                    if index > 0 { Divider().opacity(0.45).padding(.horizontal, 16) }
                                    accountRow(profile)
                                        .padding(16)
                                }
                            }
                        }
                    }
                }
            }
        )
        .onAppear {
            viewModel.refreshState()
            viewModel.refreshStatusesInBackground()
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
                AIVendorBadgeView(brand: .codex, size: 42)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(profile.title).font(.system(size: 15, weight: .semibold))
                            .lineLimit(1).help(profile.title)
                        AIWorkspaceRoleBadge(isPersonal: profile.isPersonalWorkspace, workspaceLabel: profile.workspaceKindLabel)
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
                            .lineLimit(1).help(email)
                    }
                    if let workspaceID = profile.accountID {
                        Text(L10n.format("工作区 ID：%@", String(workspaceID.prefix(12))))
                            .font(.caption2.monospaced())
                            .foregroundColor(SettingsPalette.muted)
                            .help(workspaceID)
                    }
                    Text(L10n.format("凭据更新于 %@", String(describing: profile.updatedAt.formatted(date: .abbreviated, time: .shortened))))
                        .font(.caption)
                        .foregroundColor(SettingsPalette.muted)
                }.layoutPriority(1)

                Spacer(minLength: 8)

                if viewModel.refreshingAccountIDs.contains(profile.id) {
                    ProgressView().controlSize(.small)
                } else if viewModel.pendingAccountID == profile.id {
                    Text(L10n.tr("切换中"))
                        .font(.caption)
                        .foregroundColor(SettingsPalette.accent)
                } else if viewModel.activeAccountID == profile.id {
                    Label(L10n.tr("当前"), systemImage: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(SettingsPalette.teal)
                } else {
                    Button(L10n.tr("切换")) {
                        Task { await viewModel.requestSwitch(id: profile.id) }
                    }
                    .disabled(viewModel.isSwitching)
                }
                Menu {
                    if viewModel.activeAccountID == profile.id && viewModel.hasCurrentAuthCache {
                        Button(L10n.tr("更新当前账号凭据")) { viewModel.refreshActiveAuthCache() }
                    }
                    Button(L10n.tr("编辑")) { editingProfile = profile }
                    Divider()
                    Button(L10n.tr("删除账号"), role: .destructive) { deletingProfile = profile }
                } label: {
                    Image(systemName: "ellipsis")
                        .frame(width: InterfaceMetrics.controlHeight, height: InterfaceMetrics.controlHeight)
                }
                .menuStyle(.borderlessButton).fixedSize()
                .help(L10n.tr("更多操作"))
                .accessibilityLabel("\(profile.displayTitle) \(L10n.tr("更多操作"))")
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
                    if let window = status.fiveHour { usageMeter(window) }
                    if let window = status.weekly { usageMeter(window) }
                }

                HStack(spacing: 18) {
                    if let until = status.subscriptionActiveUntil {
                        Label(subscriptionText(until), systemImage: "calendar")
                    }
                    if let credits = status.resetCreditsAvailable, credits > 0 {
                        Label(resetCreditText(credits), systemImage: "arrow.counterclockwise.circle")
                    }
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

    private func usageMeter(_ window: CodexUsageWindowSnapshot) -> some View {
        AIUnifiedQuotaBarRow(
            label: QuotaWindowDuration.label(minutes: window.windowMinutes),
            percent: window.remainingPercent,
            resetAt: window.resetAt,
            resetPrefix: L10n.tr("重置")
        )
        .padding(14)
        .background(SettingsPalette.accent.opacity(0.035), in: RoundedRectangle(cornerRadius: 12))
    }

    private func sectionHeader(_ title: String, count: Int, symbol: String, tint: Color) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(tint)
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
            Text("\(count)")
                .font(.system(size: 10, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color.primary.opacity(0.05), in: Capsule())
            Spacer()
        }
        .padding(.horizontal, 4)
    }

    private func subscriptionText(_ date: Date?) -> String {
        guard let date else { return L10n.tr("订阅到期时间未知") }
        return L10n.format("订阅至 %@", String(describing: date.formatted(date: .abbreviated, time: .shortened)))
    }

    private func resetCreditText(_ count: Int?) -> String {
        count.map { L10n.format("剩余重置 %@ 次", String(describing: $0)) } ?? "重置次数未知"
    }
}
