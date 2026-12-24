import AppKit
import SwiftUI

@MainActor
private struct AccessRow<Control: View>: View {
    let symbol: String
    let title: String
    @ViewBuilder let control: Control

    var body: some View {
        HStack(spacing: 13) {
            RemoteIcon(symbol)
            Text(title)
            Spacer(minLength: 4)
            control.labelsHidden().accessibilityLabel(title)
        }.frame(minHeight: 49).padding(.horizontal, 18)
    }
}

@MainActor
private struct AccessIdentity: View {
    let device: SavedRemote
    let detail: String

    var body: some View {
        HStack(spacing: 14) {
            RemoteDeviceArt(name: device.name, size: 56)
            VStack(alignment: .leading, spacing: 5) {
                Text(device.name).font(.system(size: 16, weight: .semibold)).lineLimit(1)
                Text(detail).font(.system(size: 13)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
        }.help("设备标识 " + device.id.suffix(4))
    }
}

private extension DeviceAccess {
    var endDate: Date? { mode == .timed ? Date(timeIntervalSince1970: Double(expires) / 1000) : nil }
}

@MainActor
struct RemoteAccess: View {
    @ObservedObject var session: RemoteSession
    let device: SavedRemote
    let onDone: () -> Void
    @State private var initial: SavedRemote?
    @State private var editing = false
    @State private var confirming = false
    @State private var display = ""
    @State private var files = false
    @State private var wideArea = false
    @State private var hours = 0
    @State private var screens = [String: String]()
    @State private var recording = false
    @State private var input = false

    private var original: DeviceAccess? { device.access.flatMap { $0.live ? $0 : nil } }
    private var changed: Bool {
        guard let original else { return true }
        return original.display != display || original.grants != grants || original.wideArea != wideArea ||
            hours != (original.mode == .timed ? -1 : 0)
    }
    private var grants: UInt32 { 11 | (files ? 4 : 0) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            RemoteCard {
                AccessIdentity(device: device, detail: original == nil ? "每次确认" : "已信任 · 连接时验证身份")
                    .frame(height: 82).padding(.horizontal, 18)
            }
            if editing || original != nil {
                VStack(alignment: .leading, spacing: 8) {
                    RemoteSectionHeader("授权范围")
                    permissions
                }
                if !recording || !input {
                    Button(!recording ? "允许屏幕录制…" : "允许辅助功能…") {
                        session.capture.setLocallyPaused(true)
                        if !recording { _ = CGRequestScreenCaptureAccess() }
                        else { RemoteMacInput.requestAccess() }
                        session.capture.setLocallyPaused(false)
                        refresh()
                    }
                    .buttonStyle(RemoteSecondaryButton())
                }
                HStack {
                    if original != nil {
                        Button("撤销信任", role: .destructive) { confirming = true }
                            .buttonStyle(.plain)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.red)
                    }
                    Spacer()
                    Button(original == nil ? "授权并开启待命" : ((original?.grants ?? 0) & 8) == 0 ? "允许控制整个桌面" : !session.waiting && changed ? "保存并开启远程访问" : "完成") {
                        save()
                    }.buttonStyle(RemotePrimaryButton())
                        .disabled(changed && (screens[display] == nil || !recording || !input))
                }
            } else {
                HStack {
                    Text("信任后验证身份即可控制整个桌面。").foregroundStyle(.secondary)
                    Spacer()
                    Button("信任这台设备") {
                        refresh()
                        display = screens.keys.sorted().first ?? ""
                        files = false
                        wideArea = WorkerTransport.defaultEndpoint != nil || CloudMailbox.isConfigured || device.worker != nil
                        hours = 0
                        editing = true
                    }.buttonStyle(RemotePrimaryButton())
                }
            }
        }
        .alert("撤销对「\(device.name)」的信任？", isPresented: $confirming) {
            Button("撤销信任", role: .destructive) { apply(nil) }
            Button("取消", role: .cancel) {}
        } message: { Text("这台设备的连接将断开，下次连接需要在 Mac 上确认。") }
        .onAppear {
            initial = device
            refresh()
            display = original?.display ?? screens.keys.sorted().first ?? ""
            files = (original?.grants ?? 0) & 4 != 0
            wideArea = original?.wideArea == true || WorkerTransport.defaultEndpoint != nil
            hours = original?.mode == .timed ? -1 : 0
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in refresh() }
    }

    private var permissions: some View {
        RemoteCard {
            AccessRow(symbol: "display", title: "允许查看") {
                if screens.count == 1, let name = screens[display] {
                    Text(name).font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1)
                } else {
                    Picker("显示器", selection: $display) {
                        if screens[display] == nil { Text("显示器不可用").tag(display) }
                        ForEach(screens.keys.sorted(), id: \.self) { id in
                            Text((screens[id] ?? "显示器") + " · " + id.suffix(4)).tag(id)
                        }
                    }.frame(width: 200)
                }
            }
            Divider().padding(.leading, 65)
            AccessRow(symbol: "cursorarrow", title: "控制整个桌面") {
                Text(original.map { $0.grants & 8 == 0 } == true ? "待确认" : "验证身份后连接")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
            Divider().padding(.leading, 65)
            RemoteToggleRow("tray.and.arrow.down", "自动接收文件",
                            subtitle: "保存到下载/OneBoard Remote",
                            isOn: $files)
            if WorkerTransport.defaultEndpoint == nil && (device.worker != nil || CloudMailbox.isConfigured || original?.wideArea == true) {
                Divider().padding(.leading, 65)
                RemoteToggleRow("network", "允许跨网直连",
                                subtitle: "离开同一 Wi-Fi 后通过蜂窝网络直连",
                                isOn: $wideArea)
            }
            Divider().padding(.leading, 65)
            AccessRow(symbol: "clock", title: "有效期") {
                Picker("有效期", selection: $hours) {
                    if let date = original?.endDate {
                        Text("至 " + date.formatted(date: .omitted, time: .shortened)).tag(-1)
                    }
                    Text("直到撤销").tag(0)
                    ForEach([1, 8, 24], id: \.self) { Text("\($0) 小时").tag($0) }
                }.frame(width: 128)
            }
        }
    }

    private func refresh() {
        recording = session.capture.canResume
        input = RemoteMacInput.hasAccess
        screens.removeAll()
        for screen in NSScreen.screens {
            if let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32,
               let uuid = RemoteMacSession.identifier(id), RemoteMacSession.display(for: uuid) == id {
                screens[uuid] = screen.localizedName
            }
        }
    }

    private func save() {
        guard changed else { onDone(); return }
        guard editing || original != nil else { session.status = "授权已到期，请重新选择权限。"; onDone(); return }
        let now = DeviceAccess.now
        // Editing a grant must not restart an existing countdown.
        let end = hours == -1 ? (original?.expires ?? 0) : hours == 0 ? 0 : now + UInt64(hours) * 3_600_000
        let policy = DeviceAccess(mode: hours == 0 ? .trusted : .timed, grants: grants, display: display,
                                  issued: now, expires: end, wideArea: wideArea,
                                  resumeOnLaunch: hours == 0 && (original?.resumeOnLaunch ?? editing))
        apply(policy)
    }

    private func apply(_ policy: DeviceAccess?) {
        guard session.hosting, let initial, let peer = session.savedPeers.first(where: { $0.host && $0.id == initial.id }),
              peer.access == initial.access, peer.remotePublic == initial.remotePublic, peer.signingPublic == initial.signingPublic else {
            session.status = "设备授权已更改，请重新打开设备管理。"
            onDone()
            return
        }
        session.setAccess(peer, policy: policy)
        onDone()
    }
}

@MainActor
struct RemoteAway: View {
    @ObservedObject var session: RemoteSession
    let onCheck: (SavedRemote?) -> Void
    let onManage: (SavedRemote) -> Void
    let onAdd: () -> Void
    let showsPreflightLink: Bool
    let onDone: (() -> Void)?
    @ObservedObject private var power: RemotePowerLease
    @State private var owner = ""
    @State private var hours = 8
    @State private var preventIdle = true
    @State private var preventDisplaySleep = false
    @State private var privacyCurtain = RemotePrivacyCurtain.isEnabled
    @State private var message = ""

    init(session: RemoteSession, showsPreflightLink: Bool = true,
         onCheck: @escaping (SavedRemote?) -> Void,
         onManage: @escaping (SavedRemote) -> Void, onAdd: @escaping () -> Void,
         onDone: (() -> Void)? = nil) {
        self.session = session
        self.power = session.power
        self.showsPreflightLink = showsPreflightLink
        self.onCheck = onCheck
        self.onManage = onManage
        self.onAdd = onAdd
        self.onDone = onDone
    }

    private var trusted: [SavedRemote] { session.savedPeers.filter { $0.host && $0.access?.live == true } }
    private var running: Bool { power.awayUntil != nil }
    private var selected: SavedRemote? {
        if running { return trusted.first { $0.id == session.powerOwner } }
        return trusted.first { $0.id == owner } ?? trusted.first
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let peer = selected {
                VStack(alignment: .leading, spacing: 8) {
                    RemoteSectionHeader("待机设备")
                    RemoteCard {
                        HStack {
                            AccessIdentity(device: peer, detail: detail(peer))
                            if trusted.count > 1 {
                                Picker("可信设备", selection: Binding(get: { peer.id }, set: { owner = $0 })) {
                                    ForEach(trusted) { item in
                                        Text(item.name + " · " + item.id.suffix(4)).tag(item.id)
                                    }
                                }.labelsHidden().frame(width: 152).disabled(running)
                            }
                        }.padding(.horizontal, 18).frame(height: 78)
                    }
                }
                VStack(alignment: .leading, spacing: 8) {
                    RemoteSectionHeader("待机选项")
                    RemoteCard {
                        AccessRow(symbol: "clock", title: "待机时长") {
                            Picker("待机时长", selection: $hours) {
                                ForEach([1, 8, 24], id: \.self) { Text("\($0) 小时").tag($0) }
                            }.pickerStyle(.segmented).frame(width: 225).disabled(running)
                        }.frame(minHeight: 54)
                        Divider().padding(.leading, 65)
                        RemoteToggleRow("powerplug", "接电时防止闲置睡眠",
                                        isOn: $preventIdle, disabled: running)
                        Divider().padding(.leading, 65)
                        RemoteToggleRow("sun.max", "接电时保持屏幕唤醒",
                                        subtitle: "防止待机期间自动锁屏",
                                        isOn: $preventDisplaySleep,
                                        disabled: running || !preventIdle)
                        Divider().padding(.leading, 65)
                        RemoteToggleRow("eye.slash", "隐私黑屏",
                                        subtitle: "远程操作时遮蔽本机画面，按 ⌃⌥Esc 退出",
                                        isOn: Binding(
                                            get: { privacyCurtain },
                                            set: { enabled in
                                                privacyCurtain = enabled
                                                RemotePrivacyCurtain.isEnabled = enabled
                                                session.syncPrivacyCurtain()
                                            }
                                        ))
                    }
                }
                if showsPreflightLink {
                    VStack(alignment: .leading, spacing: 8) {
                        RemoteSectionHeader("出门准备")
                        RemoteCard {
                            RemoteRow("checkmark.shield", "出门前自检", value: DepartureCheck.summary(session, device: peer)) {
                                onCheck(peer)
                            }
                        }
                    }
                }
                if !message.isEmpty {
                    Text(message).font(.system(size: 12)).foregroundStyle(.secondary)
                }
                HStack {
                    Text("开启屏幕唤醒与黑屏遮罩可避免待机期间触发系统锁屏；一旦系统锁屏仍需在 Mac 上解锁。")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                    Spacer()
                    if running {
                        Button("结束待机") { stop() }.buttonStyle(RemoteSecondaryButton())
                    } else if !session.waiting {
                        Button("开启远程访问") { session.resumeStandby() }.buttonStyle(RemotePrimaryButton())
                    } else if power.active {
                        Button("结束现有防睡眠") { session.stopPowerLease() }.buttonStyle(RemoteSecondaryButton())
                    } else {
                        Button(startTitle(peer)) { start(peer) }.buttonStyle(RemotePrimaryButton())
                    }
                }.padding(.leading, 4)
            } else if running {
                RemoteCard {
                    HStack {
                        Text("待机设备授权已失效。").font(.system(size: 14))
                        Spacer()
                        Button("结束待机") { stop() }.buttonStyle(RemoteSecondaryButton())
                    }.padding(18)
                }
            } else {
                let saved = session.savedPeers.filter(\.host)
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        RemoteSectionHeader(saved.isEmpty ? "先添加可信设备" : "选择要信任的设备")
                        Spacer()
                        Button("添加设备", action: onAdd)
                            .buttonStyle(.plain)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(RemotePalette.accent)
                    }.padding(.trailing, 4)
                    RemoteCard {
                        ForEach(saved) { peer in
                            if peer.id != saved.first?.id { Divider().padding(.leading, 65) }
                            Button { onManage(peer) } label: {
                                HStack {
                                    AccessIdentity(device: peer, detail: peer.access == nil ? "每次确认" : "授权已到期")
                                    Text("管理权限").font(.system(size: 13)).foregroundStyle(.secondary)
                                    RemoteChevron()
                                }.padding(.horizontal, 18).frame(height: 76).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                        if showsPreflightLink {
                            if !saved.isEmpty { Divider().padding(.leading, 65) }
                            RemoteRow("checkmark.shield", "出门前自检", value: DepartureCheck.summary(session)) {
                                onCheck(nil)
                            }
                        }
                    }
                }
                Text("信任后可直接连接。外出时可选限时待机。")
                    .font(.system(size: 12)).foregroundStyle(.secondary).padding(.horizontal, 4)
            }
        }
        .onAppear {
            if running {
                hours = power.awayHours
                preventIdle = power.preventsIdle
                preventDisplaySleep = power.preventsDisplaySleep
            }
            privacyCurtain = RemotePrivacyCurtain.isEnabled
        }
        .onChange(of: owner) { _, _ in message = "" }
    }

    private func detail(_ peer: SavedRemote) -> String {
        if let date = power.awayUntil {
            let suffix = power.preventsIdle && !power.active ? " · 接电后防睡眠" : ""
            return "待机至 " + date.formatted(date: .omitted, time: .shortened) + suffix
        }
        guard session.waiting else { return "远程访问已关闭" }
        if let date = peer.access?.endDate {
            return "授权至 " + date.formatted(date: .abbreviated, time: .shortened)
        }
        return "已信任，平时可直接连接"
    }

    private func startTitle(_ peer: SavedRemote) -> String {
        if let limit = peer.access?.endDate, limit.timeIntervalSinceNow < Double(hours) * 3600 {
            return "待机至 " + limit.formatted(date: .omitted, time: .shortened)
        }
        return "待机 \(hours) 小时"
    }

    private func start(_ peer: SavedRemote) {
        guard session.hosting, session.waiting, let current = trusted.first(where: { $0.id == peer.id }),
              let policy = current.access, policy == peer.access, policy.live,
              session.capture.canResume, RemoteMacSession.usable,
              RemoteMacSession.display(for: policy.display) != nil else {
            message = "请先在出门前自检中检查设备授权和显示器。"
            return
        }
        // Standby never writes a grant or changes the normal remote access switch.
        let end = policy.endDate ?? Date().addingTimeInterval(Double(hours) * 3600)
        guard power.startAway(hours: hours, until: end, preventIdle: preventIdle,
                              preventDisplaySleep: preventIdle && preventDisplaySleep, expired: { [weak session] in
            session?.powerOwner = nil
            session?.status = "外出待机已结束"
        }) else {
            message = "待机未开启，请检查电源和授权有效期。"
            return
        }
        session.powerOwner = peer.id
        session.status = preventIdle && !power.active ? "已开启待机，接通电源后防止闲置睡眠。" : "已开启外出待机"
        onDone?()
    }

    private func stop() {
        session.stopPowerLease()
        session.status = "外出待机已结束"
        onDone?()
    }
}
