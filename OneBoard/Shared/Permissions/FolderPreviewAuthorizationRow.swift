import SwiftUI
import AppKit

struct FolderPreviewAuthorizationRow: View {
    @ObservedObject private var systemCapabilities = SystemCapabilityViewModel.shared

    var body: some View {
        let capability = OneBoardSystemManagedCapability.folderPreview
        let enabled = systemCapabilities.folderPreviewEnabled
        AuthorizationRow(
            title: capability.title,
            icon: capability.icon,
            iconColor: .teal,
            detail: capability.detail,
            status: enabled ? "已启用" : "未启用",
            connected: enabled
        ) {
            Button(L10n.tr(enabled ? "管理" : "开启")) {
                PermissionManager.shared.openSystemCapability(capability)
            }
            .buttonStyle(SettingsActionStyle(prominent: !enabled))
        }
    }
}
