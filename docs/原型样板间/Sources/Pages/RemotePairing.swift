import SwiftUI

/// 样例码只用于核对两端 UI。无相机、网络、授权 API 或可用凭据。
@MainActor
struct RemotePairing: View {
    private enum Step { case scan, confirm, active, takeover, blocked, ended }
    @State private var step: Step = .confirm
    @State private var control = false
    @State private var files = false
    @State private var padControl = false
    @State private var padJoined = false
    @State private var code = "386  421"
    @StateObject private var viewer = RemoteDemo()

    var body: some View {
        HStack(spacing: 40) {
            VStack(spacing: 20) {
                VStack(spacing: 0) {
                    HStack {
                        RemoteTrafficLights()
                        Spacer()
                        Label("工作室 Mac", systemImage: "macmini")
                            .font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary)
                    }.padding(20)
                    host.padding(.horizontal, 38).padding(.bottom, 30)
                }
                .frame(width: 538)
                .background(SettingsPalette.surface, in: .rect(cornerRadius: 18))
                .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(SettingsPalette.border))
                Button(simulationTitle) {
                    switch step {
                    case .confirm: step = .blocked
                    case .active where !padControl:
                        padJoined = true
                        step = .takeover
                    default: reset()
                    }
                }.foregroundStyle(SettingsPalette.accent)
            }
            VStack(spacing: 9) {
                Image(systemName: step == .blocked ? "wifi.slash" : "lock.shield")
                    .font(.system(size: 25, weight: .medium))
                HStack(spacing: 8) {
                    ForEach(0..<9, id: \.self) { _ in Circle().frame(width: 4) }
                }
                Text(status).font(.caption)
            }.foregroundStyle(SettingsPalette.accent)
            RemoteDeviceFrame {
                VStack(spacing: 0) {
                    RemotePhoneStatus()
                    Spacer()
                    phone.padding(.horizontal, 19)
                    Spacer()
                    Capsule().frame(width: 108, height: 4).padding(.vertical, 10)
                }.frame(width: 302, height: 614)
            }
        }
    }

    @ViewBuilder private var host: some View {
        VStack(alignment: .leading, spacing: 21) {
            switch step {
            case .confirm:
                Text("允许这台 iPhone 连接吗？").font(.system(size: 24, weight: .bold))
                Text("请核对两端的配对码，并选择本次共享范围。").foregroundStyle(.secondary)
                digits
                HStack(spacing: 12) {
                    Image(systemName: "display").font(.title2).foregroundStyle(SettingsPalette.accent)
                    Text("主显示器")
                    Spacer()
                    Text("整个屏幕").foregroundStyle(.secondary)
                }
                Divider()
                Toggle("允许操作键盘和鼠标", isOn: $control)
                Toggle("允许向 Mac 发送文件", isOn: $files)
                HStack(spacing: 14) {
                    RemoteAction(label: "拒绝", symbol: "") { step = .ended }
                    RemoteAction(label: control ? "允许控制" : "允许查看", symbol: "checkmark", strong: true) { step = .active }
                }.padding(.top, 6)
            case .active:
                Label("正在共享主显示器", systemImage: "display.2").font(.title2.bold())
                HStack {
                    Label("iPhone", systemImage: "iphone")
                    Spacer()
                    Text(control ? "正在控制" : "仅查看").foregroundStyle(.secondary)
                    if control { Button("收回控制") { control = false }.foregroundStyle(SettingsPalette.accent) }
                }
                if padJoined {
                    HStack {
                        Label("iPad", systemImage: "ipad.landscape")
                        Spacer()
                        Text(padControl ? "正在控制" : "仅查看").foregroundStyle(.secondary)
                        if padControl { Button("收回控制") { padControl = false }.foregroundStyle(SettingsPalette.accent) }
                    }
                }
                Toggle("允许 iPhone 向 Mac 发送文件", isOn: $files)
                RemoteAction(label: "停止共享", symbol: "stop.fill") { step = .ended }
            case .takeover:
                Text("允许 iPad 控制这台 Mac 吗？").font(.title2.bold())
                Text(control ? "同意后，iPhone 将切换为仅查看。" : "iPhone 将保持仅查看。")
                HStack {
                    RemoteAction(label: "拒绝", symbol: "") { step = .active }
                    RemoteAction(label: "交给 iPad", symbol: "ipad.landscape", strong: true) {
                        control = false
                        padControl = true
                        step = .active
                    }
                }
            case .scan:
                Text("用 iPhone 扫码配对").font(.title2.bold())
                Image(systemName: "qrcode").font(.system(size: 115)).frame(maxWidth: .infinity)
                Text("样例二维码  ·  在右侧模拟扫码").foregroundStyle(.secondary).frame(maxWidth: .infinity)
            case .blocked:
                Label("当前网络无法直连", systemImage: "wifi.slash").font(.title2.bold())
                Text("换一个网络，或把两台设备接入同一 Wi-Fi 后重试。").foregroundStyle(.secondary)
                RemoteAction(label: "在同一 Wi-Fi 下重试", symbol: "arrow.clockwise", strong: true) { reset() }
            case .ended:
                Text("未共享屏幕").font(.title2.bold())
                RemoteAction(label: "创建新邀请", symbol: "qrcode", strong: true) { reset() }
            }
        }.font(.system(size: 14)).toggleStyle(.switch)
    }

    private var digits: some View {
        Text(code).font(.system(size: 29, weight: .semibold, design: .monospaced)).tracking(3)
            .foregroundStyle(SettingsPalette.accent).frame(maxWidth: .infinity, minHeight: 72)
            .background(SettingsPalette.accent.opacity(0.08), in: .rect(cornerRadius: 14))
    }

    private var phone: some View {
        VStack(spacing: 22) {
            Image(systemName: step == .blocked ? "wifi.slash" : "macmini")
                .font(.system(size: 43, weight: .medium)).foregroundStyle(SettingsPalette.accent)
                .frame(width: 88, height: 88).background(SettingsPalette.accent.opacity(0.09), in: Circle())
            Text("工作室 Mac").font(.system(size: 22, weight: .bold))
            switch step {
            case .confirm:
                digits
                Text("等待 Mac 确认").foregroundStyle(.secondary)
                Button("取消配对") { step = .ended }.foregroundStyle(SettingsPalette.accent)
            case .scan:
                RemoteAction(label: "模拟扫码", symbol: "qrcode.viewfinder", strong: true) { step = .confirm }
            case .takeover:
                Text("共享已暂停，等待 Mac 确认")
            case .active:
                RemoteCanvasView(session: viewer).allowsHitTesting(false)
                Text((control ? "可控制" : "仅查看") + (files ? "  ·  可发送文件" : ""))
                Button("断开连接") { step = .ended }.foregroundStyle(.red)
            case .blocked: Text("直连失败，请更换网络")
            case .ended: Text("未连接").foregroundStyle(.secondary)
            }
        }
    }

    private var status: String {
        switch step {
        case .scan: return "等待扫码"
        case .confirm: return "核对配对码"
        case .active: return "已直连"
        case .takeover: return "已暂停"
        case .blocked: return "直连失败"
        case .ended: return "已断开"
        }
    }

    private var simulationTitle: String {
        if step == .confirm { return "模拟跨网直连失败" }
        if step == .active && !padControl { return "模拟已获查看权限的 iPad 申请控制" }
        return "重新模拟扫码"
    }

    private func reset() {
        control = false
        padControl = false
        padJoined = false
        files = false
        code = code == "386  421" ? "725  093" : "386  421"
        step = .scan
    }
}
