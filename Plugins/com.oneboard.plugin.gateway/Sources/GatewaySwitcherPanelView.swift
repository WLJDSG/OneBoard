import SwiftUI

enum GatewaySwitcherPanelLayout {
    static let width: CGFloat = 360
    static let size = CGSize(width: 380, height: 440)

    static func height(for profileCount: Int) -> CGFloat {
        let base: CGFloat = 112
        let content: CGFloat = profileCount == 0 ? 150 : CGFloat(profileCount) * 70 + 16
        return min(440, max(240, base + content))
    }

    static func size(for profileCount: Int) -> CGSize {
        CGSize(width: width, height: height(for: profileCount))
    }
}

/// 网关切换面板
struct GatewaySwitcherPanelView: View {
    @StateObject private var viewModel = GatewayViewModel.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            PluginPanelHeader(
                title: PluginHostBridge.localize("网关切换"),
                subtitle: viewModel.displayGateway.isEmpty ? PluginHostBridge.localize("查看状态并选择连接配置") : "当前 · \(viewModel.displayGateway)",
                icon: "network"
            ) {
                PluginPanelIconButton(icon: "arrow.clockwise", title: PluginHostBridge.localize("刷新网络状态")) { viewModel.refresh() }
                    .disabled(viewModel.isRefreshing)
                PluginPanelIconButton(icon: "xmark", title: PluginHostBridge.localize("关闭")) { GatewaySwitcherPanelController.shared.close() }
            }

            Divider().opacity(0.5)

            ScrollView {
                VStack(spacing: 10) {
                    if viewModel.profiles.isEmpty {
                        PluginEmptyState(title: PluginHostBridge.localize("尚未添加网关配置"), subtitle: PluginHostBridge.localize("在管理配置中添加网关和 DNS，再从这里切换。"), icon: "network")
                    }
                    ForEach(viewModel.profiles) { profile in
                        GatewaySwitcherRowCard(
                            profile: profile,
                            isActive: viewModel.activeProfile?.id == profile.id,
                            isSwitching: viewModel.isSwitching,
                            isSwitchingThis: viewModel.switchingProfileID == profile.id,
                            summary: summary(for: profile)
                        ) {
                            guard viewModel.activeProfile?.id != profile.id else { return }
                            viewModel.switchGateway(to: profile)
                        }
                    }
                }
                .padding(14)
            }
            .scrollIndicators(.hidden)
            

            HStack(spacing: 8) {
                Image(systemName: "server.rack")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Text(dnsSummary)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(viewModel.snapshot.dnsServers.joined(separator: ", "))
                Spacer(minLength: 8)
                Button {
                    GatewaySwitcherPanelController.shared.close()
                    PluginHostBridge.openSettings(tab: "gateway")
                } label: {
                    Label(PluginHostBridge.localize("管理配置"), systemImage: "slider.horizontal.3")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .buttonStyle(.plain)
                .foregroundStyle(PluginPalette.accent)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(PluginPalette.hover)
            .overlay(Rectangle().fill(PluginPalette.border).frame(height: 1), alignment: .top)
        }
        .frame(width: GatewaySwitcherPanelLayout.width, height: GatewaySwitcherPanelLayout.height(for: viewModel.profiles.count))
        .background(PluginPalette.elevated)
        .overlay(alignment: .bottom) {
            if let message = viewModel.statusMessage {
                floatingToastView(message: message, kind: viewModel.statusKind)
                    .padding(.horizontal, 14)
                    .padding(.bottom, 44)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: viewModel.statusMessage)
        .onAppear {
            viewModel.refresh()
            viewModel.startPolling()
        }
        .onDisappear {
            viewModel.stopPolling()
            viewModel.clearTransientStatus()
        }
    }

    @ViewBuilder
    private func floatingToastView(message: String, kind: GatewayStatusKind) -> some View {
        switch kind {
        case .error:
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.orange)
                    .padding(.top, 1)
                Text(message)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(PluginPalette.text)
                    .lineLimit(3)
                    .textSelection(.enabled)
                Spacer(minLength: 4)
                Button {
                    viewModel.clearStatus()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 18, height: 18)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.orange.opacity(0.35), lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.14), radius: 14, x: 0, y: 6)

        case .success, .info:
            HStack(spacing: 7) {
                if kind == .success {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 12.5))
                        .foregroundStyle(PluginPalette.teal)
                } else {
                    ProgressView()
                        .controlSize(.small)
                }
                Text(message)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(PluginPalette.text)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 7)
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

    private var dnsSummary: String {
        let servers = viewModel.snapshot.dnsServers
        guard let first = servers.first else {
            return PluginHostBridge.localize("DNS 跟随系统设置")
        }
        if servers.count == 1 {
            return "DNS \(first)"
        }
        return "DNS \(first) +\(servers.count - 1)"
    }

    private func summary(for profile: GatewayProfile) -> String {
        let parts: [String] = [profile.gateway]
        if !profile.dnsServers.isEmpty {
            return (parts + [profile.dnsServers.joined(separator: ", ")]).joined(separator: " · ")
        }
        return parts.joined(separator: " · ")
    }
}

private struct GatewaySwitcherRowCard: View {
    let profile: GatewayProfile
    let isActive: Bool
    let isSwitching: Bool
    let isSwitchingThis: Bool
    let summary: String
    let action: () -> Void

    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(isActive ? PluginPalette.accent.opacity(0.14) : PluginPalette.hover)
                        .frame(width: 34, height: 34)
                    Image(systemName: isActive ? "network.badge.shield.half.filled" : "network")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(isActive ? PluginPalette.accent : PluginPalette.secondary)
                }

                VStack(alignment: .leading, spacing: 2.5) {
                    Text(profile.title)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(PluginPalette.text)
                        .lineLimit(1)
                    Text(summary)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 6)

                if isSwitchingThis {
                    ProgressView().controlSize(.small)
                } else if isActive {
                    Label(PluginHostBridge.localize("当前"), systemImage: "checkmark.circle.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(PluginPalette.accent)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(PluginPalette.accent.opacity(0.12), in: Capsule())
                } else {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(11)
            .contentShape(Rectangle())
            .background(
                RoundedRectangle(cornerRadius: PluginMetrics.cardRadius, style: .continuous)
                    .fill(isActive ? PluginPalette.accent.opacity(0.07) : PluginPalette.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: PluginMetrics.cardRadius, style: .continuous)
                    .strokeBorder(
                        isActive
                            ? PluginPalette.accent.opacity(0.42)
                            : (hovered ? PluginPalette.accent.opacity(0.32) : PluginPalette.border),
                        lineWidth: 1
                    )
            )
        }
        .buttonStyle(.plain)
        .disabled(isSwitching && !isActive)
        .animation(reduceMotion ? nil : PluginMotion.feedback, value: hovered)
        .onHover { hovered = $0 }
    }
}
