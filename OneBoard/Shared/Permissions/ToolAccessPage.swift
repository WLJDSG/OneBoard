import SwiftUI
import OneBoardCore
import OneBoardDesignSystem

@MainActor
struct ToolAccessPage: View {
    @ObservedObject var model: ToolAccessController
    private var busy: Bool { model.request != nil || model.confirmation != nil }

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        if let banner = statusBanner {
                            Label(banner, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
                        }
                        if let notice = model.notice {
                            Label(notice, systemImage: "info.circle").foregroundStyle(.secondary)
                        }
                        if model.hasBlockedClients {
                            Button(L10n.tr("恢复所有已撤权客户端的基础访问")) { model.restoreBasicAccess() }
                                .accessibilityIdentifier("access.restoreBasic")
                        }
                        if let request = model.request { requestCard(request) }
                        else if let call = model.confirmation { confirmationCard(call) }
                        if !busy {
                            ToolClientSettings(model: model)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .padding(.vertical, 16)
                    .id("accessTop")
                }
                .scrollIndicators(.hidden).hideAppKitScrollIndicators()
                .onChange(of: model.request?.id) { _, _ in proxy.scrollTo("accessTop", anchor: .top) }
                .onChange(of: model.confirmation?.id) { _, _ in proxy.scrollTo("accessTop", anchor: .top) }
                .onChange(of: model.notice) { _, _ in proxy.scrollTo("accessTop", anchor: .top) }
            }
        }
        .padding(.horizontal, 28)
        .padding(.bottom, 14)
        .buttonStyle(SettingsActionStyle())
        .font(.system(size: 13))
        .onDisappear { model.dismissPrompt() }
    }

    private var statusBanner: String? {
        switch model.status {
        case .paused: return L10n.tr("当前登录会话已暂停，请解锁后重新连接。")
        case .unavailable: return L10n.tr("无法启动本机服务，请检查应用安装和安全模式。")
        case .storageError: return L10n.tr("访问记录无法安全读写，连接已关闭。请检查磁盘空间和目录权限。")
        default: return nil
        }
    }

    func heading(_ title: String) -> some View {
        Text(title).font(.system(size: 14, weight: .semibold)).accessibilityAddTraits(.isHeader)
    }

    func clientLabel(_ client: AccessClient) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 7) {
                Text(client.title).font(.system(size: 14, weight: .semibold)).textSelection(.enabled)
                if client.verified {
                    Label(L10n.tr("身份已验证"), systemImage: "checkmark.seal.fill")
                        .foregroundStyle(SettingsPalette.accent).font(.system(size: 12))
                }
            }
            let tag = String(client.id.uuidString.prefix(6))
            if let profile = client.profile {
                Text(L10n.format("%@ 配置 · 连接 %@", profile, tag)).foregroundStyle(.secondary)
            } else {
                Text(L10n.format("本机连接 %@", tag)).foregroundStyle(.secondary)
            }
        }
    }

    func countdown(_ end: Date) -> some View {
        HStack(spacing: 4) {
            Image(systemName: "clock")
                .font(.system(size: 10.5, weight: .medium))
            Text(end, style: .timer)
                .font(.system(size: 11.5, weight: .medium))
                .monospacedDigit()
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(SettingsPalette.hover, in: Capsule())
        .fixedSize()
    }
}
