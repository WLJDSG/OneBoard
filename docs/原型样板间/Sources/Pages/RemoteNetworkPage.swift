import SwiftUI

/// 仅为样板间提供场景数据。没有登录表单、联网、凭据和真实的云端资源。
struct RemoteNetworkDemo {
    enum Network: String, CaseIterable {
        case mobile = "手机 5G", home = "同一 Wi-Fi", ipv4 = "仅 IPv4"
        case slow = "iCloud 延迟", blocked = "直连受限"
    }
    enum Backup { case off, browser, ready, pending, failed, paused }
    enum Usage: String, CaseIterable {
        case normal = "低于停用线", limit = "达到停用线", unknown = "用量未知"
    }
    enum Session { case idle, requesting, viewing }
    enum Route: String {
        case local = "局域网直连", v6 = "IPv6 直连", v4 = "IPv4 直连"
        case disabled = "跨网已关闭", missing = "邀请未送达", blocked = "无法直连"
        case relay = "加密中继", suspended = "中继已暂停"
        var reachable: Bool { self == .local || self == .v6 || self == .v4 || self == .relay }
    }

    var network: Network = .mobile
    var enabled = true
    var backup: Backup = .off
    private(set) var synced = false
    var session: Session = .idle
    var usage: Usage = .normal
    var requestRelay = false
    private(set) var relayAuthorized = false
    var relayEnabled = false
    private(set) var priorBackup: Backup = .off

    var route: Route {
        if network == .home { return .local }
        guard enabled else { return .disabled }
        switch network {
        case .home: return .local
        case .mobile: return .v6
        case .ipv4: return .v4
        case .slow: return backup == .ready ? .v6 : .missing
        case .blocked:
            guard backup == .ready, relayAuthorized, relayEnabled else { return .blocked }
            return usage == .normal ? .relay : .suspended
        }
    }

    var channel: String {
        if network == .home { return "Bonjour" }
        if !enabled { return "仅同网可用" }
        if network == .slow { return backup == .ready ? "Cloudflare" : "等待 iCloud" }
        return "iCloud"
    }

    mutating func changeNetwork(_ value: Network) {
        network = value
        // 样例假设成功重验同一会话，查看者可以随可用路径切换。
        if session != .viewing || !route.reachable { session = .idle }
        syncIfPossible()
    }

    mutating func changeUsage(_ value: Usage) {
        usage = value
        if !route.reachable { session = .idle }
    }

    mutating func setEnabled(_ value: Bool) {
        enabled = value
        if network != .home { session = .idle }
        if value { syncIfPossible() }
    }

    mutating func beginAuthorization(forRelay: Bool = false) {
        priorBackup = backup
        requestRelay = forRelay
        backup = .browser
    }

    mutating func cancelAuthorization(failed: Bool = false) {
        backup = failed && priorBackup != .ready ? .failed : priorBackup
        requestRelay = false
    }

    mutating func completeDemoAuthorization() {
        guard backup == .browser else { return }
        relayAuthorized = requestRelay
        relayEnabled = requestRelay
        backup = .pending
        syncIfPossible()
    }

    mutating func resumeBackup() {
        guard backup == .paused else { return }
        backup = .pending
        syncIfPossible()
    }

    private mutating func syncIfPossible() {
        // 手机还没有新地址时，不能指望它通过陌生的 Worker 获得第一次邀请。
        guard backup == .pending, enabled, synced || network != .slow else { return }
        synced = true
        backup = .ready
    }
}

@MainActor
struct RemoteNetworkPage: View {
    @State private var demo: RemoteNetworkDemo
    @StateObject private var viewer = RemoteDemo()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(overlay: String?) {
        var initial = RemoteNetworkDemo()
        if overlay == "cloudflare" { initial.beginAuthorization() }
        if overlay == "relay" {
            initial.beginAuthorization(forRelay: true)
            initial.completeDemoAuthorization()
            initial.changeNetwork(.blocked)
        }
        _demo = State(initialValue: initial)
    }

    var body: some View {
        HStack(spacing: 38) {
            VStack(spacing: 15) {
                mac
                HStack(spacing: 10) {
                    Text("模拟网络").font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                    SettingsSegmentedPicker(
                        selection: Binding(get: { demo.network }, set: { demo.changeNetwork($0) }),
                        options: RemoteNetworkDemo.Network.allCases.map { SettingsPickerOption($0, $0.rawValue) },
                        compact: true
                    )
                }.disabled(demo.backup == .browser)
                if demo.enabled && demo.backup == .ready && demo.relayEnabled {
                    HStack(spacing: 10) {
                        Text("模拟用量").font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                        SettingsSegmentedPicker(
                            selection: Binding(get: { demo.usage }, set: { demo.changeUsage($0) }),
                            options: RemoteNetworkDemo.Usage.allCases.map { SettingsPickerOption($0, $0.rawValue) },
                            compact: true
                        )
                    }
                }
            }.frame(width: 586)
            VStack(spacing: 9) {
                Image(systemName: demo.route == .relay ? "cloud.fill" : (demo.route.reachable ? "arrow.left.arrow.right" : "wifi.exclamationmark"))
                    .font(.system(size: 19, weight: .semibold))
                HStack(spacing: 7) {
                    ForEach(0..<9, id: \.self) { _ in Circle().frame(width: 4, height: 4) }
                }
                Text(demo.route.rawValue).font(.system(size: 12, weight: .semibold))
                if demo.route == .relay { Text("Cloudflare").font(.caption) }
            }
            .foregroundStyle(demo.route.reachable ? SettingsPalette.accent : .secondary)
            .frame(width: 105)
            RemoteDeviceFrame { phone }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: demo.backup)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: demo.session)
    }

    private var mac: some View {
        VStack(spacing: 0) {
            HStack {
                RemoteTrafficLights()
                Spacer()
                Label("工作室 Mac", systemImage: "macmini").foregroundStyle(.secondary)
            }.padding(21)
            Group {
                switch demo.session {
                case .requesting: request
                case .viewing: sharing
                case .idle:
                    if demo.backup == .browser { browserPreview } else { settings }
                }
            }.padding(.horizontal, 32).padding(.bottom, 30)
        }
        .frame(width: 586)
        .background(SettingsPalette.surface, in: .rect(cornerRadius: 19))
        .overlay(RoundedRectangle(cornerRadius: 19).strokeBorder(SettingsPalette.border))
    }

    private var settings: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text("远程访问").font(.system(size: 25, weight: .bold))
            HStack(spacing: 14) {
                Image(systemName: "globe").font(.system(size: 27, weight: .medium))
                    .foregroundStyle(SettingsPalette.accent)
                    .frame(width: 48, height: 48)
                    .background(SettingsPalette.accent.opacity(0.12), in: .rect(cornerRadius: 13))
                copy("允许跨网连接", demo.enabled ? "已配对设备可在其他网络发起请求。" : "目前只接受同一局域网的连接。")
                Spacer()
                Toggle("允许跨网连接", isOn: Binding(get: { demo.enabled }, set: { demo.setEnabled($0) }))
                    .labelsHidden().toggleStyle(.switch)
            }
            .padding(16).background(SettingsPalette.canvas, in: .rect(cornerRadius: 14))
            line("wifi", .blue, "附近设备", "在同一局域网自动发现这台 Mac。") {
                badge("已开启", ready: true)
            }
            if demo.enabled {
                Divider()
                line("icloud.fill", .cyan, "iCloud", "同一 Apple 账户的设备通过 iCloud 交换连接邀请。") {
                    badge(demo.network == .slow ? "响应慢" : "可用", ready: demo.network != .slow)
                }
                Divider()
                line("cloud.sun.fill", .orange, "Cloudflare", backupDescription) {
                    backupButton
                }
                if demo.backup == .ready {
                    Divider()
                    line("arrow.triangle.branch", SettingsPalette.accent, "直连失败时自动中继", relayDescription) {
                        if demo.relayAuthorized {
                            Toggle("自动中继", isOn: $demo.relayEnabled).labelsHidden().toggleStyle(.switch)
                        } else {
                            Button("授权中继") { demo.beginAuthorization(forRelay: true) }.buttonStyle(SettingsActionStyle())
                        }
                    }
                }
            }
            Divider()
            Label("共享屏幕前需在这台 Mac 上确认。", systemImage: "lock.shield")
                .foregroundStyle(.secondary).font(.system(size: 12))
        }
    }

    private var backupDescription: String {
        switch demo.backup {
        case .off, .browser: return "可选。用自己的账户传递邀请或中继加密画面。"
        case .ready: return "已连接个人账户，可在 iCloud 延迟时传递邀请。"
        case .pending: return "等待同步。将两台设备接入同一 Wi-Fi，或等待 iCloud 恢复。"
        case .failed: return "备用服务暂时无法访问。仍可使用 iCloud 或局域网。"
        case .paused: return "已停用。云端服务保留在你的账户中。"
        }
    }

    private var relayDescription: String {
        guard demo.relayEnabled else { return "关闭时只尝试设备直连。" }
        switch demo.usage {
        case .normal: return "本月账户用量约 126 GB，预计用到 800 GB 时暂停中继。"
        case .limit: return "本月账户用量已达 800 GB，暂停中继。仍可直连。"
        case .unknown: return "暂时无法核对账户用量，暂停中继。仍可直连。"
        }
    }

    @ViewBuilder private var backupButton: some View {
        switch demo.backup {
        case .off, .browser:
            Button { demo.beginAuthorization() } label: {
                Label("连接 Cloudflare", systemImage: "arrow.up.right.square")
            }.buttonStyle(SettingsActionStyle())
        case .ready, .pending:
            Button("停用") { demo.backup = .paused }.buttonStyle(SettingsActionStyle())
        case .failed:
            Button("重试") { demo.beginAuthorization() }.buttonStyle(SettingsActionStyle())
        case .paused:
            Button("重新启用") { demo.resumeBackup() }.buttonStyle(SettingsActionStyle())
        }
    }

    private var browserPreview: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 10) {
                Image(systemName: "cloud.sun.fill").foregroundStyle(.orange).font(.system(size: 28))
                Text("连接 Cloudflare").font(.system(size: 23, weight: .bold))
                Spacer()
                Text("授权流程预览").foregroundStyle(.secondary)
            }
            Text("前往 Cloudflare 官网登录并授权，完成后自动返回 OneBoard。")
                .font(.system(size: 15)).fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 15) {
                Label("dash.cloudflare.com", systemImage: "lock.fill")
                    .font(.system(size: 13, weight: .semibold, design: .monospaced))
                Divider()
                copy("创建邀请服务", "使用你账户的 Workers 和 Durable Objects 配额，传递加密邀请。")
                copy("需要脚本编辑权限", "授权范围可能包含所选账户内的其他 Worker。")
                Divider()
                HStack {
                    copy("直连失败时自动中继", "允许管理 TURN 密钥、读取账户用量。加密数据将经 Cloudflare 转发。")
                    Spacer()
                    Toggle("自动中继", isOn: $demo.requestRelay).labelsHidden().toggleStyle(.switch)
                }
                Text("账户每月共享 1,000 GB 免费额度，超出后每 GB 收费 0.05 美元。OneBoard 预计用到 800 GB 时暂停中继，用量统计有延迟，仍可能产生费用。")
                    .font(.system(size: 12.5)).fixedSize(horizontal: false, vertical: true)
            }
            .padding(18).background(SettingsPalette.canvas, in: .rect(cornerRadius: 14))
            HStack {
                Button("模拟服务不可达") { demo.cancelAuthorization(failed: true) }.foregroundStyle(.secondary)
                Spacer()
                Button("取消") { demo.cancelAuthorization() }.buttonStyle(SettingsActionStyle())
                Button("模拟完成授权") { demo.completeDemoAuthorization() }
                    .buttonStyle(SettingsActionStyle(prominent: true))
            }
        }
    }

    private var request: some View {
        VStack(alignment: .leading, spacing: 19) {
            Text("允许 iPhone 查看主显示器？").font(.system(size: 22, weight: .bold))
            Label("已配对  ·  \(demo.route.rawValue)", systemImage: "iphone").foregroundStyle(.secondary)
            HStack(spacing: 14) {
                RemoteAction(label: "拒绝", symbol: "") { demo.session = .idle }
                RemoteAction(label: "允许查看", symbol: "eye", strong: true) { demo.session = .viewing }
            }
        }
    }

    private var sharing: some View {
        VStack(alignment: .leading, spacing: 18) {
            Label("正在共享主显示器", systemImage: "display.2").font(.title2.bold())
            Text("iPhone  ·  \(demo.route.rawValue)  ·  仅查看").foregroundStyle(.secondary)
            RemoteAction(label: "停止共享", symbol: "stop.fill") { demo.session = .idle }
        }
    }

    private var phone: some View {
        VStack(spacing: 0) {
            RemotePhoneStatus(cellular: demo.network != .home)
            Text("我的设备").font(.system(size: 17, weight: .semibold)).padding(.top, 15)
            Spacer()
            if demo.session == .viewing {
                RemoteCanvasView(session: viewer).allowsHitTesting(false)
                    .frame(width: 276, height: 173).clipShape(.rect(cornerRadius: 10))
            } else {
                // 设备图标使用离线插画，授权前不显示桌面内容。
                VStack(spacing: 0) {
                    RemoteLandscape(variant: 0).frame(width: 162, height: 100)
                        .clipShape(.rect(cornerRadius: 6)).padding(5)
                        .background(Color(white: 0.09), in: .rect(cornerRadius: 10))
                    Rectangle().fill(.secondary.opacity(0.5)).frame(width: 34, height: 17)
                    Capsule().fill(.secondary).frame(width: 61, height: 4)
                }
            }
            Text("工作室 Mac").font(.system(size: 24, weight: .bold)).padding(.top, 20)
            Text(phoneStatus).font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary).padding(.top, 7)
            Spacer()
            VStack(spacing: 19) {
                HStack {
                    Label(demo.network == .home ? "设备发现" : "连接邀请", systemImage: "antenna.radiowaves.left.and.right")
                    Spacer()
                    Text(demo.channel).foregroundStyle(.secondary)
                }
                HStack {
                    Label(demo.session == .idle && demo.route.reachable ? "预计连接方式" : "连接方式", systemImage: "point.3.connected.trianglepath.dotted")
                    Spacer()
                    Text(demo.route.rawValue).foregroundStyle(.secondary)
                }
            }.font(.system(size: 13, weight: .medium)).padding(16)
                .background(SettingsPalette.canvas, in: .rect(cornerRadius: 13))
                .padding(.horizontal, 18)
            phoneAction.padding(.horizontal, 18).padding(.vertical, 22)
            Capsule().frame(width: 108, height: 4).padding(.vertical, 10)
        }.frame(width: 302, height: 614)
    }

    private var phoneStatus: String {
        switch demo.session {
        case .requesting: return "等待 Mac 确认"
        case .viewing: return "正在查看主显示器"
        case .idle:
            switch demo.route {
            case .disabled: return "请在 Mac 上开启跨网连接"
            case .missing: return "等待 iCloud 恢复或切换到同一 Wi-Fi"
            case .blocked: return "请更换网络后重试"
            case .suspended: return demo.usage == .limit ? "已到中继停用线，请换网络直连" : "账户用量未知，请换网络直连"
            case .relay: return "直连受限，将通过 Cloudflare 中继"
            default: return "已配对  ·  可以连接"
            }
        }
    }

    @ViewBuilder private var phoneAction: some View {
        switch demo.session {
        case .requesting:
            RemoteAction(label: "取消请求", symbol: "", height: 45) { demo.session = .idle }
        case .viewing:
            RemoteAction(label: "断开", symbol: "xmark", height: 45) { demo.session = .idle }
        case .idle:
            if demo.route.reachable {
                RemoteAction(label: "连接 Mac", symbol: "arrow.right", strong: true, height: 45) {
                    demo.session = .requesting
                }.disabled(demo.backup == .browser)
            } else {
                RemoteAction(label: "模拟切回同一 Wi-Fi", symbol: "wifi", height: 45) { demo.changeNetwork(.home) }
                    .disabled(demo.backup == .browser)
            }
        }
    }

    private func copy(_ title: String, _ subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.system(size: 15, weight: .semibold))
            Text(subtitle).font(.system(size: 12.5)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func line<Accessory: View>(_ icon: String, _ color: Color, _ title: String, _ subtitle: String,
                                        @ViewBuilder accessory: () -> Accessory) -> some View {
        HStack(spacing: 13) {
            Image(systemName: icon).font(.system(size: 19, weight: .medium))
                .foregroundStyle(color).frame(width: 32)
            copy(title, subtitle)
            Spacer(minLength: 4)
            accessory().fixedSize()
        }
    }

    private func badge(_ title: String, ready: Bool) -> some View {
        Label(title, systemImage: ready ? "checkmark.circle.fill" : "clock.fill")
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(ready ? Color.green : .orange)
    }
}
