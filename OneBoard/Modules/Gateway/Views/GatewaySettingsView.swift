import SwiftUI

struct GatewaySettingsView: View {
    @StateObject private var viewModel = GatewayViewModel.shared
    @State private var editingProfile: GatewayProfile?
    @State private var isAddingProfile = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SettingsForm {
                Section {
                    LabeledContent(L10n.tr("当前网关"), value: viewModel.displayGateway)
                    LabeledContent(L10n.tr("网络服务"), value: viewModel.displayService.isEmpty ? L10n.tr("未检测到") : viewModel.displayService)
                    LabeledContent(L10n.tr("接口"), value: viewModel.snapshot.interfaceName ?? L10n.tr("未知"))
                    LabeledContent("DNS", value: viewModel.snapshot.dnsServers.isEmpty ? L10n.tr("未设置") : viewModel.snapshot.dnsServers.joined(separator: ", "))
                    Button(L10n.tr("刷新网络状态")) { viewModel.refresh() }
                        .disabled(viewModel.isRefreshing)
                } header: {
                    Text(L10n.tr("当前网络"))
                }

                Section {
                    ForEach(viewModel.profiles) { profile in
                        HStack(spacing: 10) {
                            Image(systemName: profile.symbolName)
                                .frame(width: 22)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(profile.title)
                                Text(summary(for: profile))
                                    .font(.caption)
                                    .foregroundColor(SettingsPalette.muted)
                            }
                            Spacer()
                            if viewModel.activeProfile?.id == profile.id {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundColor(OneBoardColors.success)
                            }
                            Button(L10n.tr("切换")) { viewModel.switchGateway(to: profile) }
                                .disabled(viewModel.isSwitching)
                            Button(L10n.tr("编辑")) { editingProfile = profile }
                            Button(role: .destructive) {
                                viewModel.deleteProfile(id: profile.id)
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.borderless)
                        }
                    }

                    Button {
                        isAddingProfile = true
                    } label: {
                        Label(L10n.tr("新增网关"), systemImage: "plus")
                    }
                } header: {
                    Text(L10n.tr("网关配置"))
                }
            }

            if let statusMessage = viewModel.statusMessage {
                Text(statusMessage)
                    .font(.caption)
                    .foregroundColor(SettingsPalette.muted)
                    .padding(.horizontal)
            }
        }
        .sheet(isPresented: $isAddingProfile) {
            GatewayProfileEditorView(
                viewModel: GatewayProfileEditorViewModel(),
                onSave: { profile in
                    viewModel.addProfile(profile)
                    isAddingProfile = false
                },
                onCancel: { isAddingProfile = false }
            )
        }
        .sheet(item: $editingProfile) { profile in
            GatewayProfileEditorView(
                viewModel: GatewayProfileEditorViewModel(profile: profile),
                onSave: { updated in
                    viewModel.updateProfile(updated)
                    editingProfile = nil
                },
                onCancel: { editingProfile = nil }
            )
        }
    }

    private func summary(for profile: GatewayProfile) -> String {
        switch profile.mode {
        case .gatewayAndDNS:
            return "\(profile.gateway) · DNS \(profile.dnsServers.joined(separator: ", "))"
        case .dnsOnly:
            return L10n.format("仅 DNS · %@", String(describing: profile.dnsServers.joined(separator: ", ")))
        }
    }
}
