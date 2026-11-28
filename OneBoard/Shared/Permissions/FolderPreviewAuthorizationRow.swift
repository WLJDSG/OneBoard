import SwiftUI
import AppKit

struct FolderPreviewAuthorizationRow: View {
    var body: some View {
        let capability = OneBoardSystemManagedCapability.folderPreview
        AuthorizationRow(title: capability.title, icon: capability.icon, iconColor: .teal, detail: capability.detail, status: "系统管理") {
            Button(L10n.tr("管理")) {
                PermissionManager.shared.openSystemCapability(capability)
            }
        }
    }
}
