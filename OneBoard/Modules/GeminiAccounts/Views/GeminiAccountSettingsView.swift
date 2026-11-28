import SwiftUI

struct GeminiAccountSettingsView: View {
    @StateObject private var viewModel = GeminiAccountViewModel.shared
    @State private var editingProfile: GeminiAccountProfile?
    @State private var deletingProfile: GeminiAccountProfile?

    var body: some View {
        AccountSettingsPageTemplate(
            accountCount: viewModel.profiles.count,
            addDisabled: viewModel.isLoggingInAntigravityCLI || viewModel.isInstallingAntigravityCLI,
            onAdd: { Task { _ = await viewModel.addAccountWithAntigravityCLI() } },
            authBanner: activeAuthBanner,
            errorMessage: viewModel.antigravityStatusError,
            statusMessage: viewModel.statusMessage,
            emptyTitle: "还没有保存 Gemini 账号",
            emptyIcon: "sparkles",
            extraActions: {
                if viewModel.isAntigravityCLIInstalled && !viewModel.hasImportedLocalAntigravityAccount {
                    Button {
                        Task { _ = await viewModel.importLocalAntigravityAccount() }
                    } label: {
                        Label(L10n.tr("导入本机 Antigravity"), systemImage: "square.and.arrow.down")
                    }
                    .buttonStyle(SettingsActionStyle())
                    .disabled(viewModel.isLoggingInAntigravityCLI || viewModel.isRefreshingAntigravityQuota)
                }
                if viewModel.hasLocalCLICredentials {
                    Button {
                        Task { await viewModel.importLocalCLIAccount() }
                    } label: {
                        Label(L10n.tr("导入本机凭据"), systemImage: "square.and.arrow.down")
                    }
                    .buttonStyle(SettingsActionStyle())
                    .disabled(viewModel.isAuthorizing || viewModel.isSwitching)
                }
                if !viewModel.profiles.isEmpty {
                    Button {
                        Task { await viewModel.refreshAllAccountStatuses() }
                    } label: {
                        Label(L10n.tr("刷新额度"), systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(SettingsActionStyle())
                    .disabled(!viewModel.refreshingAccountIDs.isEmpty || viewModel.isRefreshingAntigravityQuota)
                }
            },
            listContent: {
                SettingsReorderList(
                    items: viewModel.profiles,
                    title: { $0.displayTitle },
                    onCommit: { viewModel.reorderAccounts($0) },
                    showsSeparators: true
                ) { profile in
                    accountRow(profile)
                }
            }
        )
        .onAppear {
            viewModel.refreshState()
            if viewModel.profiles.isEmpty && viewModel.isAntigravityCLIInstalled {
                Task { _ = await viewModel.importLocalAntigravityAccount(silentIfUnauthenticated: true) }
            } else {
                viewModel.refreshStatusesInBackground()
            }
        }
        .sheet(item: $editingProfile) { profile in
            GeminiAccountEditorView(
                initialTitle: profile.title,
                initialProjectID: profile.projectID ?? "",
                onSave: { title, projectID in
                    viewModel.updateProfile(id: profile.id, title: title, projectID: projectID)
                    editingProfile = nil
                },
                onCancel: { editingProfile = nil }
            )
        }
        .alert(L10n.tr("删除 Gemini 账号？"), isPresented: deleteAlertBinding, presenting: deletingProfile) { profile in
            Button(L10n.tr("取消"), role: .cancel) {}
            Button(L10n.tr("删除"), role: .destructive) {
                viewModel.deleteAccount(id: profile.id)
                deletingProfile = nil
            }
        } message: { profile in
            Text(L10n.format("将删除“%@”及其本地登录凭据。", String(describing: profile.title)))
        }
    }

    private var activeAuthBanner: AccountAuthBannerState? {
        if viewModel.isInstallingAntigravityCLI {
            return AccountAuthBannerState(title: L10n.tr("正在安装官方 Antigravity CLI…"))
        }
        if viewModel.isLoggingInAntigravityCLI {
            return AccountAuthBannerState(
                title: L10n.tr("请在浏览器完成授权，并将页面显示的授权码粘贴到下方提交（60 秒内）"),
                cancelTitle: L10n.tr("取消登录"),
                authorizationURL: viewModel.antigravityAuthorizationURL,
                onCancel: { viewModel.cancelAntigravityLogin() },
                codePlaceholder: L10n.tr("粘贴授权码"),
                codeSubmitTitle: L10n.tr("提交授权码"),
                onSubmitCode: { viewModel.submitAntigravityAuthCode($0) }
            )
        }
        return nil
    }

    private var deleteAlertBinding: Binding<Bool> {
        Binding(
            get: { deletingProfile != nil },
            set: { if !$0 { deletingProfile = nil } }
        )
    }

    private func accountRow(_ profile: GeminiAccountProfile) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: viewModel.activeAccountID == profile.id ? "sparkles" : "person.crop.circle")
                    .font(.system(size: 21))
                    .frame(width: 44, height: 44)
                    .background(SettingsPalette.accent.opacity(0.07), in: RoundedRectangle(cornerRadius: InterfaceMetrics.cardRadius))
                    .foregroundColor(viewModel.activeAccountID == profile.id ? OneBoardColors.success : SettingsPalette.accent)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text(profile.title)
                            .font(.system(size: 15, weight: .semibold))
                            .lineLimit(1)
                            .help(profile.title)
                        if let tier = profile.tierBadgeText {
                            Text(tier)
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(SettingsPalette.accent.opacity(0.12), in: Capsule())
                                .foregroundColor(SettingsPalette.accent)
                        }
                    }
                    if profile.email.caseInsensitiveCompare(profile.title) != .orderedSame {
                        Text(profile.email)
                            .font(.caption)
                            .foregroundColor(SettingsPalette.muted)
                            .lineLimit(1)
                            .help(profile.email)
                    }
                    if let projectID = profile.projectID {
                        Label(projectID, systemImage: "cloud")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(SettingsPalette.accent)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(SettingsPalette.accent.opacity(0.07), in: RoundedRectangle(cornerRadius: 6))
                            .lineLimit(1)
                            .help(projectID)
                    }
                    Text(L10n.format("凭据更新于 %@", String(describing: profile.updatedAt.formatted(date: .abbreviated, time: .shortened))))
                        .font(.caption)
                        .foregroundColor(SettingsPalette.muted)
                }
                .layoutPriority(1)

                Spacer(minLength: 8)

                if viewModel.refreshingAccountIDs.contains(profile.id) {
                    ProgressView().controlSize(.small)
                } else if viewModel.activeAccountID == profile.id {
                    Label(L10n.tr("当前"), systemImage: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(SettingsPalette.teal)
                } else if profile.agyHomePath == nil {
                    Button(L10n.tr("切换")) {
                        Task { _ = await viewModel.switchAccount(id: profile.id) }
                    }
                    .disabled(viewModel.isSwitching)
                }

                Menu {
                    Button(L10n.tr("刷新额度")) {
                        Task { await viewModel.refreshAccountStatus(id: profile.id) }
                    }
                    Button(L10n.tr("编辑")) { editingProfile = profile }
                    Button(L10n.tr("重新登录")) {
                        Task { _ = await viewModel.reloginAccount(id: profile.id) }
                    }
                    Divider()
                    Button(L10n.tr("删除账号"), role: .destructive) { deletingProfile = profile }
                } label: {
                    Image(systemName: "ellipsis")
                        .frame(width: InterfaceMetrics.controlHeight, height: InterfaceMetrics.controlHeight)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help(L10n.tr("更多操作"))
                .accessibilityLabel("\(profile.displayTitle) \(L10n.tr("更多操作"))")
                .disabled(viewModel.isSwitching)
            }

            let columns = [
                GridItem(.flexible(minimum: 180), spacing: 14),
                GridItem(.flexible(minimum: 180), spacing: 14),
            ]
            let usesSharedAntigravityQuota = profile.agyHomePath == nil
                && (profile.status?.buckets.isEmpty ?? true)
                && profile.id == viewModel.primaryQuotaAccountID
                && !(viewModel.antigravityQuota?.buckets.isEmpty ?? true)

            if let status = profile.status,
               let agyBuckets = status.antigravityBuckets,
               !agyBuckets.isEmpty {
                LazyVGrid(columns: columns, alignment: .leading, spacing: 12) {
                    ForEach(agyBuckets) { bucket in
                        antigravityBucketMeter(bucket)
                    }
                }

                HStack(spacing: 14) {
                    Spacer()
                    Text("\(profile.statusError == nil ? L10n.tr("更新于") : L10n.tr("上次成功")) \(status.fetchedAt.formatted(date: .omitted, time: .shortened))")
                }
                .font(.caption)
                .foregroundColor(SettingsPalette.muted)
            } else if let status = profile.status, !status.buckets.isEmpty {
                LazyVGrid(columns: columns, alignment: .leading, spacing: 12) {
                    ForEach(status.buckets) { bucket in
                        quotaBucketMeter(bucket)
                    }
                }

                HStack(spacing: 14) {
                    if let tier = status.tierName, !tier.isEmpty {
                        Label(tier, systemImage: "checkmark.seal")
                    }
                    Spacer()
                    Text("\(profile.statusError == nil ? L10n.tr("更新于") : L10n.tr("上次成功")) \(status.fetchedAt.formatted(date: .omitted, time: .shortened))")
                }
                .font(.caption)
                .foregroundColor(SettingsPalette.muted)
            } else if usesSharedAntigravityQuota, let agyQuota = viewModel.antigravityQuota {
                LazyVGrid(columns: columns, alignment: .leading, spacing: 12) {
                    ForEach(agyQuota.buckets) { bucket in
                        antigravityBucketMeter(bucket)
                    }
                }

                HStack(spacing: 14) {
                    Spacer()
                    Text("\(L10n.tr("更新于")) \(agyQuota.fetchedAt.formatted(date: .omitted, time: .shortened))")
                }
                .font(.caption)
                .foregroundColor(SettingsPalette.muted)
            } else {
                HStack(spacing: 8) {
                    Label(quotaPlaceholder(profile), systemImage: "chart.bar")
                        .font(.system(size: 12))
                        .foregroundStyle(SettingsPalette.muted)
                    Spacer()
                    Button(L10n.tr("刷新")) {
                        Task { await viewModel.refreshAccountStatus(id: profile.id) }
                    }
                    .buttonStyle(SettingsActionStyle())
                    .disabled(viewModel.refreshingAccountIDs.contains(profile.id) || viewModel.isRefreshingAntigravityQuota)
                }
                .padding(12)
                .background(SettingsPalette.accent.opacity(0.035), in: RoundedRectangle(cornerRadius: 12))

                if let error = visibleAccountError(for: profile) {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundColor(OneBoardColors.warning)
                        .textSelection(.enabled)
                }
            }
        }
    }

    private func visibleAccountError(for profile: GeminiAccountProfile) -> String? {
        if profile.agyHomePath == nil,
           profile.id == viewModel.primaryQuotaAccountID,
           let agyError = viewModel.antigravityStatusError {
            return agyError
        }
        guard let error = profile.statusError,
              !error.contains("UNSUPPORTED_CLIENT"),
              !error.contains("HTTP 403") else {
            return nil
        }
        return error
    }

    private func quotaPlaceholder(_ profile: GeminiAccountProfile) -> String {
        if viewModel.refreshingAccountIDs.contains(profile.id)
            || (profile.id == viewModel.primaryQuotaAccountID && viewModel.isRefreshingAntigravityQuota) {
            return L10n.tr("正在读取额度…")
        }
        if let error = profile.statusError, !error.contains("UNSUPPORTED_CLIENT"), !error.contains("HTTP 403") {
            return L10n.tr("额度读取失败，请重试")
        }
        return L10n.tr("尚未获取额度")
    }

    private func antigravityBucketMeter(_ bucket: AntigravityQuotaBucket) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(bucket.displayTitle)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                    .help(bucket.detail ?? bucket.id)
                Spacer()
                if bucket.isDisabled {
                    Text(L10n.tr("受周额度限制"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text(L10n.format("剩余 %@%", String(describing: bucket.remainingPercent)))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(bucket.remainingPercent <= 20 ? OneBoardColors.warning : .primary)
                }
            }
            if bucket.isDisabled {
                ProgressView(value: 0, total: 100)
                    .tint(.secondary.opacity(0.4))
                Text(L10n.tr("周额度耗尽，当前暂不可用"))
                    .font(.caption2)
                    .foregroundColor(SettingsPalette.muted)
            } else {
                ProgressView(value: Double(bucket.remainingPercent), total: 100)
                    .tint(bucket.remainingPercent <= 20 ? OneBoardColors.warning : SettingsPalette.accent)
                Text(bucket.resetAt.map { L10n.format("重置：%@", String(describing: $0.formatted(date: .abbreviated, time: .shortened))) } ?? L10n.tr("重置时间未知"))
                    .font(.caption2)
                    .foregroundColor(SettingsPalette.muted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(SettingsPalette.accent.opacity(0.035), in: RoundedRectangle(cornerRadius: 12))
    }

    private func quotaBucketMeter(_ bucket: GeminiQuotaBucketSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(bucket.displayModelName)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                    .help(bucket.modelID)
                Spacer()
                Text(L10n.format("剩余 %@%", String(describing: bucket.remainingPercent)))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(bucket.remainingPercent <= 20 ? OneBoardColors.warning : .primary)
            }
            ProgressView(value: Double(bucket.remainingPercent), total: 100)
                .tint(bucket.remainingPercent <= 20 ? OneBoardColors.warning : SettingsPalette.accent)
            Text(bucket.resetAt.map { L10n.format("重置：%@", String(describing: $0.formatted(date: .abbreviated, time: .shortened))) } ?? L10n.tr("重置时间未知"))
                .font(.caption2)
                .foregroundColor(SettingsPalette.muted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(SettingsPalette.accent.opacity(0.035), in: RoundedRectangle(cornerRadius: 12))
    }
}
