import SwiftUI

struct GatewayProfileEditorView: View {
    @ObservedObject var viewModel: GatewayProfileEditorViewModel
    let onSave: (GatewayProfile) -> Void
    let onCancel: () -> Void

    @State private var errorMessage: String?

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(viewModel.title.isEmpty ? PluginHostBridge.localize("新增网关") : PluginHostBridge.localize("编辑网关"))
                    .font(.system(size: 17, weight: .semibold))
                Spacer()
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    PluginSettingsCard {
                        Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 14) {
                            editorRow(PluginHostBridge.localize("标题")) {
                                TextField(PluginHostBridge.localize("例如：代理网关"), text: $viewModel.title)
                                    .textFieldStyle(.plain)
                                    .font(.system(size: 12.5))
                                    .padding(.horizontal, 10)
                                    .frame(height: 32)
                                    .background(PluginPalette.canvas.opacity(0.55), in: RoundedRectangle(cornerRadius: PluginMetrics.controlRadius, style: .continuous))
                                    .overlay(RoundedRectangle(cornerRadius: PluginMetrics.controlRadius, style: .continuous).strokeBorder(PluginPalette.border, lineWidth: 1))
                            }

                            editorRow(PluginHostBridge.localize("图标")) {
                                HStack(spacing: 8) {
                                    ForEach(GatewayProfile.selectableSymbols, id: \.self) { symbol in
                                        let selected = viewModel.symbolName == symbol
                                        Button {
                                            viewModel.symbolName = symbol
                                        } label: {
                                            Image(systemName: symbol)
                                                .font(.system(size: 13.5, weight: .medium))
                                                .foregroundStyle(selected ? PluginPalette.accent : .secondary)
                                                .frame(width: 32, height: 32)
                                                .background(
                                                    selected ? PluginPalette.accent.opacity(0.12) : PluginPalette.canvas.opacity(0.55),
                                                    in: RoundedRectangle(cornerRadius: PluginMetrics.controlRadius, style: .continuous)
                                                )
                                                .overlay(
                                                    RoundedRectangle(cornerRadius: PluginMetrics.controlRadius, style: .continuous)
                                                        .strokeBorder(selected ? PluginPalette.accent.opacity(0.5) : PluginPalette.border, lineWidth: 1)
                                                )
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }

                            editorRow(PluginHostBridge.localize("模式")) {
                                PluginSegmentedPicker(
                                    selection: $viewModel.mode,
                                    options: GatewaySwitchMode.allCases.map { PluginPickerOption($0, PluginHostBridge.localize($0.displayName)) }
                                )
                            }

                            if viewModel.mode == .gatewayAndDNS {
                                editorRow(PluginHostBridge.localize("网关 IP")) {
                                    TextField("192.168.31.1", text: $viewModel.gateway)
                                        .textFieldStyle(.plain)
                                        .font(.system(size: 12.5, design: .monospaced))
                                        .padding(.horizontal, 10)
                                        .frame(height: 32)
                                        .background(PluginPalette.canvas.opacity(0.55), in: RoundedRectangle(cornerRadius: PluginMetrics.controlRadius, style: .continuous))
                                        .overlay(RoundedRectangle(cornerRadius: PluginMetrics.controlRadius, style: .continuous).strokeBorder(PluginPalette.border, lineWidth: 1))
                                }
                            }

                            editorRow(PluginHostBridge.localize("DNS 服务器"), topAligned: true) {
                                VStack(alignment: .leading, spacing: 5) {
                                    TextEditor(text: $viewModel.dnsText)
                                        .font(.system(size: 12, design: .monospaced))
                                        .scrollContentBackground(.hidden)
                                        .padding(8)
                                        .frame(height: 62)
                                        .background(PluginPalette.canvas.opacity(0.55), in: RoundedRectangle(cornerRadius: PluginMetrics.controlRadius, style: .continuous))
                                        .overlay(RoundedRectangle(cornerRadius: PluginMetrics.controlRadius, style: .continuous).strokeBorder(PluginPalette.border, lineWidth: 1))
                                    Text(PluginHostBridge.localize("支持逗号、空格或换行分隔多个 DNS"))
                                        .font(.system(size: 11))
                                        .foregroundStyle(.secondary)
                                }
                            }

                            editorRow(PluginHostBridge.localize("描述"), topAligned: true) {
                                TextEditor(text: $viewModel.description)
                                    .font(.system(size: 12))
                                    .scrollContentBackground(.hidden)
                                    .padding(8)
                                    .frame(height: 56)
                                    .background(PluginPalette.canvas.opacity(0.55), in: RoundedRectangle(cornerRadius: PluginMetrics.controlRadius, style: .continuous))
                                    .overlay(RoundedRectangle(cornerRadius: PluginMetrics.controlRadius, style: .continuous).strokeBorder(PluginPalette.border, lineWidth: 1))
                            }
                        }
                        .padding(18)
                    }

                    if let errorMessage {
                        Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(PluginPalette.warning)
                    }
                }
                .padding(20)
            }

            Divider()

            HStack {
                Spacer()
                Button(PluginHostBridge.localize("取消"), action: onCancel)
                    .buttonStyle(PluginActionStyle())
                Button(PluginHostBridge.localize("保存")) {
                    do {
                        onSave(try viewModel.buildProfile())
                    } catch {
                        errorMessage = error.localizedDescription
                    }
                }
                .buttonStyle(PluginActionStyle(prominent: true))
                .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
        }
        .background(PluginPalette.elevated)
        .tint(PluginPalette.accent)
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
