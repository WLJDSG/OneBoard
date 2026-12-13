import SwiftUI

/// iCloud 备份设置：作为“数据与备份”页的一张卡片，不再单独占一个设置页。
struct CloudSyncSettingsView: View {
    var embeddedInSettingsForm: Bool = false
    @AppStorage(Constants.UserDefaultsKeys.iCloudSyncEnabled) private var enabled = false
    @AppStorage(Constants.UserDefaultsKeys.iCloudIncludeKnowledgeBase) private var includeKnowledgeBase = false
    @StateObject private var viewModel = CloudSyncViewModel.shared
    @ObservedObject private var pluginRegistry = FeaturePluginRegistry.shared
    @State private var connectionError: String?
    @State private var confirmRestore = false
    @State private var encryptionEnabled = CloudBackupEncryptionStore.shared.isEnabled
    @State private var showingPassphraseSheet = false
    @State private var showRecoveryKey = false
    @State private var passphraseInput = ""
    @State private var passphraseConfirm = ""
    @State private var encryptionError: String?

    private var hasFolder: Bool { viewModel.backupFolderDisplayPath != nil }

    private func setEnabled(_ value: Bool) {
        connectionError = nil
        guard value && !FolderAccessStore().hasRecord(.iCloud) else { viewModel.setEnabled(value); return }
        chooseBackupFolder {
            viewModel.setEnabled(true)
        }
    }

    private func chooseBackupFolder(onConnected: @escaping () -> Void = {}) {
        connectionError = nil
        FolderAuthorization.choose(.iCloud) { result in
            switch result {
            case .success(let connected):
                if connected {
                    viewModel.folderAuthorizationDidChange()
                    onConnected()
                }
            case .failure(let error):
                connectionError = error.localizedDescription
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            row {
                Toggle(L10n.tr("自动备份到 iCloud"), isOn: Binding(get: { enabled }, set: { setEnabled($0) }))
            }

            if pluginRegistry.isActive(OneBoardPluginID.localIntelligence) {
                divider

                row {
                    Toggle(
                        L10n.tr("包含个人知识库"),
                        isOn: Binding(
                            get: { includeKnowledgeBase },
                            set: { next in
                                includeKnowledgeBase = next
                                if enabled { viewModel.syncNow() }
                            }
                        )
                    )
                }
            }

            divider

            row {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L10n.tr("备份位置"))
                            .font(.system(size: 13))
                        Text(viewModel.backupFolderDisplayPath ?? L10n.tr("还没有选择 iCloud Drive 文件夹"))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Spacer(minLength: 8)
                    Button(hasFolder ? L10n.tr("更改") : L10n.tr("选择文件夹")) { chooseBackupFolder() }
                    if hasFolder {
                        Button {
                            viewModel.revealBackup()
                        } label: {
                            Image(systemName: "folder").frame(width: 16, height: 16)
                        }
                        .help(L10n.tr("在 Finder 中显示备份"))
                        Button(L10n.tr("断开")) {
                            connectionError = nil
                            viewModel.disconnectBackupFolder()
                        }
                    }
                }
            }

            divider

            row {
                HStack(spacing: 10) {
                    Button(L10n.tr("立即备份")) { viewModel.syncNow() }
                        .disabled(!enabled || viewModel.isSyncing)
                    Button(L10n.tr("从备份恢复")) { confirmRestore = true }
                        .disabled(viewModel.isSyncing)
                    if viewModel.isSyncing {
                        ProgressView().controlSize(.small)
                    }
                    Spacer(minLength: 8)
                    if let date = viewModel.lastSync, !viewModel.isSyncing {
                        Text(L10n.format("上次备份 %@", date.formatted(date: .numeric, time: .shortened)))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }
            }

            divider

            row {
                Toggle(
                    L10n.tr("端到端加密"),
                    isOn: Binding(
                        get: { encryptionEnabled },
                        set: { next in
                            if next {
                                passphraseInput = ""
                                passphraseConfirm = ""
                                encryptionError = nil
                                showingPassphraseSheet = true
                            } else {
                                CloudBackupEncryptionStore.shared.disable()
                                encryptionEnabled = false
                                showRecoveryKey = false
                                if enabled { viewModel.syncNow() }
                            }
                        }
                    )
                )
            }

            if encryptionEnabled {
                divider

                if let recoveryKey = CloudBackupEncryptionStore.shared.currentRecoveryKey {
                    row {
                        HStack(spacing: 8) {
                            Text(L10n.tr("恢复密钥"))
                                .font(.system(size: 12.5))
                            Text(showRecoveryKey ? recoveryKey : "OBRK-••••-••••-••••-••••-••••")
                                .font(.system(size: 11.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                                .lineLimit(1)
                            Spacer(minLength: 8)
                            Button(showRecoveryKey ? L10n.tr("隐藏") : L10n.tr("查看")) {
                                showRecoveryKey.toggle()
                            }
                            Button(L10n.tr("复制")) {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(recoveryKey, forType: .string)
                            }
                        }
                    }
                }

                divider

                row {
                    HStack {
                        Button(L10n.tr("修改主密码")) {
                            passphraseInput = ""
                            passphraseConfirm = ""
                            encryptionError = nil
                            showingPassphraseSheet = true
                        }
                        Spacer()
                    }
                }
            }

            if let error = connectionError ?? viewModel.errorMessage {
                divider
                row {
                    Text(error).font(.system(size: 11)).foregroundStyle(.red)
                }
            }
        }
        .padding(.vertical, embeddedInSettingsForm ? -14 : 0)
        .toggleStyle(SettingsToggleStyle())
        .buttonStyle(SettingsActionStyle())
        .sheet(isPresented: $showingPassphraseSheet) {
            passphraseSheet
        }
        .sheet(item: $viewModel.pendingConflict) { conflict in
            conflictResolutionSheet(conflict)
        }
        .confirmationDialog(L10n.tr("用 iCloud 备份恢复配置？当前对应配置将被替换。"), isPresented: $confirmRestore) {
            Button(L10n.tr("恢复配置")) {
                if FolderAccessStore().hasRecord(.iCloud) {
                    viewModel.restoreBackup()
                } else {
                    chooseBackupFolder {
                        viewModel.restoreBackup()
                    }
                }
            }
        }
        .onAppear {
            encryptionEnabled = CloudBackupEncryptionStore.shared.isEnabled
            viewModel.refreshBackupFolderDisplay()
            viewModel.startIfEnabled()
        }
    }

    private var divider: some View {
        Divider().opacity(0.45).padding(.horizontal, embeddedInSettingsForm ? 0 : 20)
    }

    private func row<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, embeddedInSettingsForm ? 0 : 20)
            .padding(.vertical, 13)
    }

    private var passphraseSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(encryptionEnabled ? L10n.tr("修改备份主密码") : L10n.tr("设置备份主密码"))
                .font(.system(size: 16, weight: .semibold))
            Text(L10n.tr("主密码只用于加密备份，OneBoard 不保存也无法找回。"))
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
            SecureField(L10n.tr("输入主密码（至少 6 位）"), text: $passphraseInput)
                .textFieldStyle(.roundedBorder)
            SecureField(L10n.tr("再次确认主密码"), text: $passphraseConfirm)
                .textFieldStyle(.roundedBorder)
            if let encryptionError {
                Text(encryptionError).font(.caption).foregroundStyle(.red)
            }
            HStack {
                Spacer()
                Button(L10n.tr("取消")) { showingPassphraseSheet = false }
                Button(L10n.tr("确认加密")) {
                    let p1 = passphraseInput.trimmingCharacters(in: .whitespacesAndNewlines)
                    let p2 = passphraseConfirm.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard p1.count >= 6 else {
                        encryptionError = L10n.tr("主密码至少需要 6 位字符。")
                        return
                    }
                    guard p1 == p2 else {
                        encryptionError = L10n.tr("两次输入的主密码不一致。")
                        return
                    }
                    do {
                        if encryptionEnabled {
                            try CloudBackupEncryptionStore.shared.updatePassphrase(p1)
                        } else {
                            _ = try CloudBackupEncryptionStore.shared.enable(passphrase: p1)
                        }
                        encryptionEnabled = true
                        showRecoveryKey = true
                        showingPassphraseSheet = false
                        if enabled { viewModel.syncNow() }
                    } catch {
                        encryptionError = error.localizedDescription
                    }
                }
                .buttonStyle(SettingsActionStyle(prominent: true))
            }
        }
        .padding(20)
        .frame(width: 400)
    }

    private func conflictResolutionSheet(_ conflict: PendingCloudSyncConflict) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                SettingsBadgeIcon(symbol: "icloud.and.arrow.down.fill", color: .cyan, size: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.tr("检测到 iCloud 备份与本机配置存在差异"))
                        .font(.system(size: 15.5, weight: .semibold))
                    Text(L10n.tr("请选择如何处理双端数据差异"))
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    viewModel.dismissConflict()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                        .background(Color.primary.opacity(0.06), in: Circle())
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 12) {
                conflictSideCard(
                    title: L10n.tr("本机当前配置"),
                    icon: "laptopcomputer",
                    color: .blue,
                    info: conflict.localInfo
                )
                conflictSideCard(
                    title: L10n.tr("iCloud 云端备份"),
                    icon: "icloud.fill",
                    color: .cyan,
                    info: conflict.remoteInfo
                )
            }

            Text(L10n.tr("集合类数据（账号、待办、倒数日、网关、个人知识库）按条目合并并保留较新修改，单值设置按较新时间生效；操作前会自动保留一份云端快照。"))
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                Spacer()
                Button(L10n.tr("以本机为准")) {
                    Task { await viewModel.resolveConflict(.useLocal) }
                }
                .buttonStyle(SettingsActionStyle())
                Button(L10n.tr("以云端为准")) {
                    Task { await viewModel.resolveConflict(.useRemote) }
                }
                .buttonStyle(SettingsActionStyle())
                Button(L10n.tr("智能合并（推荐）")) {
                    Task { await viewModel.resolveConflict(.smartMerge) }
                }
                .buttonStyle(SettingsActionStyle(prominent: true))
            }
        }
        .padding(20)
        .frame(width: 560)
    }

    private func conflictSideCard(
        title: String,
        icon: String,
        color: Color,
        info: ConfigurationConflictSideInfo
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(color)
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                Spacer()
            }
            Text(L10n.format("更新时间：%@", info.updatedAt.formatted(date: .numeric, time: .shortened)))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Divider().opacity(0.4)
            VStack(alignment: .leading, spacing: 4) {
                ForEach(info.summaryLines, id: \.self) { line in
                    Text("• \(line)")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.primary)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(SettingsPalette.surface, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(SettingsPalette.border))
    }
}
