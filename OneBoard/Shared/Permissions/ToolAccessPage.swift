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
                        if model.enabled || !model.connections.isEmpty {
                            connectionsSection
                        } else if !busy {
                            introduction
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

    private var introduction: some View {
        VStack(alignment: .leading, spacing: 10) {
            heading(L10n.tr("连接与授权"))
            SettingsCard {
                VStack(spacing: 0) {
                    info("sparkles", L10n.tr("一键配置"), L10n.tr("点击客户端旁的一键配置即可自动启动本机服务，无需手动开启。"))
                    Divider()
                    info("number", L10n.tr("安全能力"), L10n.tr("格式化 JSON 与查看插件列表连接后即可直接使用。"))
                    Divider()
                    info("hand.raised", L10n.tr("敏感操作"), L10n.tr("读取与本地新建待办首次弹窗确认，高危或同步写入始终逐次确认。"))
                }.padding(.horizontal, 16)
            }
        }
    }

    private func info(_ icon: String, _ title: String, _ text: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 16, weight: .medium))
                .foregroundStyle(SettingsPalette.accent).frame(width: 28)
            Text(title).fontWeight(.medium).frame(minWidth: 118, alignment: .leading)
            Text(text).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
        }.padding(.vertical, 18)
    }

    func heading(_ title: String) -> some View {
        Text(title).font(.system(size: 14, weight: .semibold)).accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder private var connectionsSection: some View {
        if !model.connections.isEmpty || !busy {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    heading(L10n.tr("已连接的客户端"))
                    Spacer()
                    if !model.connections.isEmpty {
                        Button(L10n.tr("断开全部")) { model.disconnectAll() }
                            .accessibilityIdentifier("access.disconnectAll")
                    }
                }
                if model.connections.isEmpty {
                    SettingsCard {
                        HStack(spacing: 12) {
                            Image(systemName: "desktopcomputer").font(.title2).foregroundStyle(.secondary)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(L10n.tr("暂无连接")).fontWeight(.medium)
                                Text(L10n.tr("客户端发起调用时会自动连接。")).foregroundStyle(.secondary)
                            }
                            Spacer()
                        }.padding(18)
                    }
                } else {
                    ForEach(model.connections) { connection in connectionCard(connection) }
                }
            }
        }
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

    private func connectionCard(_ connection: AccessConnection) -> some View {
        SettingsCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    clientLabel(connection.client)
                    Spacer()
                    Button(L10n.tr("管理权限")) { model.manage(connection.id) }
                        .disabled(busy).accessibilityIdentifier("access.manage")
                    Button(connection.client.verified ? L10n.tr("撤销授权") : L10n.tr("撤销所有未验证连接的授权")) { model.revoke(connection.id) }
                        .accessibilityIdentifier("access.revoke")
                }
                Divider()
                HStack {
                    Text(connection.grant.summary)
                    Spacer()
                    if connection.grant.rememberCreation { Text(L10n.tr("已记住新建待办权限")) }
                    else if connection.grant.minutes { countdown(connection.deadline) }
                    else { Text(L10n.tr("本次连接")).foregroundStyle(.secondary) }
                }
                if let item = connection.grant.item {
                    Text(L10n.format("已选待办 · %@", item.title)).foregroundStyle(.secondary).lineLimit(2)
                }
            }.padding(16)
        }
    }

    func countdown(_ end: Date) -> some View {
        Text(end, style: .timer).monospacedDigit().foregroundStyle(.secondary).fixedSize()
    }
}
