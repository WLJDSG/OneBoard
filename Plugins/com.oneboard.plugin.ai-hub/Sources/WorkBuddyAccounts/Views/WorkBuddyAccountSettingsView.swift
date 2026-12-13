import SwiftUI

struct WorkBuddyAccountSettingsView: View {
    @StateObject private var viewModel = WorkBuddyAccountViewModel.shared
    @State private var editingProfile: WorkBuddyAccountProfile?
    @State private var deletingProfile: WorkBuddyAccountProfile?
    @State private var editTitle = ""

    var body: some View {
        AccountSettingsPageTemplate(
            accountCount: viewModel.profiles.count,
            addDisabled: viewModel.isDeviceLoggingIn || viewModel.isAdding,
            onAdd: {
                Task { _ = await viewModel.addAccountWithDeviceLogin() }
            },
            authBanner: activeAuthBanner,
            statusMessage: nil,
            emptyTitle: L10n.tr("还没有保存 WorkBuddy 账号"),
            emptySubtitle: L10n.tr("点击右上角“添加账号”，通过官方网页登录后即可查看订阅与积分额度并开启每日自动签到。"),
            emptyIcon: "person.badge.key",
            extraActions: {
                Toggle(L10n.tr("每日自动签到 (+100 积分)"), isOn: $viewModel.autoCheckinEnabled)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .font(.system(size: 12))
                if !viewModel.profiles.isEmpty {
                    Button {
                        Task { await viewModel.refreshAllStatuses() }
                    } label: {
                        Label(L10n.tr("刷新额度"), systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(SettingsActionStyle())
                    .disabled(!viewModel.checkingInIDs.isEmpty)
                    Button {
                        Task { await viewModel.manualCheckInAll() }
                    } label: {
                        Label(L10n.tr("立即签到"), systemImage: "checkmark.seal")
                    }
                    .buttonStyle(SettingsActionStyle())
                    .disabled(!viewModel.checkingInIDs.isEmpty)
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
            if !viewModel.profiles.isEmpty {
                Task { await viewModel.refreshAllStatuses() }
            }
        }
        .overlay(alignment: .top) {
            if let toast = viewModel.toastMessage, !toast.isEmpty {
                Text(toast)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Color.black.opacity(0.78), in: Capsule())
                    .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
                    .padding(.top, 8)
                    .transition(.opacity.combined(with: .move(edge: .top)))
                    .animation(.easeOut(duration: 0.2), value: viewModel.toastMessage)
            }
        }
        .sheet(item: $editingProfile) { profile in
            VStack(alignment: .leading, spacing: 16) {
                Text(L10n.tr("编辑 WorkBuddy 账号"))
                    .font(.headline)
                TextField(L10n.tr("账号名称"), text: $editTitle)
                    .textFieldStyle(.roundedBorder)
                HStack {
                    Spacer()
                    Button(L10n.tr("取消")) { editingProfile = nil }
                    Button(L10n.tr("保存")) {
                        viewModel.updateProfile(id: profile.id, title: editTitle)
                        editingProfile = nil
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
            .padding(20)
            .frame(width: 360)
        }
        .alert(L10n.tr("删除 WorkBuddy 账号？"), isPresented: deleteAlertBinding, presenting: deletingProfile) { profile in
            Button(L10n.tr("取消"), role: .cancel) {}
            Button(L10n.tr("删除"), role: .destructive) {
                viewModel.deleteAccount(id: profile.id)
                deletingProfile = nil
            }
        } message: { profile in
            Text(L10n.format("将删除“%@”及其保存的登录凭证。", profile.displayTitle))
        }
    }

    private var activeAuthBanner: AccountAuthBannerState? {
        guard viewModel.isDeviceLoggingIn else { return nil }
        return AccountAuthBannerState(
            title: viewModel.deviceLoginMessage ?? L10n.tr("请在浏览器中完成 WorkBuddy 账号登录，完成后将自动保存"),
            cancelTitle: L10n.tr("取消登录"),
            authorizationURL: viewModel.deviceLoginURL,
            onCancel: { viewModel.cancelDeviceLogin() }
        )
    }

    private var deleteAlertBinding: Binding<Bool> {
        Binding(
            get: { deletingProfile != nil },
            set: { if !$0 { deletingProfile = nil } }
        )
    }

    private func accountRow(_ profile: WorkBuddyAccountProfile) -> some View {
        let status = profile.checkinStatus
        let checkedInToday = status?.todayCheckedIn == true
        let subscriptionPackages = profile.quotaSnapshot?.subscriptionPackages ?? []
        let fixedRemaining = profile.quotaSnapshot?.fixedRemainingCredits
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                avatarView(for: profile)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(profile.displayTitle)
                            .font(.system(size: 15, weight: .semibold))
                            .lineLimit(1)
                        if let plan = profile.planName ?? profile.enterpriseName {
                            Text(plan)
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(SettingsPalette.accent.opacity(0.12), in: Capsule())
                                .foregroundStyle(SettingsPalette.accent)
                        }
                        if let status {
                            Text(checkedInToday
                                ? L10n.format("今日已签 +%@", String(status.todayCredit))
                                : L10n.tr("今日待签到"))
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(
                                    (checkedInToday ? SettingsPalette.teal : OneBoardColors.warning).opacity(0.12),
                                    in: Capsule()
                                )
                                .foregroundStyle(checkedInToday ? SettingsPalette.teal : OneBoardColors.warning)
                        }
                    }
                    HStack(spacing: 10) {
                        if let email = profile.email,
                           email.caseInsensitiveCompare(profile.displayTitle) != .orderedSame {
                            Text(email)
                        }
                        if let status {
                            Text(L10n.format("连续签到 %@ 天", String(status.streakDays)))
                            if let total = status.totalCredits {
                                Text(L10n.format("签到累计 %@ 积分", String(total)))
                            }
                        } else if subscriptionPackages.isEmpty && fixedRemaining == nil {
                            Text(L10n.tr("已保存登录凭证"))
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(SettingsPalette.muted)
                }
                Spacer(minLength: 8)

                if viewModel.checkingInIDs.contains(profile.id) {
                    ProgressView().controlSize(.small)
                } else if viewModel.activeAccountID == profile.id {
                    Label(L10n.tr("当前"), systemImage: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(SettingsPalette.teal)
                }

                Menu {
                    Button(L10n.tr("立即签到")) {
                        Task { await viewModel.checkInAccount(id: profile.id) }
                    }
                    Button(L10n.tr("刷新额度与状态")) {
                        Task { await viewModel.refreshStatus(id: profile.id) }
                    }
                    Button(L10n.tr("编辑")) {
                        editTitle = profile.title
                        editingProfile = profile
                    }
                    Divider()
                    Button(L10n.tr("删除账号"), role: .destructive) { deletingProfile = profile }
                } label: {
                    Image(systemName: "ellipsis")
                        .frame(width: InterfaceMetrics.controlHeight, height: InterfaceMetrics.controlHeight)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }

            if !subscriptionPackages.isEmpty || fixedRemaining != nil {
                HStack(spacing: 10) {
                    ForEach(subscriptionPackages) { pkg in
                        quotaPackageTile(pkg)
                    }
                    if let fixedRemaining {
                        fixedCreditTile(remaining: fixedRemaining)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            if let error = profile.statusError {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(OneBoardColors.warning)
            }
        }
    }

    @ViewBuilder
    private func avatarView(for profile: WorkBuddyAccountProfile) -> some View {
        if let raw = profile.avatarURL, let url = URL(string: raw) {
            AsyncImage(url: url) { phase in
                if case let .success(image) = phase {
                    image
                        .resizable()
                        .scaledToFill()
                        .frame(width: 42, height: 42)
                        .clipShape(Circle())
                } else {
                    AIVendorBadgeView(brand: .workbuddy, size: 42)
                }
            }
        } else {
            AIVendorBadgeView(brand: .workbuddy, size: 42)
        }
    }

    private func fixedCreditTile(remaining: Double) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "sparkles")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(SettingsPalette.accent)
                .frame(width: 34, height: 34)
                .background(SettingsPalette.accent.opacity(0.12), in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.tr("固定积分"))
                    .font(.system(size: 12, weight: .semibold))
                Text(L10n.format("剩余 %@ 积分", Self.formatCapacity(remaining)))
                    .font(.caption)
                    .foregroundStyle(SettingsPalette.muted)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10))
    }

    private func quotaPackageTile(_ pkg: WorkBuddyQuotaPackage) -> some View {
        HStack(spacing: 12) {
            AIUnifiedQuotaRingView(
                percent: pkg.remainingPercent,
                tint: pkg.remainingPercent <= 20 ? OneBoardColors.warning : SettingsPalette.accent,
                size: 40,
                lineWidth: 4
            )
            VStack(alignment: .leading, spacing: 2) {
                Text(pkg.packageName)
                    .font(.system(size: 12.5, weight: .semibold))
                    .lineLimit(1)
                if pkg.isUnlimited {
                    Text(L10n.tr("无限额度"))
                        .font(.caption)
                        .foregroundStyle(SettingsPalette.teal)
                } else {
                    Text(L10n.format("剩余 %@ / %@", Self.formatCapacity(pkg.remainingCapacity), Self.formatCapacity(pkg.totalCapacity)))
                        .font(.caption)
                        .foregroundStyle(SettingsPalette.muted)
                }
                if let resetAt = pkg.resetAt {
                    Text(L10n.format("重置：%@", resetAt.formatted(date: .numeric, time: .shortened)))
                        .font(.caption2)
                        .foregroundStyle(SettingsPalette.muted)
                } else if !pkg.isUnlimited {
                    Text(L10n.tr("固定 / 赠送积分"))
                        .font(.caption2)
                        .foregroundStyle(SettingsPalette.muted)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10))
    }

    private func checkinSummaryTile(_ status: WorkBuddyCheckinStatus) -> some View {
        HStack(spacing: 12) {
            Image(systemName: status.todayCheckedIn ? "checkmark.seal.fill" : "calendar.badge.plus")
                .font(.system(size: 20))
                .foregroundStyle(status.todayCheckedIn ? SettingsPalette.teal : OneBoardColors.warning)
                .frame(width: 40, height: 40)
                .background(
                    (status.todayCheckedIn ? SettingsPalette.teal : OneBoardColors.warning).opacity(0.12),
                    in: Circle()
                )
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.tr("每日签到积分"))
                    .font(.system(size: 12.5, weight: .semibold))
                Text(status.todayCheckedIn
                    ? L10n.format("今日已领 +%@ · 连签 %@ 天", String(status.todayCredit), String(status.streakDays))
                    : L10n.format("今日待签 (+%@) · 连签 %@ 天", String(status.dailyCredit), String(status.streakDays)))
                    .font(.caption)
                    .foregroundStyle(SettingsPalette.muted)
                if let total = status.totalCredits {
                    Text(L10n.format("签到累计：%@ 积分", String(total)))
                        .font(.caption2)
                        .foregroundStyle(SettingsPalette.muted)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10))
    }

    private static func formatCapacity(_ value: Double) -> String {
        if value.rounded() == value {
            return String(Int(value))
        }
        return String(format: "%.1f", value)
    }
}
