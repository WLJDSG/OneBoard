import SwiftUI

struct GatewaySettingsView: View {
    @StateObject private var viewModel = GatewayViewModel.shared
    @State private var editingProfile: GatewayProfile?
    @State private var deletingProfile: GatewayProfile?
    @State private var isAddingProfile = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                currentNetworkCard
                profilesCard
            }
            .padding(.horizontal, PluginMetrics.pageInset)
            .padding(.top, 8)
            .padding(.bottom, 28)
        }
        .scrollIndicators(.hidden)
        .overlay(alignment: .bottom) {
            if let statusMessage = viewModel.statusMessage {
                floatingToastView(message: statusMessage, kind: viewModel.statusKind)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 18)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: viewModel.statusMessage)
        .onDisappear {
            viewModel.clearTransientStatus()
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
        .alert(PluginHostBridge.localize("删除网关配置？"), isPresented: deleteAlertBinding, presenting: deletingProfile) { profile in
            Button(PluginHostBridge.localize("取消"), role: .cancel) {}
            Button(PluginHostBridge.localize("删除"), role: .destructive) {
                viewModel.deleteProfile(id: profile.id)
                deletingProfile = nil
            }
        } message: { profile in
            Text(PluginHostBridge.format("将删除“%@”的配置，不会修改当前系统的网络设置。", String(describing: profile.title)))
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
        let gatewayText = viewModel.displayGateway.isEmpty ? PluginHostBridge.localize("未检测到") : viewModel.displayGateway
        let dnsText = viewModel.snapshot.dnsServers.isEmpty ? PluginHostBridge.localize("未设置") : viewModel.snapshot.dnsServers.joined(separator: ", ")

        return PluginSettingsCard {
            HStack(spacing: 12) {
                Circle()
                    .fill(hasNetwork ? PluginPalette.teal : Color.secondary.opacity(0.4))
                    .frame(width: 8, height: 8)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(viewModel.activeProfile?.title ?? PluginHostBridge.localize("当前网络"))
                            .font(.system(size: 14, weight: .semibold))
                        if !servicePill.isEmpty {
                            Text(servicePill)
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Color.primary.opacity(0.05), in: Capsule())
                        }
                    }
                    Text("\(PluginHostBridge.localize("网关")) \(gatewayText)  ·  DNS \(dnsText)")
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Spacer(minLength: 8)

                Button {
                    viewModel.refresh()
                } label: {
                    Label(viewModel.isRefreshing ? PluginHostBridge.localize("刷新中…") : PluginHostBridge.localize("刷新"), systemImage: "arrow.clockwise")
                }
                .buttonStyle(PluginActionStyle())
                .disabled(viewModel.isRefreshing)
            }
            .padding(14)
        }
    }

    private var profilesCard: some View {
        PluginSettingsCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Text(PluginHostBridge.localize("网关配置"))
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
                        Label(PluginHostBridge.localize("新增网关"), systemImage: "plus")
                    }
                    .buttonStyle(PluginActionStyle(prominent: true))
                }

                if viewModel.profiles.isEmpty {
                    PluginEmptyState(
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
                                isSwitchingThis: viewModel.switchingProfileID == profile.id,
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

    @ViewBuilder
    private func floatingToastView(message: String, kind: GatewayStatusKind) -> some View {
        switch kind {
        case .error:
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(.orange)
                    .padding(.top, 1)
                Text(message)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(PluginPalette.text)
                    .lineLimit(3)
                    .textSelection(.enabled)
                Spacer(minLength: 6)
                Button {
                    viewModel.clearStatus()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 20, height: 20)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(Color.orange.opacity(0.35), lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.14), radius: 14, x: 0, y: 6)

        case .success, .info:
            HStack(spacing: 8) {
                if kind == .success {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(PluginPalette.teal)
                } else {
                    ProgressView()
                        .controlSize(.small)
                }
                Text(message)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(PluginPalette.text)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(
                Capsule()
                    .strokeBorder(PluginPalette.border, lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.14), radius: 14, x: 0, y: 6)
            .contentShape(Capsule())
            .onTapGesture {
                if kind == .success {
                    viewModel.clearStatus()
                }
            }
        }
    }

    private func summary(for profile: GatewayProfile) -> String {
        switch profile.mode {
        case .gatewayAndDNS:
            return "\(profile.gateway) · DNS \(profile.dnsServers.joined(separator: ", "))"
        case .dnsOnly:
            return PluginHostBridge.format("仅 DNS · %@", String(describing: profile.dnsServers.joined(separator: ", ")))
        }
    }
}

private struct GatewayProfileRowCard: View {
    let profile: GatewayProfile
    let isActive: Bool
    let isSwitching: Bool
    let isSwitchingThis: Bool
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
                .foregroundStyle(isActive ? PluginPalette.accent : .secondary)
                .frame(width: 34, height: 34)
                .background(
                    (isActive ? PluginPalette.accent : Color.primary).opacity(isActive ? 0.12 : 0.05),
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
                                .fill(PluginPalette.teal)
                                .frame(width: 5, height: 5)
                            Text(PluginHostBridge.localize("使用中"))
                                .font(.system(size: 10, weight: .semibold))
                        }
                        .foregroundStyle(PluginPalette.teal)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(PluginPalette.teal.opacity(0.1), in: Capsule())
                    }
                }

                Text(summary)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            if isSwitchingThis {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.small)
                    Text(PluginHostBridge.localize("切换中…"))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 8)
                .frame(height: PluginMetrics.controlHeight)
            } else if !isActive {
                Button(PluginHostBridge.localize("切换"), action: onSwitch)
                    .buttonStyle(PluginActionStyle())
                    .disabled(isSwitching)
            }

            Button(PluginHostBridge.localize("编辑"), action: onEdit)
                .buttonStyle(PluginActionStyle())

            Button(role: .destructive, action: onDelete) {
                Image(systemName: "trash")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .frame(width: 28, height: PluginMetrics.controlHeight)
            }
            .buttonStyle(.plain)
            .help(PluginHostBridge.localize("删除配置"))
        }
        .padding(12)
        .background(
            isActive ? PluginPalette.accent.opacity(0.03) : PluginPalette.canvas.opacity(0.45),
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(
                    isActive
                        ? PluginPalette.accent.opacity(0.42)
                        : (hovered ? PluginPalette.accent.opacity(0.28) : PluginPalette.border),
                    lineWidth: 1
                )
        )
        .animation(reduceMotion ? nil : PluginMotion.feedback, value: hovered)
        .onHover { hovered = $0 }
    }
}
