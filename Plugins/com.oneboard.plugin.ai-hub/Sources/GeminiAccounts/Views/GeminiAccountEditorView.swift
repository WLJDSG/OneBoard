import SwiftUI

struct GeminiAccountEditorView: View {
    @State private var title: String
    @State private var projectID: String
    @State private var errorMessage: String?
    let onSave: (String, String?) -> Void
    let onCancel: () -> Void

    init(
        initialTitle: String,
        initialProjectID: String = "",
        onSave: @escaping (String, String?) -> Void,
        onCancel: @escaping () -> Void
    ) {
        _title = State(initialValue: initialTitle)
        _projectID = State(initialValue: initialProjectID)
        self.onSave = onSave
        self.onCancel = onCancel
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(L10n.tr("编辑账号信息"))
                .font(.system(size: 17, weight: .semibold))

            SettingsForm(inset: 0) {
                LabeledContent(L10n.tr("账号名称")) {
                    TextField(L10n.tr("账号名称"), text: $title).labelsHidden()
                }
                LabeledContent(L10n.tr("Cloud Project ID")) {
                    TextField(L10n.tr("可选，企业/标准版用于查询配额"), text: $projectID).labelsHidden()
                }
            }

            if let errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundColor(.red)
            }

            HStack {
                Spacer()
                Button(L10n.tr("取消"), action: onCancel)
                Button(L10n.tr("保存")) {
                    let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else {
                        errorMessage = GeminiAccountError.invalidTitle.localizedDescription
                        return
                    }
                    let cleanedProject = GeminiAccountProfile.clean(projectID)
                    onSave(trimmed, cleanedProject)
                }
                .buttonStyle(SettingsActionStyle(prominent: true))
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .background(SettingsBackdrop())
        .buttonStyle(SettingsActionStyle())
        .textFieldStyle(.roundedBorder)
        .tint(SettingsPalette.accent)
        .frame(width: 480, height: 310)
    }
}
