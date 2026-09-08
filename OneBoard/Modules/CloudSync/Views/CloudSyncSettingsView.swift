import SwiftUI

struct CloudSyncSettingsView: View {
    @AppStorage(Constants.UserDefaultsKeys.iCloudSyncEnabled) private var enabled = false
    @StateObject private var viewModel = CloudSyncViewModel.shared
    @State private var connectionError: String?
    @State private var confirmRestore = false

    private func setEnabled(_ value: Bool) {
        connectionError = nil
        guard value && !FolderAccessStore().hasRecord(.iCloud) else { viewModel.setEnabled(value); return }
        FolderAuthorization.choose(.iCloud) { result in
            switch result {
            case .success(let connected): if connected { viewModel.setEnabled(true) }
            case .failure(let error): connectionError = error.localizedDescription
            }
        }
    }

    var body: some View {
        SettingsForm {
            Section {
                Toggle(L10n.tr("自动备份 OneBoard 配置到 iCloud"), isOn: Binding(get: { enabled }, set: { setEnabled($0) }))
                FolderAuthorizationView(kinds: [.iCloud])
                LabeledContent(L10n.tr("备份位置"), value: "iCloud Drive / app / oneboard")
                Text(viewModel.statusMessage).font(.callout).foregroundStyle(.secondary)
                if let date = viewModel.lastSync { Text(L10n.format("最近备份：%@", String(describing: date.formatted()))).font(.caption).foregroundStyle(.secondary) }
                HStack {
                    Button(L10n.tr("立即备份")) { viewModel.syncNow() }.disabled(!enabled || viewModel.isSyncing)
                    Button(L10n.tr("从备份恢复")) { confirmRestore = true }.disabled(viewModel.isSyncing)
                    Button(L10n.tr("打开备份文件夹")) { viewModel.revealBackup() }
                }
                if let connectionError { Text(connectionError).font(.caption).foregroundStyle(.red) }
            } footer: { Text(L10n.tr("配置变更后自动备份，包含 API Key 和账号凭据，以明文保存。")) }
        }
        .confirmationDialog(L10n.tr("用 iCloud 备份恢复配置？当前对应配置将被替换。"), isPresented: $confirmRestore) {
            Button(L10n.tr("恢复配置")) {
                if FolderAccessStore().hasRecord(.iCloud) { viewModel.restoreBackup() }
                else {
                    FolderAuthorization.choose(.iCloud) { result in
                        switch result {
                        case .success(let connected): if connected { viewModel.restoreBackup() }
                        case .failure(let error): connectionError = error.localizedDescription
                        }
                    }
                }
            }
        }
        .onAppear { viewModel.startIfEnabled() }
    }
}
