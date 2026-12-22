import AppKit
import SwiftUI
import OneBoardCore
import OneBoardDesignSystem

@MainActor struct ToolClientSettings: View {
    @ObservedObject var model: ToolAccessController
    @ObservedObject private var manager = ToolClientManager.shared
    @State private var detail: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(L10n.tr("客户端管理")).font(.system(size: 14, weight: .semibold)).accessibilityAddTraits(.isHeader)
                if model.status == .listening {
                    Text(L10n.tr("服务运行中")).font(.caption).foregroundStyle(SettingsPalette.accent)
                } else if model.status == .paused {
                    Text(L10n.tr("已暂停")).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if manager.busy { ProgressView().controlSize(.small) }
                Button(L10n.tr("重新检测")) { manager.refresh() }
                    .disabled(manager.busy).accessibilityIdentifier("access.scan")
            }
            SettingsCard {
                VStack(spacing: 0) {
                    if manager.clients.isEmpty && !manager.busy {
                        Text(L10n.tr("未发现可配置的客户端。安装后可重新检测。"))
                            .foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 16)
                    }
                    ForEach(manager.clients) { client in
                        if client.id != manager.clients.first?.id { Divider() }
                        row(client)
                    }
                }.padding(.horizontal, 16)
            }
            if let message = manager.message {
                Label(message, systemImage: "info.circle").foregroundStyle(.secondary)
            } else {
                Text(L10n.tr("点击一键配置即可连接，全部移除后自动停止本机服务。"))
                    .font(.system(size: 12)).foregroundStyle(.secondary)
            }
        }
        .onAppear { manager.refresh() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didLaunchApplicationNotification)) {
            manager.refreshIfRelevant($0)
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didTerminateApplicationNotification)) {
            manager.refreshIfRelevant($0)
        }
    }

    private func row(_ client: ToolClient) -> some View {
        let connected = model.connections.first { client.matches($0.client) }
        return VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 10) {
                Image(systemName: client.version == nil ? "terminal" : "macwindow")
                    .foregroundStyle(.secondary).frame(width: 22)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(client.title).fontWeight(.medium).fixedSize()
                        if let version = client.version {
                            Text(version).lineLimit(1).font(.caption).foregroundStyle(.secondary)
                        }
                        if client.cli { Text("CLI").font(.caption).foregroundStyle(.secondary) }
                    }
                    Text(status(client, connected != nil))
                        .font(.system(size: 12)).foregroundStyle(connected == nil ? Color.secondary : SettingsPalette.accent)
                        .accessibilityIdentifier("access.state." + client.id)
                }
                Spacer(minLength: 2)
                HStack(spacing: 6) {
                    Button(detail == client.id ? L10n.tr("收起") : L10n.tr("诊断")) {
                        detail = detail == client.id ? nil : client.id
                        if detail != nil { manager.refresh() }
                    }.accessibilityIdentifier("access.diagnose." + client.id)
                    if client.canUndo {
                        Button(L10n.tr("还原")) { manager.apply(.restore, to: client) }
                            .help(L10n.tr("恢复上一次变更前的配置并断开当前连接"))
                            .accessibilityIdentifier("access.undo." + client.id)
                    }
                    if client.canCopy {
                        Button(L10n.tr("复制配置")) { manager.copy(client) }
                    }
                    if client.state == .missing || client.state == .stale {
                        Button(client.managed ? L10n.tr("修复") : L10n.tr("一键配置")) { manager.apply(.configure, to: client) }
                            .buttonStyle(SettingsActionStyle(prominent: true))
                            .accessibilityIdentifier("access.configure." + client.id)
                    }
                    if client.managed && [.current, .stale, .unavailable, .unsupported].contains(client.state) {
                        Button(L10n.tr("移除")) { manager.apply(.remove, to: client) }
                            .help(L10n.tr("移除 OneBoard 服务并断开当前连接"))
                            .accessibilityIdentifier("access.remove." + client.id)
                    }
                }.fixedSize().disabled(manager.busy)
            }
            if detail == client.id {
                Text(diagnosis(client, connected))
                    .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 32)
            }
        }.padding(.vertical, 11)
    }

    private func status(_ client: ToolClient, _ connected: Bool) -> String {
        if client.interrupted { return L10n.tr("上次配置中断") }
        switch client.state {
        case .current: return connected ? L10n.tr("已连接") : L10n.tr("已配置，未连接")
        case .missing: return client.managed ? L10n.tr("配置缺失") : L10n.tr("已安装，未配置")
        case .stale: return L10n.tr("服务路径已变更")
        case .conflict: return L10n.tr("同名配置受保护")
        case .unsupported: return L10n.tr("此版本需手动添加")
        case .interrupted: return L10n.tr("上次配置中断")
        default: return L10n.tr("配置不可用")
        }
    }

    private func diagnosis(_ client: ToolClient, _ connection: AccessConnection?) -> String {
        if client.interrupted {
            return client.canUndo ? L10n.tr("已写入新配置。可还原上一次变更，或重新加载客户端。")
                                  : L10n.tr("现有配置与写入前一致，可重新执行操作。")
        }
        switch client.state {
        case .current:
            if let connection {
                return connection.client.verified ? L10n.format("当前允许使用 %@。", connection.grant.summary)
                    : L10n.tr("连接已建立。标准流无法证明上游身份，本次只开放 JSON 格式化。")
            }
            if !model.enabled { return L10n.tr("本机服务尚未启动。请点击一键配置或重新检测。") }
            if !model.formatAvailable { return L10n.tr("请在插件中安装并启用文本工具，再重新连接。") }
            if client.running {
                return L10n.tr("请在客户端重新加载 MCP 服务或重启客户端。")
            }
            return L10n.tr("已找到配置。请启动客户端，在 MCP 服务中连接 OneBoard。")
        case .missing: return client.managed ? L10n.tr("未找到原有条目。修复后请重新加载客户端。")
                          : L10n.tr("可添加本机 OneBoard 服务。配置前将备份本次变更。")
        case .stale: return L10n.tr("原配置仍指向旧的 OneBoard。修复后请重新加载客户端。")
        case .conflict: return L10n.tr("已有同名服务或条目曾被手动修改，未覆盖。请在客户端中核对。")
        case .unsafe: return L10n.tr("无法安全读取配置。请检查文件权限、所有者和符号链接。")
        case .tooLarge: return L10n.tr("配置文件超出自动编辑范围，请在客户端中管理服务。")
        case .invalid: return L10n.tr("配置格式不受支持或存在重复字段。请在客户端中检查配置。")
        case .unsupported: return L10n.tr("此版本无法自动配置。复制配置后在客户端的 MCP 设置中添加服务。")
        case .interrupted: return L10n.tr("中断后文件又有变更，已保留原件。请在客户端中核对。")
        case .unavailable: return L10n.tr("无法验证本机桥接程序，请检查 OneBoard 安装。")
        }
    }
}
