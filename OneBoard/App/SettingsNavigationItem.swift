import SwiftUI

struct SettingsNavigationItem: View {
    let tab: SettingsTab
    let selected: Bool
    var namespace: Namespace.ID? = nil
    let action: () -> Void
    var body: some View {
        WorkspaceNavigationItem(
            title: tab.title,
            icon: tab.systemImage,
            iconColor: tab.iconColor,
            selected: selected,
            namespace: namespace,
            action: action
        )
    }
}
