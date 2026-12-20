import AppKit
import SwiftUI

/// All states are examples. No capture, pairing, account, login or power settings.
@MainActor
struct RemoteDeviceCenter: View {
    private enum Page: String {
        case home, settings, check, add, approval, screen, manage, trusted, away, records, advanced, verify, connected

        var title: String {
            switch self {
            case .home: "远程桌面"
            case .settings: "设置"
            case .check: "出门前自检"
            case .add: "添加设备"
            case .approval: "连接请求"
            case .screen: "选择共享屏幕"
            case .manage: "设备权限"
            case .trusted: "可信设备"
            case .away: "外出模式"
            case .records: "连接记录"
            case .advanced: "高级设置"
            case .verify: "验证异网连接"
            case .connected: "书房 Mac mini"
            }
        }
    }

    private enum Device: String, CaseIterable, Identifiable {
        case mac = "书房 Mac mini", phone = "iPhone 16 Pro", pad = "iPad Air"
        var id: String { rawValue }
        var art: RemoteDeviceArt.Kind {
            switch self {
            case .mac: .mini
            case .phone: .phone
            case .pad: .pad
            }
        }

        var symbol: String {
            switch self {
            case .mac: "macmini"
            case .phone: "iphone.gen3"
            case .pad: "ipad.landscape"
            }
        }
    }

    private struct Access {
        var trusted = false
        var input = false
        var files = false
        var hours = 0
        var lastFrame: String?
    }

    private let connect: (() -> Void)?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var page: Page
    @State private var previous: [Page] = []
    @State private var local = true
    @State private var away = false
    @State private var duration = 8
    @State private var keepAwake = true
    @State private var owner: Device = .phone
    @State private var selected = Device.phone
    @State private var access: [Device: Access] = [.phone: Access(trusted: true, input: true, lastFrame: "今天 09:41"), .pad: Access()]
    @State private var sharing: Bool
    @State private var sharingDevice: Device = .phone
    @State private var justStopped = false
    @State private var needsCapture: Bool
    private let sleepRisk: Bool
    private var needsPower: Bool { sleepRisk && !(away && keepAwake) }
    @State private var showDetails = false
    @State private var checking = false
    @State private var refreshed = false
    @State private var nearby: Bool
    @State private var revoke = false
    @State private var explainRelay = false
    @State private var turnOff = false
    @State private var saveAfterSelection = false

    init(overlay: String, connect: (() -> Void)? = nil) {
        self.connect = connect
        let scene = String(overlay.dropFirst("desk-".count))
        let issues = scene == "issues"
        _page = State(initialValue: issues ? .check : scene == "nearby" ? .add : Page(rawValue: scene) ?? .home)
        _sharing = State(initialValue: scene == "sharing")
        _needsCapture = State(initialValue: issues)
        sleepRisk = issues
        _nearby = State(initialValue: scene == "nearby")
    }

    private var problem: Bool { !local || !hasTrust || needsCapture || needsPower }
    private var active: [Device] { [.phone, .pad].filter { access[$0]?.trusted == true } }
    private var accent: Color { SettingsPalette.accent }
    private var hasTrust: Bool { !active.isEmpty }
    private var checkedDevice: Device? { active.contains(owner) ? owner : active.first }
    private var lastFrame: String? { checkedDevice.flatMap { access[$0]?.lastFrame } }
    private var localResult: String { problem ? "需处理" : lastFrame == nil ? "待试连" : "同网已就绪" }
    private var checkSummary: String {
        let label = checkedDevice.map { $0.rawValue + " · " } ?? ""
        if problem { return label + (refreshed ? "刚刚检测" : "今天 09:41") }
        if let lastFrame { return label + lastFrame }
        return label + "未进行试连"
    }

    var body: some View {
        VStack(spacing: 0) {
            titlebar
            if sharing { liveBar }
            VStack(alignment: .leading, spacing: 16) {
                switch page {
                case .home: home
                case .settings: settings
                case .check: preflight
                case .manage: manager
                case .away: travel
                case .approval: approval
                case .screen: screen
                case .add:
                    if sharing {
                        note("正在共享屏幕", "停止共享后可添加其他设备。")
                    } else if local {
                        RemoteDeviceAdd(nearby: $nearby, onRequest: { navigate(.approval) }, onConnect: openMac)
                    } else {
                        note("远程访问已关闭", "开启后显示二维码和配对码。")
                        action("开启远程访问", primary: true) { setLocal(true) }
                    }
                case .advanced: advanced
                case .verify: verification
                case .records: records
                case .trusted:
                    if hasTrust {
                        group { ForEach(active) { device in deviceRow(device) } }
                    } else {
                        note("还没有可信设备", "添加设备时选择「保存并信任」。")
                        action("添加设备", primary: true) { navigate(.add) }
                    }
                case .connected:
                    note("已连接书房 Mac mini", "同一网络 · 仅观看")
                    action("断开连接") { back() }
                }
            }
            .frame(width: 524, alignment: .leading)
            .padding(.horizontal, 22)
            .padding(.top, sharing ? 15 : 4)
            .padding(.bottom, 22)
        }
        .frame(width: 568)
        .background(SettingsPalette.canvas, in: .rect(cornerRadius: InterfaceMetrics.panelRadius))
        .overlay(RoundedRectangle(cornerRadius: InterfaceMetrics.panelRadius).strokeBorder(SettingsPalette.border))
        .font(.system(size: 14))
        .buttonStyle(.plain)
        .tint(accent)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.16), value: page)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.16), value: showDetails)
        .confirmationDialog("停止远程访问？", isPresented: $turnOff) {
            Button("停止共享和待命", role: .destructive) { setLocal(false) }
            Button("取消", role: .cancel) {}
        }
        .confirmationDialog("撤销 \(selected.rawValue) 的信任？", isPresented: $revoke) {
            Button("撤销信任", role: .destructive) {
                access[selected] = Access()
                if selected == owner { away = false }
                if sharing && selected == sharingDevice { stopSharing() }
                back()
            }
            Button("取消", role: .cancel) {}
        }
    }

    private func navigate(_ destination: Page) {
        if destination == .add { nearby = false }
        if destination == .check { showDetails = false }
        if destination == .away && !active.contains(owner) { owner = active.first ?? .phone }
        previous.append(page)
        page = destination
    }

    private func back() {
        if page == .approval || page == .screen { previous.removeAll(); page = .home }
        else { page = previous.popLast() ?? .home }
    }

    private func openMac() {
        if let connect { connect() } else { navigate(.connected) }
    }

    private func stopSharing() { sharing = false; justStopped = true }
    private func setLocal(_ enabled: Bool) {
        local = enabled
        if !enabled {
            away = false
            if sharing { stopSharing() }
        }
    }

    private var localAccess: Binding<Bool> {
        Binding(get: { local }, set: { enabled in
            if !enabled && sharing { turnOff = true } else { setLocal(enabled) }
        })
    }

    private var titlebar: some View {
        HStack(spacing: 14) {
            RemoteTrafficLights()
            if page != .home { RemoteGlyph("chevron.left", "返回", action: back) }
            Spacer()
            if page == .home {
                RemoteGlyph("gearshape", "设置") { navigate(.settings) }
            }
        }
        .padding(.leading, 18).padding(.trailing, 14)
        .frame(height: 52)
        .overlay { Text(page.title).font(.system(size: 16, weight: .semibold)) }
    }

    private var liveBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "rectangle.on.rectangle.fill").foregroundStyle(accent)
            Text("正在共享屏幕 · \(sharingDevice.rawValue)").fontWeight(.medium)
            Spacer()
            Button("停止共享", action: stopSharing)
                .fontWeight(.semibold).foregroundStyle(.red)
                .padding(.horizontal, 12).frame(height: 30)
                .background(Color.red.opacity(0.10), in: .rect(cornerRadius: 8))
        }
        .padding(.horizontal, 20).frame(height: 48)
        .background(accent.opacity(0.08))
    }

    private var hostState: String {
        if !local { return "已关闭" }
        if needsCapture { return "缺少录屏权限" }
        if sharing { return "共享中" }
        return hasTrust ? "已待命" : "等待配对"
    }

    @ViewBuilder private var home: some View {
        HStack(spacing: 16) {
            RemoteDeviceArt(.notebook, size: 128).frame(width: 106, height: 84)
            VStack(alignment: .leading, spacing: 7) {
                Text("MacBook Air").font(.system(size: 20, weight: .semibold))
                HStack(spacing: 6) {
                    Circle().fill(!local ? Color.secondary : needsCapture || (!sharing && !hasTrust) ? .orange : .green)
                        .frame(width: 8, height: 8)
                    Text("本机 · " + hostState).font(.system(size: 13)).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Text("远程访问").font(.system(size: 13, weight: .medium))
            toggle("远程访问", localAccess)
        }
        .padding(.leading, 7).padding(.trailing, 12)
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("我的设备").font(.system(size: 15, weight: .semibold))
                Spacer()
                if !sharing {
                    Button { navigate(.add) } label: {
                        Label("添加设备", systemImage: "plus.circle.fill")
                            .font(.system(size: 13, weight: .medium)).foregroundStyle(accent)
                    }.frame(height: 26)
                }
            }.padding(.horizontal, 4)
            group {
                deviceRow(.mac)
                Divider().padding(.leading, 81)
                deviceRow(.phone)
                Divider().padding(.leading, 81)
                deviceRow(.pad)
            }
        }
        HStack(spacing: 12) {
            shortcut("suitcase.fill", "外出模式", away ? "待机 \(duration) 小时" : "限时待机",
                     color: accent, destination: .away)
            shortcut(problem ? "exclamationmark.triangle.fill" : "checkmark.shield.fill",
                     "出门前自检", localResult, color: problem ? .orange : accent, destination: .check)
        }
    }

    private func shortcut(_ symbol: String, _ title: String, _ info: String, color: Color,
                          destination: Page) -> some View {
        Button { navigate(destination) } label: {
            group {
                HStack(spacing: 12) {
                    Image(systemName: symbol).font(.system(size: 21, weight: .medium))
                        .foregroundStyle(color).frame(width: 30)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(title).font(.system(size: 14, weight: .medium))
                        Text(info).font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 4)
                    chevron
                }.padding(.horizontal, 17).frame(height: 72).contentShape(Rectangle())
            }
        }
    }

    private func deviceRow(_ device: Device) -> some View {
        let mac = device == .mac
        let trusted = access[device]?.trusted == true
        let live = sharing && device == sharingDevice
        let status = mac ? "同一网络" : live ? "已连接" : trusted ? "已信任" : "每次确认"
        return Button {
            if mac { openMac() }
            else { selected = device; navigate(.manage) }
        } label: {
            HStack(spacing: 14) {
                RemoteDeviceArt(device.art, size: mac ? 60 : 48).frame(width: 52)
                VStack(alignment: .leading, spacing: 4) {
                    Text(device.rawValue).font(.system(size: 15, weight: .medium))
                    Text(status).font(.system(size: 12)).foregroundStyle(live ? accent : Color.secondary)
                }
                Spacer()
                if mac {
                    Text("连接").font(.system(size: 13, weight: .semibold))
                        .frame(width: 70, height: 30)
                        .foregroundStyle(SettingsPalette.onAccent)
                        .background(accent, in: .rect(cornerRadius: InterfaceMetrics.controlRadius))
                        .opacity(sharing ? 0.45 : 1)
                } else { chevron }
            }.padding(.leading, 15).padding(.trailing, 18).frame(height: 70).contentShape(Rectangle())
        }.accessibilityLabel(device.rawValue + (mac ? "，连接" : "，管理权限"))
            .disabled(mac && sharing)
    }

    private var insetLine: some View { Divider().padding(.leading, 65) }
    private var chevron: some View {
        Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(.tertiary)
    }

    private func group<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        SettingsCard { VStack(spacing: 0) { content() } }
    }

    private func icon(_ symbol: String) -> some View {
        Image(systemName: symbol).font(.system(size: 16, weight: .medium))
            .foregroundStyle(accent).frame(width: 28, height: 28)
            .background(accent.opacity(0.09), in: .rect(cornerRadius: 8)).frame(width: 34)
    }

    private func row(_ symbol: String, _ title: String, value: String = "", color: Color = .secondary,
                     action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 13) {
                icon(symbol)
                Text(title)
                Spacer()
                if !value.isEmpty { Text(value).font(.system(size: 13)).foregroundStyle(color) }
                chevron
            }.padding(.horizontal, 18).frame(height: 49).contentShape(Rectangle())
        }
    }

    private func toggle(_ title: String, _ binding: Binding<Bool>) -> some View {
        // 样板间从非活动窗口批量导出时，原生开关会将开、关都绘成灰色。
        Toggle(isOn: binding) {
            Capsule().fill(binding.wrappedValue ? accent : Color.secondary.opacity(0.25))
                .frame(width: 50, height: 24)
                .overlay(alignment: binding.wrappedValue ? .trailing : .leading) {
                    Capsule().fill(.white).frame(width: 31, height: 20).padding(2)
                }
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.14), value: binding.wrappedValue)
                .contentShape(Capsule())
        }
        .toggleStyle(.button).buttonStyle(.plain)
        .accessibilityLabel(title)
    }

    private func switchRow(_ symbol: String, _ title: String, _ binding: Binding<Bool>) -> some View {
        HStack(spacing: 13) {
            icon(symbol)
            Text(title)
            Spacer()
            toggle(title, binding)
        }.padding(.horizontal, 18).frame(height: 49)
    }

    private func action(_ label: String, primary: Bool = false, perform: @escaping () -> Void) -> some View {
        Button(label, action: perform).buttonStyle(SettingsActionStyle(prominent: primary))
    }

    private func note(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 16, weight: .semibold))
            Text(detail).font(.system(size: 13)).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var preflight: some View {
        let issueCount = [!local, !hasTrust, needsCapture, needsPower].filter { $0 }.count
        group {
            HStack(spacing: 14) {
                Image(systemName: checking ? "arrow.triangle.2.circlepath" :
                        problem ? "exclamationmark.circle.fill" : lastFrame == nil ? "clock.fill" : "checkmark.circle.fill")
                    .font(.system(size: 36, weight: .medium))
                    .foregroundStyle(checking || (!problem && lastFrame == nil) ? accent : problem ? Color.orange : .green)
                note(checking ? "正在检测…" : problem ? "还有 \(issueCount) 项待处理" : lastFrame == nil ? "已准备就绪，建议先试连" : "同网已就绪",
                     checkSummary)
                Spacer()
                action("重新检测") { checking = true }.disabled(checking)
            }.padding(.horizontal, 20).frame(height: 88)
            .task(id: checking) {
                guard checking else { return }
                do { try await Task.sleep(for: .milliseconds(640)) } catch { return }
                refreshed = true
                checking = false
            }
        }
        if problem {
            group {
                if !hasTrust {
                    checkAction("还没添加设备", "先配对手机、平板或另一台 Mac", "添加设备") { navigate(.add) }
                    if !local || needsCapture || needsPower { Divider().padding(.leading, 18) }
                }
                if !local {
                    checkAction("远程访问未开启", "开启后可从已信任设备直接连接", "开启") { setLocal(true) }
                    if needsCapture || needsPower { Divider().padding(.leading, 18) }
                }
                if needsCapture {
                    checkAction("缺少屏幕录制权限", "允许 OneBoard 捕获屏幕画面", "去授权") { needsCapture = false }
                    if needsPower { Divider().padding(.leading, 18) }
                }
                if needsPower {
                    checkAction("Mac 闲置后可能会休眠", "接通电源后可开启防休眠待机", "去设置") { navigate(.away) }
                }
            }
        }
        VStack(alignment: .leading, spacing: 8) {
            Text("试连与说明")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.leading, 4)
            group {
                row("wifi", "同网试连", value: lastFrame == nil ? "去试连" : "已通过",
                    color: lastFrame == nil ? .secondary : .green) { navigate(.verify) }
                insetLine
                row("globe", "跨网连接", value: "用流量测试") { navigate(.verify) }
                insetLine
                HStack(spacing: 13) {
                    icon("lock")
                    Text("锁屏与休眠")
                    Spacer()
                    Text("锁屏后需在 Mac 上解锁").font(.system(size: 12.5)).foregroundStyle(.secondary)
                }.padding(.horizontal, 18).frame(height: 50)
            }
        }
        VStack(spacing: 9) {
            Button { showDetails.toggle() } label: {
                HStack(spacing: 6) {
                    Image(systemName: showDetails ? "chevron.down" : "chevron.right")
                        .font(.system(size: 10, weight: .bold))
                    Text("查看各项状态")
                }.foregroundStyle(.secondary).font(.system(size: 13))
            }.frame(maxWidth: .infinity, alignment: .leading)
            if showDetails {
                group {
                    detailRow("屏幕录制", ok: !needsCapture, stateText: needsCapture ? "未授权" : "已授权")
                    Divider().padding(.leading, 18)
                    detailRow("辅助功能", ok: true, stateText: "已授权")
                    Divider().padding(.leading, 18)
                    detailRow("设备授权", ok: hasTrust, stateText: hasTrust ? "已启用" : "未设置")
                    Divider().padding(.leading, 18)
                    detailRow("防休眠待机", ok: !needsPower, stateText: needsPower ? "未开启" : "已开启")
                }
            }
        }.padding(.leading, 3)
    }

    private func detailRow(_ title: String, ok: Bool, stateText: String) -> some View {
        HStack(spacing: 10) {
            Text(title).font(.system(size: 13.5, weight: .medium))
            Spacer()
            Text(stateText)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(ok ? Color.green : Color.orange)
                .padding(.horizontal, 8).padding(.vertical, 2)
                .background((ok ? Color.green : Color.orange).opacity(0.11), in: Capsule())
        }
        .padding(.horizontal, 18).padding(.vertical, 10)
    }

    private func checkAction(_ title: String, _ hint: String, _ label: String,
                             perform: @escaping () -> Void) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 5) {
                Text(title).fontWeight(.medium)
                Text(hint).font(.system(size: 12)).foregroundStyle(.secondary)
            }
            Spacer()
            Button(action: perform) { Text(label).frame(minWidth: 56) }
                .buttonStyle(SettingsActionStyle())
        }.padding(.horizontal, 18).frame(height: 66)
    }

    @ViewBuilder private var settings: some View {
        group {
            switchRow("display", "远程访问", localAccess)
            insetLine
            row("suitcase", "外出模式", value: away ? "待机 \(duration) 小时" : "限时待机") { navigate(.away) }
            insetLine
            HStack(spacing: 13) {
                icon("lock")
                Text("断开后锁屏")
                Spacer()
                Text("规划中").font(.system(size: 12)).foregroundStyle(.secondary)
            }.padding(.horizontal, 18).frame(height: 49)
        }
        group {
            row("checkmark.shield", "可信设备", value: "\(active.count) 台") { navigate(.trusted) }
            insetLine
            row("clock.arrow.circlepath", "连接记录") { navigate(.records) }
        }
        group { row("slider.horizontal.3", "高级设置") { navigate(.advanced) } }
    }

    @ViewBuilder private var advanced: some View {
        group {
            secondaryRow("icloud", "iCloud 邀请", "未配置")
            insetLine
            secondaryRow("network", "Cloudflare 邀请", "未配置")
            insetLine
            row("arrow.triangle.branch", "备用中继", value: "未开放") { explainRelay.toggle() }
        }
        if explainRelay {
            Text("中继可能产生流量费用。开放后需确认计费与限额，再手动启用。")
                .font(.system(size: 13)).foregroundStyle(.secondary)
        }
        group { row("waveform.path.ecg", "连接诊断") { navigate(.check) } }
    }

    private func secondaryRow(_ symbol: String, _ label: String, _ value: String) -> some View {
        HStack(spacing: 13) {
            icon(symbol)
            Text(label)
            Spacer()
            Text(value).font(.system(size: 13)).foregroundStyle(.secondary)
        }.padding(.horizontal, 18).frame(height: 49)
    }

    private var verification: some View {
        group {
            VStack(alignment: .leading, spacing: 18) {
                note("用手机试连一次", "关闭手机 Wi-Fi，使用蜂窝网络连接这台 Mac。")
                note("核对画面", "确认文稿内容能同步更新，再试一次文稿操作。")
                Label("尚未收到异网连接", systemImage: "clock").foregroundStyle(.secondary)
            }.padding(20)
        }
    }

    private var records: some View {
        group {
            if justStopped {
                secondaryRow(sharingDevice.symbol, sharingDevice.rawValue, "刚刚 · 已断开")
                insetLine
            }
            secondaryRow("iphone.gen3", Device.phone.rawValue, "09:41 · 同网连接")
            insetLine
            secondaryRow("ipad.landscape", Device.pad.rawValue, "昨天 · 仅观看")
        }
    }

    private var deviceAccess: Binding<Access> {
        Binding(get: { access[selected] ?? Access() }, set: { access[selected] = $0 })
    }

    @ViewBuilder private var manager: some View {
        let item = deviceAccess
        group {
            HStack(spacing: 14) {
                RemoteDeviceArt(selected.art, size: 56)
                note(selected.rawValue, item.wrappedValue.trusted ? "已信任 · 连接时验证身份" : "每次确认")
                Spacer()
            }.padding(.horizontal, 18).frame(height: 82)
        }
        if item.wrappedValue.trusted {
            group {
                secondaryRow("display", "允许查看", "内置显示器")
                insetLine
                note("控制整个桌面", "验证身份后连接，可随时收回操作。")
                insetLine
                switchRow("tray.and.arrow.down", "自动接收文件", item.files)
                insetLine
                HStack(spacing: 13) {
                    icon("clock")
                    Text("有效期")
                    Spacer()
                    SettingsDropdownPicker(selection: item.hours,
                        options: [0, 1, 8, 24].map { SettingsPickerOption($0, $0 == 0 ? "直到撤销" : "\($0) 小时") },
                        width: 128, compact: true)
                }.padding(.horizontal, 18).frame(height: 49)
            }
            HStack {
                Button("撤销信任") { revoke = true }.foregroundStyle(.red)
                Spacer()
                action("完成", primary: true, perform: back)
            }
        } else {
            note("信任后可免确认观看", "默认只允许查看内置显示器。")
            action("信任这台设备", primary: true) { access[selected] = Access(trusted: true) }
        }
    }

    @ViewBuilder private var travel: some View {
        if hasTrust {
            HStack(spacing: 13) {
                if let checkedDevice {
                    RemoteDeviceArt(checkedDevice.art, size: 58).frame(width: 50)
                }
                note(checkedDevice?.rawValue ?? "可信设备", local ? "已信任，平时可直接连接" : "远程访问已关闭")
                Spacer()
                if active.count > 1 {
                    SettingsDropdownPicker(selection: $owner,
                        options: active.map { SettingsPickerOption($0, $0.rawValue) },
                        width: 152, compact: true).disabled(away)
                }
            }.padding(.horizontal, 12).frame(height: 72)
            group {
                HStack(spacing: 13) {
                    icon("clock")
                    Text("待机时长")
                    Spacer()
                    SettingsSegmentedPicker(selection: $duration, options: [1, 8, 24].map {
                        SettingsPickerOption($0, "\($0) 小时")
                    }).frame(width: 225).disabled(away)
                }.padding(.horizontal, 18).frame(height: 55)
                insetLine
                switchRow("powerplug", "接电时防止闲置睡眠", $keepAwake).disabled(away)
                insetLine
                row("checkmark.shield", "出门前自检", value: localResult) {
                    if previous.last == .check { back() } else { navigate(.check) }
                }
            }
            HStack {
                Text("屏幕可熄灭，锁屏后需在 Mac 上解锁。").foregroundStyle(.secondary).font(.system(size: 12))
                Spacer()
                if !local {
                    action("开启远程访问", primary: true) { setLocal(true) }
                } else {
                    action(away ? "结束待机" : "待机 \(duration) 小时", primary: !away) {
                        away.toggle()
                        back()
                    }
                }
            }.padding(.leading, 4)
        } else {
            note("先添加可信设备", "配对时选择「保存并信任」。")
            action("添加设备", primary: true) { navigate(.add) }
        }
    }

    private var padTrusted: Bool { access[.pad]?.trusted == true }
    private var trustLabel: String { padTrusted ? "沿用授权" : "保存并信任" }

    @ViewBuilder private var approval: some View {
        HStack(spacing: 14) {
            RemoteDeviceArt(.pad, size: 68)
            note("iPad Air", "设备标识  7C23 4B90")
            Spacer()
            Button("拒绝") { back() }.buttonStyle(SettingsActionStyle()).foregroundStyle(.red)
        }.padding(.horizontal, 9)
        group {
            choice(false, "仅本次连接", "查看所选屏幕，断开后结束")
            insetLine
            choice(true, trustLabel, padTrusted ? "保留当前权限与有效期" : "验证身份后可控制整个桌面，随时可撤销")
        }
        HStack(spacing: 7) {
            Image(systemName: "lock")
            Text(padTrusted ? "可在设备权限中调整授权。" : "文件需确认。跨网与唤醒待验证，锁屏需在 Mac 上解锁。")
        }.font(.system(size: 12)).foregroundStyle(.secondary).padding(.horizontal, 4)
    }

    private func choice(_ trust: Bool, _ title: String, _ caption: String) -> some View {
        Button { chooseScreen(trust: trust) } label: {
            HStack(spacing: 13) {
                Image(systemName: trust ? "checkmark.shield.fill" : "display")
                    .font(.system(size: 22)).frame(width: 34)
                    .foregroundStyle(trust ? accent : Color.secondary)
                VStack(alignment: .leading, spacing: 5) {
                    Text(title).font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(trust ? accent : Color.primary)
                    Text(caption).font(.system(size: 12)).foregroundStyle(.secondary)
                }
                Spacer()
                chevron
            }.padding(.horizontal, 18).frame(height: 74).contentShape(Rectangle())
        }.accessibilityLabel(title).accessibilityHint(caption)
    }

    private func chooseScreen(trust: Bool) {
        saveAfterSelection = trust
        navigate(.screen)
    }

    @ViewBuilder private var screen: some View {
        group {
            HStack(spacing: 14) {
                icon("display")
                note("内置显示器", "iPad Air · " + (saveAfterSelection ? trustLabel : "仅本次连接"))
                Spacer()
                Image(systemName: "checkmark.circle.fill").foregroundStyle(accent)
            }.padding(.horizontal, 18).frame(height: 82)
        }
        HStack {
            Text("系统选屏示意").foregroundStyle(.secondary)
            Spacer()
            action("取消", perform: back)
            action("共享", primary: true, perform: share)
        }
    }

    private func share() {
        if saveAfterSelection {
            if access[.pad]?.trusted != true { access[.pad] = Access(trusted: true, input: true) }
            access[.pad]?.lastFrame = "刚刚"
        }
        sharingDevice = .pad
        sharing = true
        justStopped = false
        page = .home
        previous.removeAll()
    }
}
