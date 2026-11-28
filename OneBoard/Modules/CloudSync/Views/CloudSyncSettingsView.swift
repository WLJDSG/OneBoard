import SwiftUI

struct CloudSyncSettingsView: View {
    @AppStorage(Constants.UserDefaultsKeys.iCloudSyncEnabled) private var enabled = false
    @StateObject private var viewModel = CloudSyncViewModel.shared
    @State private var connectionError: String?
    @State private var confirmRestore = false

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
        let hasFolder = viewModel.backupFolderDisplayPath != nil
        SettingsForm {
            Section {
                Toggle(L10n.tr("自动备份到 iCloud"), isOn: Binding(get: { enabled }, set: { setEnabled($0) }))

                LabeledContent(L10n.tr("备份文件夹")) {
                    HStack(spacing: 8) {
                        Text(viewModel.backupFolderDisplayPath ?? L10n.tr("未选择"))
                            .font(.callout)
                            .foregroundStyle(hasFolder ? .primary : .secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Button(L10n.tr(hasFolder ? "更改" : "选择")) { chooseBackupFolder() }
                        if hasFolder {
                            Button { viewModel.revealBackup() } label: {
                                Image(systemName: "folder").frame(width: 16, height: 16)
                            }
                            .help(L10n.tr("打开备份文件夹"))
                            Button(L10n.tr("断开")) {
                                connectionError = nil
                                viewModel.disconnectBackupFolder()
                            }
                        }
                    }
                    .buttonStyle(SettingsActionStyle())
                }

                HStack(spacing: 10) {
                    Button(L10n.tr("立即备份")) { viewModel.syncNow() }
                        .disabled(!enabled || viewModel.isSyncing)
                    Button(L10n.tr("从备份恢复")) { confirmRestore = true }
                        .disabled(viewModel.isSyncing)
                    Spacer()
                    if viewModel.isSyncing {
                        ProgressView().controlSize(.small)
                    } else if let date = viewModel.lastSync {
                        Text(L10n.format("最近备份：%@", String(describing: date.formatted())))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(SettingsActionStyle())

                if let error = connectionError ?? viewModel.errorMessage {
                    Text(error).font(.caption).foregroundStyle(.red)
                }
            }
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
            viewModel.refreshBackupFolderDisplay()
            viewModel.startIfEnabled()
        }
    }
}
