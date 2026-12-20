import AppKit
import CoreImage
import SwiftUI

/// 样例码只用于核对两端 UI。无相机、网络、授权 API 或可用凭据。
@MainActor
struct RemotePairing: View {
    private enum Step { case idle, scan, confirm, screen, remembered, preflight, ready, reconnect, active, takeover, blocked }
    private enum Access: String, CaseIterable {
        case ask = "每次确认", trusted = "信任设备", temporary = "限时授权"
    }
    private struct Permission {
        var access: Access = .ask
        var hours = 8
        var input = false
        var files = false
        var away = false
        var keepAwake = false
        var resumeOnLogin = false
        mutating func setAway(_ enabled: Bool) {
            away = enabled
            if enabled { access = .temporary }
            else { keepAwake = false; resumeOnLogin = false }
        }
        var summary: String {
            switch access {
            case .ask: return "每次连接需在这台 Mac 上确认。"
            case .trusted: return "这台设备验证身份后可直接连接，直到你撤销授权。"
            case .temporary: return "\(hours) 小时内验证身份后可直接连接。到期断开，恢复每次确认。"
            }
        }
    }
    private static let sampleCode = "386421"
    private static let preflightDemo = ProcessInfo.processInfo.arguments.contains("--preflight")
    private let isPad = ProcessInfo.processInfo.arguments.contains("--ipad")
    private var device: String { isPad ? "iPad" : "iPhone" }
    private var deviceSymbol: String { isPad ? "ipad" : "iphone" }
    private var secondDevice: String { isPad ? "iPhone" : "iPad" }
    private let highlightIterating: Bool
    @State private var external = true
    @State private var lockHint = false
    private static let rememberedDemo = ProcessInfo.processInfo.arguments.contains("--remembered")
    @State private var step: Step
    @State private var remembered: Bool
    @State private var trustRequested: Bool
    @State private var showResult: Bool
    @State private var inputDenied: Bool
    @State private var lastVerification: String?
    @State private var enteredCode: String
    @State private var inputError: String?
    @State private var saved: Permission
    @State private var draft: Permission
    @State private var networkRestored = false
    @State private var control = false
    @State private var files = false
    @State private var padControl = false
    @State private var padJoined = false
    @State private var code: String
    @StateObject private var viewer = RemoteDemo()

    init(overlay: String?, highlightIterating: Bool) {
        self.highlightIterating = highlightIterating
        let initial: Step
        switch overlay {
        case "pair-open", "pair-code": initial = .scan
        case "pair-confirm": initial = .confirm
        case "pair-screen": initial = .screen
        case "pair-save", "pair-once", "pair-denied", "pair-verified": initial = .active
        case "pair-saved", "pair-legacy": initial = .ready
        default: initial = Self.preflightDemo ? .preflight : Self.rememberedDemo ? .remembered : .idle
        }
        _step = State(initialValue: initial)
        let trusted = (initial == .active && overlay != "pair-once") || overlay == "pair-saved"
        let denied = overlay == "pair-denied"
        let permission = trusted ? Permission(access: .trusted, input: true) : Permission()
        _saved = State(initialValue: initial == .preflight
                       ? Permission(access: .temporary, input: true, away: true, keepAwake: true) : permission)
        _draft = State(initialValue: initial == .remembered ? Permission(access: .temporary, away: true) : Permission())
        _code = State(initialValue: initial == .idle ? "" : Self.sampleCode)
        _enteredCode = State(initialValue: overlay == "pair-code" ? Self.sampleCode : "")
        _remembered = State(initialValue: [Step.ready, .preflight, .remembered].contains(initial) || trusted)
        _trustRequested = State(initialValue: initial == .screen)
        _showResult = State(initialValue: initial == .active && overlay != "pair-verified")
        _inputDenied = State(initialValue: denied)
        _control = State(initialValue: initial == .active && trusted && !denied)
        _lastVerification = State(initialValue: overlay == "pair-verified" ? "09:41" : nil)
    }

    private var highlightPairing: Bool {
        highlightIterating && [Step.idle, .scan, .confirm, .screen, .active, .ready].contains(step)
    }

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
                        .prototypeStatus(.iterating("开启远程与设备授权"), highlightIterating: highlightPairing)
                }
                .frame(width: 538)
                .background(SettingsPalette.surface, in: .rect(cornerRadius: 18))
                .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(SettingsPalette.border))
                HStack(spacing: 16) {
                    if step == .idle || step == .scan {
                        Button("已记住的 \(device)") {
                            disconnect()
                            remembered = true
                            draft = saved
                            step = .remembered
                        }
                    }
                    if step == .confirm {
                        Button("模拟跨网直连失败") { step = .blocked }
                        Button(inputDenied ? "模拟允许辅助功能" : "模拟拒绝辅助功能") { inputDenied.toggle() }
                    } else if step == .active && !padControl && !inputDenied {
                        Button("模拟已获查看权限的 \(secondDevice) 申请控制") {
                            padJoined = true
                            step = .takeover
                        }
                    }
                    if remembered { Button("模拟首次连接") { reset() } }
                    if saved.away && step == .active {
                        Button("模拟断网") {
                            disconnect()
                            networkRestored = false
                            step = .reconnect
                        }
                    }
                    if remembered && saved.access == .temporary && step != .remembered {
                        Button("模拟授权到期") { revoke() }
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
            RemoteDeviceFrame(radius: isPad ? 24 : 40, bezel: isPad ? 12 : 8) {
                VStack(spacing: 0) {
                    if isPad {
                        HStack {
                            Text("9:41")
                            Spacer()
                            Image(systemName: "wifi")
                            Image(systemName: "battery.100")
                        }.font(.caption.bold()).padding(.horizontal, 20).frame(height: 36)
                    } else {
                        RemotePhoneStatus()
                    }
                    if step != .active { Spacer() }
                    phone.frame(maxWidth: isPad ? 350 : 264).padding(.horizontal, 19)
                    if step != .active { Spacer() }
                    Capsule().frame(width: 108, height: 4).padding(.vertical, 10)
                }
                .frame(width: isPad ? 430 : 302, height: isPad ? 570 : 614)
            }
            .prototypeStatus(.iterating("扫码、输码与连接结果"), highlightIterating: highlightPairing)
        }
    }

    @ViewBuilder private var host: some View {
        VStack(alignment: .leading, spacing: 21) {
            switch step {
            case .idle:
                VStack(spacing: 18) {
                    Image(systemName: "display.2").font(.system(size: 38)).foregroundStyle(SettingsPalette.accent)
                    Text("远程桌面").font(.title.bold())
                    Text("让 iPhone 或 iPad 连接这台 Mac。").foregroundStyle(.secondary)
                    RemoteAction(label: "开启远程", symbol: "qrcode", strong: true) { openPairing() }
                        .frame(width: 220).padding(.top, 6)
                }.frame(maxWidth: .infinity).padding(.vertical, 20)
            case .scan:
                VStack(spacing: 14) {
                    Text("扫码连接这台 Mac").font(.title2.bold())
                    sampleQR
                    Text("一次性配对码").foregroundStyle(.secondary)
                    Text("\(code.prefix(3)) \(code.suffix(3))")
                        .font(.system(size: 29, weight: .semibold, design: .monospaced)).tracking(3)
                        .foregroundStyle(SettingsPalette.accent)
                    RemoteAction(label: "关闭", symbol: "") { disconnect() }
                        .frame(width: 210).padding(.top, 6)
                }.frame(maxWidth: .infinity)
            case .preflight:
                preflight
            case .remembered:
                permissions
            case .ready:
                Label(saved.access == .ask ? "已记住的 \(device)" : "已授权的 \(device)", systemImage: deviceSymbol)
                    .font(.title2.bold())
                Text(saved.summary).foregroundStyle(.secondary)
                if saved.away {
                    Label("外出模式已开启", systemImage: "suitcase").foregroundStyle(SettingsPalette.accent)
                    if saved.keepAwake { Label("接电时防止闲置睡眠", systemImage: "powerplug") }
                    if saved.resumeOnLogin { Label("登录后恢复待命", systemImage: "person.crop.circle") }
                }
                if saved.access != .ask {
                    connectionChecks
                    if saved.files { Label("允许发送文件", systemImage: "doc") }
                    Button("出门前自检") { lockHint = false; step = .preflight }.foregroundStyle(SettingsPalette.accent)
                }
                HStack(spacing: 12) {
                    if saved.access != .ask {
                        RemoteAction(label: "撤销授权", symbol: "lock") { revoke() }
                    }
                    RemoteAction(label: "管理授权", symbol: "slider.horizontal.3", strong: true) {
                        draft = saved
                        step = .remembered
                    }
                }
            case .reconnect:
                Label(networkRestored ? "网络已恢复" : "共享已中断",
                      systemImage: networkRestored ? "wifi" : "wifi.slash").font(.title2.bold())
                Text(networkRestored ? "等待 \(device) 重新验证身份。" : "授权仍有效，网络恢复后可重新请求连接。")
                    .foregroundStyle(.secondary)
                HStack(spacing: 12) {
                    RemoteAction(label: "撤销授权", symbol: "lock") { revoke() }
                    if !networkRestored {
                        RemoteAction(label: "模拟网络恢复", symbol: "wifi", strong: true) { networkRestored = true }
                    }
                }
            case .confirm:
                firstAuthorization
            case .screen:
                HStack {
                    Text("选择要共享的屏幕").font(.title2.bold())
                    Spacer()
                    Text("系统选屏示意").font(.callout).foregroundStyle(.secondary)
                }
                Label("\(device) · \(trustRequested ? "保存并信任" : "仅本次连接")", systemImage: deviceSymbol)
                VStack(spacing: 10) {
                    RemoteCanvasView(session: viewer).allowsHitTesting(false)
                        .frame(width: 288).clipShape(.rect(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(SettingsPalette.accent, lineWidth: 3))
                    Label("主显示器", systemImage: "checkmark.circle.fill").foregroundStyle(SettingsPalette.accent)
                }.frame(maxWidth: .infinity)
                HStack(spacing: 14) {
                    RemoteAction(label: "取消", symbol: "") { disconnect() }
                    RemoteAction(label: "共享", symbol: "display", strong: true) { shareScreen() }
                }
            case .active:
                Label("正在共享主显示器", systemImage: "display.2").font(.title2.bold())
                HStack {
                    Label(device, systemImage: deviceSymbol)
                    Spacer()
                    Text(control ? "可操作前台文稿" : "仅查看").foregroundStyle(.secondary)
                    if !padControl && !inputDenied {
                        Button(control ? "收回控制" : "允许操作") { control.toggle() }
                            .foregroundStyle(SettingsPalette.accent)
                    }
                }
                if padJoined {
                    HStack {
                        Label(secondDevice, systemImage: isPad ? "iphone" : "ipad.landscape")
                        Spacer()
                        Text(padControl ? "正在控制" : "仅查看").foregroundStyle(.secondary)
                        if padControl { Button("收回控制") { padControl = false }.foregroundStyle(SettingsPalette.accent) }
                    }
                }
                if saved.access != .ask { connectionChecks }
                Toggle("本次允许 \(device) 发送文件", isOn: $files)
                HStack(spacing: 12) {
                    if remembered && saved.access != .ask {
                        RemoteAction(label: "撤销授权并断开", symbol: "lock") { revoke() }
                    }
                    RemoteAction(label: "停止共享", symbol: "stop.fill") { disconnect() }
                }
            case .takeover:
                Text("允许 \(secondDevice) 控制这台 Mac 吗？").font(.title2.bold())
                Text(control ? "同意后，\(device) 将切换为仅查看。" : "\(device) 将保持仅查看。")
                HStack {
                    RemoteAction(label: "拒绝", symbol: "") { step = .active }
                    RemoteAction(label: "交给 \(secondDevice)", symbol: isPad ? "iphone" : "ipad.landscape", strong: true) {
                        control = false
                        padControl = true
                        step = .active
                    }
                }
            case .blocked:
                Label("当前网络无法直连", systemImage: "wifi.slash").font(.title2.bold())
                Text("换一个网络，或把两台设备接入同一 Wi-Fi 后重试。").foregroundStyle(.secondary)
                RemoteAction(label: "在同一 Wi-Fi 下重试", symbol: "arrow.clockwise", strong: true) {
                    if remembered { disconnect() } else { openPairing() }
                }
            }
        }.font(.system(size: 14)).toggleStyle(.switch)
    }

    private var firstAuthorization: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Label("\(device) 请求连接", systemImage: deviceSymbol).font(.title2.bold())
                Spacer()
                RemoteGlyph("xmark", "拒绝连接") { disconnect() }
            }
            Text("仅本次连接可查看所选屏幕，断开后不保存设备。")
            Text("保存并信任后，这台 \(device) 每次验证本机身份即可查看屏幕、操作受支持的前台文稿，无需 Mac 再确认，直到撤销授权。文件传输需单独允许。")
                .fixedSize(horizontal: false, vertical: true)
            Divider()
            connectionChecks
            Divider()
            Text("下一步在系统选屏窗口确认共享。").font(.callout).foregroundStyle(.secondary)
            HStack(spacing: 12) {
                RemoteAction(label: "仅本次连接", symbol: "") { selectScope(trust: false) }
                RemoteAction(label: "保存并信任", symbol: "checkmark.shield", strong: true) { selectScope(trust: true) }
            }
        }
    }

    private var connectionChecks: some View {
        VStack(alignment: .leading, spacing: 12) {
            result("无人值守", saved.access == .ask ? "待授权" : "已授权", "需 Mac 已登录、清醒且未锁屏")
            if inputDenied {
                result("文稿操作", "系统拒绝", "仅可查看，在系统设置中允许辅助功能")
            } else {
                result("文稿操作", saved.input ? "已授权" : "待授权",
                       saved.input ? "仅限支持的前台文稿" : "需授予设备操作权限")
            }
            result("跨网直连", "未验证", "需异网实测，直连失败后停止")
            result("按需唤醒", "未验证", "同网尝试，需 Mac 支持网络唤醒")
            result("锁屏系统认证", "不可用", "需在 Mac 上解锁后再连接")
        }
    }

    private var preflight: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                Text("出门前自检").font(.system(size: 23, weight: .bold))
                Spacer()
                SettingsSegmentedPicker(selection: $external, options: [
                    SettingsPickerOption(false, "同网"), SettingsPickerOption(true, "异网")
                ])
            }
            HStack {
                Label("已记住的 \(device)", systemImage: deviceSymbol)
                Spacer()
                Text("示例 · 09:41 检查").font(.callout).foregroundStyle(.secondary)
            }
            Divider()
            result("屏幕录制", "已授权", "仍需在手机上确认画面变化")
            result("辅助功能", inputDenied ? "系统拒绝" : saved.input ? "已授权" : "未验证",
                   saved.input && !inputDenied ? "允许操作指定文稿" : "目前仅允许观看")
            result("设备与有效期", "已授权", saved.access == .trusted ? "信任设备 · 直到撤销" : "限时授权 · \(saved.hours) 小时")
            result("电源与待机", saved.keepAwake ? "通过" : "受限", saved.keepAwake ? "接电防闲置睡眠已开启" : "尚未开启接电防闲置睡眠")
            Divider()
            result("共享与账户", "未验证", "核对系统允许访问的账户")
            result("实际连接", external ? "未验证" : "通过", external ? "使用蜂窝网络单独测试" : "已在同一网络核对动态画面")
            result("锁屏恢复", lockHint ? "受限" : "未验证", lockHint ? "手机已验证，Mac 仍处于锁屏" : "在 Mac 旁测试原文稿与键鼠")
            result("结束后回锁", "未验证", "分别测试结束与断线")
            Divider()
            Label("请在 Mac 旁保留本机解锁方式。", systemImage: "lock")
                .foregroundStyle(.secondary)
            HStack(spacing: 12) {
                RemoteAction(label: "返回", symbol: "chevron.left") { step = .ready }
                RemoteAction(label: lockHint ? "重置示例" : "模拟锁屏后重连", symbol: "faceid", strong: true) {
                    lockHint.toggle()
                }
            }
        }.onChange(of: external) { _, _ in lockHint = false }
    }

    private func result(_ name: String, _ state: String, _ hint: String) -> some View {
        HStack(spacing: 12) {
            Text(name).frame(width: 104, alignment: .leading)
            Text(state).fontWeight(.medium).frame(width: 68, alignment: .leading)
                .foregroundStyle(state == "通过" ? Color.green : state == "已授权" ? SettingsPalette.accent :
                                 state == "系统拒绝" ? Color.red :
                                 state == "受限" || state == "不可用" ? Color.orange : Color.secondary)
            Text(hint).font(.callout).foregroundStyle(.secondary)
        }
    }

    private var permissions: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text("这台 \(device) 的连接权限").font(.system(size: 22, weight: .bold))
                Spacer()
                Button { draft.setAway(!draft.away) } label: {
                    Label("外出模式", systemImage: draft.away ? "suitcase.fill" : "suitcase")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(draft.away ? SettingsPalette.accent : Color.primary)
                        .padding(.horizontal, 12).frame(height: 32)
                        .background(draft.away ? SettingsPalette.accent.opacity(0.12) : Color.primary.opacity(0.06),
                                    in: .rect(cornerRadius: 10))
                }.buttonStyle(.plain)
                .accessibilityAddTraits(draft.away ? .isSelected : [])
            }
            HStack(spacing: 10) {
                Label("已记住的设备", systemImage: deviceSymbol)
                Spacer()
                Label("主显示器", systemImage: "display").foregroundStyle(.secondary)
            }
            Divider()
            SettingsSegmentedPicker(selection: $draft.access, options: Access.allCases.map {
                SettingsPickerOption($0, $0.rawValue)
            })
            .onChange(of: draft.access) { _, mode in
                if mode != .temporary { draft.setAway(false) }
            }
            if draft.access == .temporary {
                HStack {
                    Text("授权时长")
                    Spacer()
                    SettingsSegmentedPicker(selection: $draft.hours, options: [1, 8, 24].map {
                        SettingsPickerOption($0, "\($0) 小时")
                    })
                }
            }
            Text(draft.summary).font(.system(size: 13)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if draft.access != .ask {
                Divider()
                setting("允许操作前台文稿", value: $draft.input)
                setting("允许向 Mac 发送文件", value: $draft.files)
                if draft.away {
                    Divider()
                    setting("接电时防止闲置睡眠", value: $draft.keepAwake)
                    setting("登录后恢复待命（独立应用）", value: $draft.resumeOnLogin)
                }
                Label("自动锁屏设置保持不变。Mac 锁屏或睡眠时无法连接。", systemImage: "lock")
                    .foregroundStyle(.secondary).font(.system(size: 12))
            }
            HStack(spacing: 12) {
                RemoteAction(label: "取消", symbol: "") { draft = saved; step = .ready }
                RemoteAction(label: draft.away ? "开启外出模式" : "保存授权", symbol: "checkmark", strong: true) {
                    saved = draft.access == .ask ? Permission() : draft
                    step = .ready
                }
            }
        }
    }

    private func setting(_ label: String, value: Binding<Bool>) -> some View {
        HStack {
            Text(label)
            Spacer()
            Toggle(label, isOn: value).labelsHidden()
        }
    }

    private var identityHint: some View {
        VStack(spacing: 8) {
            Label("每次重连都要验证身份", systemImage: "faceid").font(.system(size: 14, weight: .medium))
            Text("系统允许时，网络恢复后会重试连接。\n本机认证仅验证这台 \(device) 上的身份，无法解锁 Mac。")
                .font(.system(size: 13)).foregroundStyle(.secondary)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        }
    }

    /// 二维码内容是样例文本，不含任何可连接的地址或密钥。
    private var qrImage: NSImage? {
        guard let image = CIFilter(name: "CIQRCodeGenerator", parameters: [
            "inputMessage": Data("ONEBOARD DEMO \(code)".utf8)
        ])?.outputImage else { return nil }
        let rep = NSCIImageRep(ciImage: image)
        let result = NSImage(size: rep.size)
        result.addRepresentation(rep)
        return result
    }

    @ViewBuilder private var sampleQR: some View {
        if let qrImage {
            Image(nsImage: qrImage)
                .interpolation(.none).resizable().frame(width: 162, height: 162)
                .padding(14).background(Color.white, in: .rect(cornerRadius: 12))
                .accessibilityLabel("样例二维码")
        } else {
            Image(systemName: "qrcode").font(.system(size: 128))
        }
    }

    private var join: some View {
        VStack(spacing: 18) {
            Text("连接 Mac").font(.system(size: 24, weight: .bold))
            Text("在 Mac 上点「开启远程」").foregroundStyle(.secondary)
            RemoteAction(label: "扫码连接", symbol: "qrcode.viewfinder", strong: true, height: 46) {
                connect(scanned: true)
            }
            HStack(spacing: 12) {
                Rectangle().fill(SettingsPalette.border).frame(height: 1)
                Text("或").foregroundStyle(.secondary)
                Rectangle().fill(SettingsPalette.border).frame(height: 1)
            }
            TextField("6 位配对码", text: $enteredCode)
                .textFieldStyle(.plain).multilineTextAlignment(.center)
                .font(.system(size: 19, weight: .medium, design: .monospaced))
                .frame(height: 46)
                .background(Color.primary.opacity(0.05), in: .rect(cornerRadius: 11))
                .onChange(of: enteredCode) { _, value in
                    enteredCode = String(value.filter { $0.isASCII && $0.isNumber }.prefix(6))
                    inputError = nil
                }
                .onSubmit { if enteredCode.count == 6 { connect(scanned: false) } }
            RemoteAction(label: "连接", symbol: "", height: 44) { connect(scanned: false) }
                .disabled(enteredCode.count != 6)
            if let inputError {
                Text(inputError).foregroundStyle(.red).multilineTextAlignment(.center)
            }
        }
    }

    private var connectionResult: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Label(remembered ? "已保存这台 Mac" : "仅本次连接",
                      systemImage: remembered ? "checkmark.shield" : "display")
                    .font(.system(size: 14, weight: .semibold))
                Spacer()
                Button("完成") { showResult = false }.foregroundStyle(SettingsPalette.accent)
            }
            if remembered {
                Text("下次验证本机身份即可直连。")
                if inputDenied {
                    Text("Mac 拒绝了辅助功能权限，目前仅可查看。").foregroundStyle(.orange)
                }
                Text("同网可尝试唤醒。锁屏后需在 Mac 上解锁。").foregroundStyle(.secondary)
            } else {
                Text("本次结束后不会保存这台 Mac。").foregroundStyle(.secondary)
            }
        }
        .font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
        .padding(14).background(SettingsPalette.accent.opacity(0.08), in: .rect(cornerRadius: 14))
    }

    @ViewBuilder private var phone: some View {
        if step == .idle || step == .scan {
            join
        } else if step == .active {
            VStack(spacing: 15) {
                HStack {
                    Label("工作室 Mac", systemImage: "macmini").font(.headline)
                    Spacer()
                    Text(control ? "可操作文稿" : "仅查看").foregroundStyle(.secondary)
                }
                RemoteCanvasView(session: viewer).allowsHitTesting(control).clipShape(.rect(cornerRadius: 10))
                if showResult { connectionResult }
                if files { Label("可发送文件", systemImage: "doc") }
                verificationRecord
                Spacer()
                Button("断开连接") { disconnect() }.foregroundStyle(.red).padding(.bottom, 20)
            }.padding(.top, 12)
        } else {
            connectionState
        }
    }

    @ViewBuilder private var verificationRecord: some View {
        if let lastVerification {
            Label(step == .ready ? "上次本机验证 · \(lastVerification)" : "本机身份验证通过 · \(lastVerification)",
                  systemImage: "faceid")
                .font(.system(size: 13)).foregroundStyle(.secondary)
        }
    }

    private var connectionState: some View {
        VStack(spacing: 22) {
            Image(systemName: step == .blocked ? "wifi.slash" : "macmini")
                .font(.system(size: 43, weight: .medium)).foregroundStyle(SettingsPalette.accent)
                .frame(width: 88, height: 88).background(SettingsPalette.accent.opacity(0.09), in: Circle())
            Text("工作室 Mac").font(.system(size: 22, weight: .bold))
            switch step {
            case .preflight:
                Label(external ? "蜂窝网络" : "同一局域网", systemImage: external ? "antenna.radiowaves.left.and.right" : "wifi")
                    .foregroundStyle(.secondary)
                if lockHint {
                    Label("Mac 仍处于锁屏", systemImage: "lock.fill").foregroundStyle(.orange)
                    Text("\(device) 身份验证已通过。请在 Mac 上完成系统解锁。")
                        .foregroundStyle(.secondary).multilineTextAlignment(.center)
                } else {
                    Text(external ? "出门前先关闭 Wi-Fi，用蜂窝网络连接这台 Mac。" : "同网已验证。出门前还要用蜂窝网络测试。")
                        .multilineTextAlignment(.center)
                    identityHint
                }
            case .remembered:
                Label("已配对", systemImage: "checkmark.circle").foregroundStyle(.secondary)
                Text("在 Mac 上设置连接权限").foregroundStyle(.secondary)
                if draft.away { identityHint }
            case .ready:
                Label(saved.access == .ask ? "已记住 · 仍需 Mac 确认" : saved.access == .temporary ? "限时授权" : "已保存并信任",
                      systemImage: saved.access == .ask ? "macmini" : "checkmark.shield").foregroundStyle(.secondary)
                verificationRecord
                if saved.away { identityHint }
                RemoteAction(label: "连接", symbol: "faceid", strong: true) { verify() }
                if !saved.away { Text("连接时验证本机身份").foregroundStyle(.secondary) }
            case .reconnect:
                Text(networkRestored ? "网络已恢复" : "等待网络恢复").foregroundStyle(.secondary)
                identityHint
                if networkRestored {
                    RemoteAction(label: "重新验证并连接", symbol: "faceid", strong: true) { verify() }
                }
                Button("取消重连") { disconnect() }.foregroundStyle(SettingsPalette.accent)
            case .confirm, .screen:
                verificationRecord
                Text(step == .confirm ? "等待 Mac 确认连接" : "等待 Mac 选择共享屏幕").foregroundStyle(.secondary)
                Button("取消连接") { disconnect() }.foregroundStyle(SettingsPalette.accent)
            case .takeover:
                Text("共享已暂停，等待 Mac 确认")
            case .blocked: Text("直连失败，请更换网络")
            case .idle, .scan, .active: EmptyView()
            }
        }
    }

    private var status: String {
        switch step {
        case .preflight: return lockHint ? "仍锁定" : "自检中"
        case .remembered: return "设置授权"
        case .ready: return "未连接"
        case .reconnect: return networkRestored ? "待验证" : "已断网"
        case .idle: return "未连接"
        case .scan: return "等待连接"
        case .confirm: return "等待确认"
        case .screen: return "等待共享"
        case .active: return "已直连"
        case .takeover: return "已暂停"
        case .blocked: return "直连失败"
        }
    }

    private func openPairing() {
        code = code.isEmpty ? Self.sampleCode : String(format: "%06d", ((Int(code) ?? 0) + 57397) % 1_000_000)
        enteredCode = ""
        inputError = nil
        step = .scan
    }

    private func connect(scanned: Bool) {
        guard step == .scan else {
            inputError = "请先在 Mac 上开启远程。"
            return
        }
        guard scanned || enteredCode == code else {
            inputError = "配对码不正确，请核对后重试。"
            return
        }
        enteredCode = ""
        inputError = nil
        step = .confirm
    }

    private func selectScope(trust: Bool) {
        trustRequested = trust
        step = .screen
    }

    private func shareScreen() {
        // 将系统选屏成功和首帧到达合为一个模拟事件，取消选屏不会提交信任关系。
        showResult = !remembered
        if trustRequested {
            saved = Permission(access: .trusted, input: true)
            remembered = true
        }
        trustRequested = false
        control = saved.input && !inputDenied
        files = saved.files
        step = .active
    }

    private func verify() {
        // 样机时钟固定为 09:41，重连仅记录这一次模拟的本机验证结果。
        lastVerification = "09:41"
        control = saved.input && !inputDenied
        files = saved.files
        step = saved.access == .ask ? .screen : .active
    }

    private func disconnect() {
        trustRequested = false
        showResult = false
        enteredCode = ""
        inputError = nil
        control = false
        padControl = false
        padJoined = false
        files = false
        step = remembered ? .ready : .idle
    }

    private func revoke() {
        saved = Permission()
        draft = saved
        disconnect()
    }

    private func reset() {
        remembered = false
        inputDenied = false
        lastVerification = nil
        revoke()
    }
}

/// 仅演示添加设备。刷新只替换本次邀请，不影响远程访问设置。
@MainActor
struct RemoteDeviceAdd: View {
    @Binding var nearby: Bool
    let onRequest: () -> Void
    let onConnect: () -> Void
    @State private var code = "386421"
    @State private var entered = ""
    @State private var deadline = Date().addingTimeInterval(90)
    @State private var expired = false

    var body: some View {
        VStack(spacing: 18) {
            SettingsSegmentedPicker(selection: $nearby, options: [
                SettingsPickerOption(false, "连接本机"),
                SettingsPickerOption(true, "附近的 Mac")
            ])
            SettingsCard {
                if nearby { nearbyMac } else { invitation }
            }
        }
        .task(id: deadline) {
            do { try await Task.sleep(for: .seconds(max(0, deadline.timeIntervalSinceNow))) }
            catch { return }
            expired = true
        }
    }

    private var invitation: some View {
        HStack(spacing: 40) {
            Spacer(minLength: 0)
            if expired {
                Image(systemName: "qrcode").font(.system(size: 60)).foregroundStyle(.tertiary)
                    .frame(width: 180, height: 180)
            } else {
                Button {
                    if Date() < deadline { onRequest() } else { expired = true }
                } label: {
                    qrCode.frame(width: 156, height: 156).padding(12)
                        .background(Color.white, in: .rect(cornerRadius: 12))
                }
                .buttonStyle(.plain).accessibilityLabel("模拟扫码连接")
            }
            VStack(alignment: .leading, spacing: 12) {
                if expired {
                    Text("配对码已过期").font(.headline)
                    Button {
                        code = String(format: "%06d", ((Int(code) ?? 0) + 57397) % 1_000_000)
                        deadline = Date().addingTimeInterval(90)
                        expired = false
                    } label: { Label("刷新配对码", systemImage: "arrow.clockwise") }
                        .buttonStyle(SettingsActionStyle(prominent: true))
                } else {
                    Text("扫码或输入六位码").font(.system(size: 15, weight: .medium))
                    Text("\(code.prefix(3)) \(code.suffix(3))")
                        .font(.system(size: 29, weight: .semibold, design: .monospaced))
                        .tracking(2).foregroundStyle(SettingsPalette.accent)
                    HStack(spacing: 5) {
                        Image(systemName: "clock")
                        Text(deadline, style: .timer).monospacedDigit().fixedSize()
                        Text("后过期")
                    }.font(.callout).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }.padding(20)
    }

    @ViewBuilder private var qrCode: some View {
        if let image = CIFilter(name: "CIQRCodeGenerator", parameters: [
            "inputMessage": Data("ONEBOARD DEMO \(code)".utf8)
        ])?.outputImage?.samplingNearest().transformed(by: CGAffineTransform(scaleX: 14, y: 14)),
           let qr = CIContext().createCGImage(image, from: image.extent) {
            Image(decorative: qr, scale: 1).interpolation(.none).resizable()
        } else {
            Image(systemName: "qrcode").resizable().foregroundStyle(.black)
        }
    }

    private var nearbyMac: some View {
        VStack(spacing: 16) {
            HStack(spacing: 12) {
                Image(systemName: "number").foregroundStyle(SettingsPalette.accent).frame(width: 24)
                TextField("6 位配对码", text: $entered)
                    .textFieldStyle(.roundedBorder).monospacedDigit()
                    .onChange(of: entered) { _, value in
                        entered = String(value.filter { $0.isASCII && $0.isNumber }.prefix(6))
                    }
                    .onSubmit { if entered.count == 6 { onConnect() } }
                Button("连接", action: onConnect).buttonStyle(SettingsActionStyle(prominent: true))
                    .disabled(entered.count != 6)
            }
            Divider()
            HStack(spacing: 12) {
                RemoteDeviceArt(.mini, size: 52)
                Text("书房 Mac mini").fontWeight(.medium)
                Spacer()
                Button("连接", action: onConnect).buttonStyle(SettingsActionStyle())
            }
        }.padding(18)
    }
}
