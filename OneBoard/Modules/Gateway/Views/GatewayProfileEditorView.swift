import SwiftUI

struct GatewayProfileEditorView: View {
    @ObservedObject var viewModel: GatewayProfileEditorViewModel
    let onSave: (GatewayProfile) -> Void
    let onCancel: () -> Void

    @State private var errorMessage: String?

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(viewModel.title.isEmpty ? L10n.tr("新增网关") : L10n.tr("编辑网关"))
                    .font(.system(size: 17, weight: .semibold))
                Spacer()
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    SettingsCard {
                        Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 14) {
                            editorRow(L10n.tr("标题")) {
                                TextField(L10n.tr("例如：代理网关"), text: $viewModel.title)
                                    .textFieldStyle(.plain)
                                    .font(.system(size: 12.5))
                                    .padding(.horizontal, 10)
                                    .frame(height: 32)
                                    .background(SettingsPalette.canvas.opacity(0.55), in: RoundedRectangle(cornerRadius: InterfaceMetrics.controlRadius, style: .continuous))
                                    .overlay(RoundedRectangle(cornerRadius: InterfaceMetrics.controlRadius, style: .continuous).strokeBorder(SettingsPalette.border, lineWidth: 1))
                            }

                            editorRow(L10n.tr("图标")) {
                                HStack(spacing: 8) {
                                    ForEach(GatewayProfile.selectableSymbols, id: \.self) { symbol in
                                        let selected = viewModel.symbolName == symbol
                                        Button {
                                            viewModel.symbolName = symbol
                                        } label: {
                                            Image(systemName: symbol)
                                                .font(.system(size: 13.5, weight: .medium))
                                                .foregroundStyle(selected ? SettingsPalette.accent : .secondary)
                                                .frame(width: 32, height: 32)
                                                .background(
                                                    selected ? SettingsPalette.accent.opacity(0.12) : SettingsPalette.canvas.opacity(0.55),
                                                    in: RoundedRectangle(cornerRadius: InterfaceMetrics.controlRadius, style: .continuous)
                                                )
                                                .overlay(
                                                    RoundedRectangle(cornerRadius: InterfaceMetrics.controlRadius, style: .continuous)
                                                        .strokeBorder(selected ? SettingsPalette.accent.opacity(0.5) : SettingsPalette.border, lineWidth: 1)
                                                )
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }

                            editorRow(L10n.tr("模式")) {
                                SettingsSegmentedPicker(
                                    selection: $viewModel.mode,
                                    options: GatewaySwitchMode.allCases.map { SettingsPickerOption($0, L10n.tr($0.displayName)) }
                                )
                            }

                            if viewModel.mode == .gatewayAndDNS {
                                editorRow(L10n.tr("网关 IP")) {
                                    TextField("192.168.31.1", text: $viewModel.gateway)
                                        .textFieldStyle(.plain)
                                        .font(.system(size: 12.5, design: .monospaced))
                                        .padding(.horizontal, 10)
                                        .frame(height: 32)
                                        .background(SettingsPalette.canvas.opacity(0.55), in: RoundedRectangle(cornerRadius: InterfaceMetrics.controlRadius, style: .continuous))
                                        .overlay(RoundedRectangle(cornerRadius: InterfaceMetrics.controlRadius, style: .continuous).strokeBorder(SettingsPalette.border, lineWidth: 1))
                                }
                            }

                            editorRow(L10n.tr("DNS 服务器"), topAligned: true) {
                                VStack(alignment: .leading, spacing: 5) {
                                    TextEditor(text: $viewModel.dnsText)
                                        .font(.system(size: 12, design: .monospaced))
                                        .scrollContentBackground(.hidden)
                                        .padding(8)
                                        .frame(height: 62)
                                        .background(SettingsPalette.canvas.opacity(0.55), in: RoundedRectangle(cornerRadius: InterfaceMetrics.controlRadius, style: .continuous))
                                        .overlay(RoundedRectangle(cornerRadius: InterfaceMetrics.controlRadius, style: .continuous).strokeBorder(SettingsPalette.border, lineWidth: 1))
                                    Text(L10n.tr("支持逗号、空格或换行分隔多个 DNS"))
                                        .font(.system(size: 11))
                                        .foregroundStyle(.secondary)
                                }
                            }

                            editorRow(L10n.tr("描述"), topAligned: true) {
                                TextEditor(text: $viewModel.description)
                                    .font(.system(size: 12))
                                    .scrollContentBackground(.hidden)
                                    .padding(8)
                                    .frame(height: 56)
                                    .background(SettingsPalette.canvas.opacity(0.55), in: RoundedRectangle(cornerRadius: InterfaceMetrics.controlRadius, style: .continuous))
                                    .overlay(RoundedRectangle(cornerRadius: InterfaceMetrics.controlRadius, style: .continuous).strokeBorder(SettingsPalette.border, lineWidth: 1))
                            }
                        }
                        .padding(18)
                    }

                    if let errorMessage {
                        Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(OneBoardColors.warning)
                    }
                }
                .padding(20)
            }

            Divider()

            HStack {
                Spacer()
                Button(L10n.tr("取消"), action: onCancel)
                    .buttonStyle(SettingsActionStyle())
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
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
        }
        .background(SettingsBackdrop())
        .tint(SettingsPalette.accent)
        .frame(width: 500)
        .frame(minHeight: 430, idealHeight: 460, maxHeight: 540)
    }

    @ViewBuilder
    private func editorRow<Content: View>(
        _ title: String,
        topAligned: Bool = false,
        @ViewBuilder content: () -> Content
    ) -> some View {
        GridRow(alignment: topAligned ? .top : .center) {
            Text(title)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 88, alignment: .leading)
                .padding(.top, topAligned ? 7 : 0)
            content()
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
