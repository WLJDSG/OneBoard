import SwiftUI

struct GatewayProfileEditorView: View {
    @ObservedObject var viewModel: GatewayProfileEditorViewModel
    let onSave: (GatewayProfile) -> Void
    let onCancel: () -> Void

    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(viewModel.title.isEmpty ? L10n.tr("新增网关") : L10n.tr("编辑网关"))
                .font(.system(size: 17, weight: .semibold))

            SettingsForm(inset: 0) {
                LabeledContent(L10n.tr("标题")) { TextField(L10n.tr("标题"), text: $viewModel.title).labelsHidden() }

                LabeledContent(L10n.tr("模式")) {
                    Picker(L10n.tr("模式"), selection: $viewModel.mode) {
                    ForEach(GatewaySwitchMode.allCases) { mode in
                        Text(L10n.tr(mode.displayName)).tag(mode)
                    }
                }.labelsHidden().frame(width: 230)
                }

                if viewModel.mode == .gatewayAndDNS {
                    LabeledContent(L10n.tr("网关 IP")) { TextField(L10n.tr("网关 IP"), text: $viewModel.gateway).labelsHidden() }
                }

                LabeledContent(L10n.tr("DNS（逗号、空格或换行分隔）")) { TextField(L10n.tr("DNS（逗号、空格或换行分隔）"), text: $viewModel.dnsText, axis: .vertical).labelsHidden() }
                    .lineLimit(3, reservesSpace: true)

                LabeledContent(L10n.tr("描述")) { TextField(L10n.tr("描述"), text: $viewModel.description, axis: .vertical).labelsHidden() }
                    .lineLimit(2, reservesSpace: true)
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
                    do {
                        onSave(try viewModel.buildProfile())
                    } catch {
                        errorMessage = error.localizedDescription
                    }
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
        .frame(width: 560, height: 600)
    }
}
