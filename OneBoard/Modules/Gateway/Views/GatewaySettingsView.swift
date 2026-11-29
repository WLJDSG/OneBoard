import SwiftUI

struct GatewaySettingsView: View {
    @StateObject private var viewModel = GatewayViewModel.shared
    @State private var editingProfile: GatewayProfile?
    @State private var deletingProfile: GatewayProfile?
    @State private var isAddingProfile = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let statusMessage = viewModel.statusMessage {
                    statusBanner(statusMessage)
                }

                currentNetworkCard
                profilesCard
            }
            .padding(.horizontal, InterfaceMetrics.pageInset)
            .padding(.top, 8)
            .padding(.bottom, 28)
        }
        .scrollIndicators(.hidden)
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
        .alert(L10n.tr("删除网关配置？"), isPresented: deleteAlertBinding, presenting: deletingProfile) { profile in
            Button(L10n.tr("取消"), role: .cancel) {}
            Button(L10n.tr("删除"), role: .destructive) {
                viewModel.deleteProfile(id: profile.id)
                deletingProfile = nil
            }
        } message: { profile in
            Text(L10n.format("将删除“%@”的配置，不会修改当前系统的网络设置。", String(describing: profile.title)))
        }
    }

    private var deleteAlertBinding: Binding<Bool> {
        Binding(
            get: { deletingProfile != nil },
            set: { if !$0 { deletingProfile = nil } }
        )
    }

    private var currentNetworkCard: some View {
        let hasNetwork = !viewModel.displayService.isEmpty || !(viewModel.snapshot.gateway?.isEmpty ?? true)
        let servicePill = [
            viewModel.displayService.isEmpty ? nil : viewModel.displayService,
            viewModel.snapshot.interfaceName
        ].compactMap { $0 }.joined(separator: " · ")

        return SettingsCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Circle()
                        .fill(hasNetwork ? SettingsPalette.teal : Color.secondary.opacity(0.4))
                        .frame(width: 7, height: 7)
                    Text(L10n.tr("当前网络"))
                        .font(.system(size: 14, weight: .semibold))
                    if !servicePill.isEmpty {
                        Text(servicePill)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2.5)
                            .background(Color.primary.opacity(0.05), in: Capsule())
                    }
                    Spacer()
                    Button {
                        viewModel.refresh()
                    } label: {
                        Label(viewModel.isRefreshing ? L10n.tr("刷新中…") : L10n.tr("刷新状态"), systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(SettingsActionStyle())
                    .disabled(viewModel.isRefreshing)
                }

                HStack(spacing: 0) {
                    networkMetric(
                        title: L10n.tr("当前网关"),
                        value: viewModel.displayGateway.isEmpty ? L10n.tr("未检测到") : viewModel.displayGateway
                    )
                    Divider().padding(.vertical, 8)
                    networkMetric(
                        title: L10n.tr("网络服务"),
                        value: viewModel.displayService.isEmpty ? L10n.tr("未检测到") : viewModel.displayService
                    )
                    Divider().padding(.vertical, 8)
                    networkMetric(
                        title: "DNS",
                        value: viewModel.snapshot.dnsServers.isEmpty ? L10n.tr("未设置") : viewModel.snapshot.dnsServers.joined(separator: ", ")
                    )
                }
                .frame(minHeight: 54)
                .background(SettingsPalette.accent.opacity(0.035), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .padding(16)
        }
    }

    private func networkMetric(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 12, weight: .medium, design: .monospaced))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(value)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var profilesCard: some View {
        SettingsCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Text(L10n.tr("网关配置"))
                        .font(.system(size: 14, weight: .semibold))
                    Text("\(viewModel.profiles.count)")
                        .font(.system(size: 10.5, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Color.primary.opacity(0.05), in: Capsule())
                    Spacer()
                    Button {
                        isAddingProfile = true
                    } label: {
                        Label(L10n.tr("新增网关"), systemImage: "plus")
                    }
                    .buttonStyle(SettingsActionStyle(prominent: true))
                }

                if viewModel.profiles.isEmpty {
                    FeatureEmptyState(
                        title: "尚未添加网关配置",
                        subtitle: "点击右上角“新增网关”，预设旁路由或常用 DNS 方案。",
                        icon: "network"
                    )
                } else {
                    VStack(spacing: 10) {
                        ForEach(viewModel.profiles) { profile in
                            GatewayProfileRowCard(
                                profile: profile,
                                isActive: viewModel.activeProfile?.id == profile.id,
                                isSwitching: viewModel.isSwitching,
                                summary: summary(for: profile),
                                onSwitch: { viewModel.switchGateway(to: profile) },
                                onEdit: { editingProfile = profile },
                                onDelete: { deletingProfile = profile }
                            )
                        }
                    }
                }
            }
            .padding(16)
        }
    }

    private func statusBanner(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "info.circle.fill")
                .font(.system(size: 12))
                .foregroundStyle(SettingsPalette.accent)
            Text(message)
                .font(.system(size: 12))
                .foregroundStyle(.primary)
                .textSelection(.enabled)
            Spacer(minLength: 8)
            Button {
                viewModel.statusMessage = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 20, height: 20)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(SettingsPalette.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(SettingsPalette.accent.opacity(0.18), lineWidth: 1)
        )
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

private struct GatewayProfileRowCard: View {
    let profile: GatewayProfile
    let isActive: Bool
    let isSwitching: Bool
    let summary: String
    let onSwitch: () -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void

    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: profile.resolvedSymbolName)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(isActive ? SettingsPalette.accent : .secondary)
                .frame(width: 34, height: 34)
                .background(
                    (isActive ? SettingsPalette.accent : Color.primary).opacity(isActive ? 0.12 : 0.05),
                    in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                )

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(profile.title)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.primary)
                    if isActive {
                        HStack(spacing: 4) {
                            Circle()
                                .fill(SettingsPalette.teal)
                                .frame(width: 5, height: 5)
                            Text(L10n.tr("使用中"))
                                .font(.system(size: 10, weight: .semibold))
                        }
                        .foregroundStyle(SettingsPalette.teal)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(SettingsPalette.teal.opacity(0.1), in: Capsule())
                    }
                    Text(L10n.tr(profile.mode.displayName))
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.primary.opacity(0.05), in: Capsule())
                }

                Text(summary)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                if !profile.description.isEmpty {
                    Text(profile.description)
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 8)

            if !isActive {
                Button(L10n.tr("切换"), action: onSwitch)
                    .buttonStyle(SettingsActionStyle())
                    .disabled(isSwitching)
            }

            Button(L10n.tr("编辑"), action: onEdit)
                .buttonStyle(SettingsActionStyle())

            Button(role: .destructive, action: onDelete) {
                Image(systemName: "trash")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .frame(width: 28, height: InterfaceMetrics.controlHeight)
            }
            .buttonStyle(.plain)
            .help(L10n.tr("删除配置"))
        }
        .padding(12)
        .background(
            isActive ? SettingsPalette.accent.opacity(0.03) : SettingsPalette.canvas.opacity(0.45),
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(
                    isActive
                        ? SettingsPalette.accent.opacity(0.42)
                        : (hovered ? SettingsPalette.accent.opacity(0.28) : SettingsPalette.border),
                    lineWidth: 1
                )
        )
        .animation(reduceMotion ? nil : InterfaceMotion.feedback, value: hovered)
        .onHover { hovered = $0 }
    }
}
