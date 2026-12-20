import AppKit
import ServiceManagement
import SwiftUI

@MainActor
struct RemotePreferences: View {
    @ObservedObject var session: RemoteSession
    let page: RemoteHome.Page
    @Binding var enabled: Bool
    let onNavigate: (RemoteHome.Page) -> Void
    @State private var login = false
    @State private var busy = false
    @State private var relayInfo = false
    @State private var service = "正在检查"
    @State private var lockOnDisconnect = RemoteAutoLock.isEnabled

    private var inset: some View { Divider().padding(.leading, 65) }

    @ViewBuilder var body: some View {
        switch page {
        case .preferences:
            RemoteCard {
                HStack(spacing: 13) {
                    RemoteIcon("display")
                    Text("远程访问")
                    Spacer()
                    Toggle("远程访问", isOn: $enabled).labelsHidden().toggleStyle(.switch)
                }.frame(height: 49).padding(.horizontal, 18)
                inset
                RemoteRow("suitcase", "外出模式", value: "限时待机") { onNavigate(.away) }
                inset
                HStack(spacing: 13) {
                    RemoteIcon("lock")
                    Text("断开后熄屏锁定")
                    Spacer()
                    Toggle("断开后熄屏锁定", isOn: Binding(
                        get: { lockOnDisconnect },
                        set: { enabled in
                            lockOnDisconnect = enabled
                            RemoteAutoLock.isEnabled = enabled
                        }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                }.frame(height: 49).padding(.horizontal, 18)
            }
            RemoteCard {
                let count = session.savedPeers.filter { $0.host && $0.access?.live == true }.count
                RemoteRow("checkmark.shield", "可信设备", value: "\(count) 台") { onNavigate(.trusted) }
                inset
                RemoteRow("clock.arrow.circlepath", "连接记录") { onNavigate(.history) }
            }
            RemoteCard { RemoteRow("slider.horizontal.3", "高级设置") { onNavigate(.advanced) } }
        case .advanced: advanced
        case .service: PersonalServiceView(session: session)
        case .history: history
        default: EmptyView()
        }
    }

    @ViewBuilder private var advanced: some View {
        RemoteCard {
            RemoteRow("icloud", "iCloud 邀请", value: CloudMailbox.isConfigured ? "已配置" : "未配置")
            inset
            RemoteRow("network", "Cloudflare 邀请", value: service) { onNavigate(.service) }
            inset
            RemoteRow("arrow.triangle.branch", "备用中继", value: "未开放") { relayInfo.toggle() }
            if relayInfo {
                Text("当前仅直连。启用中继前需确认流量限额和计费方式。")
                    .foregroundStyle(.secondary).font(.callout)
                    .padding(.horizontal, 18).padding(.bottom, 14)
            }
        }
        .task {
            do { service = try await PersonalServiceStore.shared.load() == nil ? "未配置" : "已配置" }
            catch { service = "无法读取" }
        }
        RemoteCard {
            if ProcessInfo.processInfo.arguments.contains("--oneboard-parent") {
                HStack(spacing: 13) {
                    RemoteIcon("power")
                    Text("随 OneBoard 启动恢复待命")
                    Spacer()
                    Toggle("随 OneBoard 启动恢复待命", isOn: Binding(get: { login }, set: { changeHostAutoResume($0) }))
                        .toggleStyle(.switch).labelsHidden().disabled(busy || (!login && !session.waiting))
                }.frame(height: 49).padding(.horizontal, 18)
                    .onAppear { login = StandbyRestoreMarker.load().autoResume }
                inset
            } else {
                HStack(spacing: 13) {
                    RemoteIcon("power")
                    Text("登录后恢复待命")
                    Spacer()
                    Toggle("登录后恢复待命", isOn: Binding(get: { login }, set: { changeLogin($0) }))
                        .toggleStyle(.switch).labelsHidden().disabled(busy || (!login && !session.waiting))
                }.frame(height: 49).padding(.horizontal, 18)
                    .onAppear { login = SMAppService.mainApp.status == .enabled &&
                        UserDefaults.standard.bool(forKey: "remote.resumeAfterLogin") }
                inset
            }
            RemoteRow("waveform.path.ecg", "连接诊断") { onNavigate(.check(nil)) }
        }
    }

    private var history: some View {
        RemoteCard {
            if session.history.isEmpty {
                Text("暂无连接记录").foregroundStyle(.secondary).padding(18)
            }
            ForEach(session.history) { item in
                if item.id != session.history.first?.id { inset }
                HStack(spacing: 13) {
                    RemoteDeviceArt(name: item.name, size: 36)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.name).lineLimit(1)
                        Text(item.action).font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(item.timestamp.formatted(date: .abbreviated, time: .shortened))
                        .font(.caption).foregroundStyle(.secondary)
                }.padding(.horizontal, 18).frame(minHeight: 58)
            }
        }
    }

    private func changeHostAutoResume(_ enabled: Bool) {
        let hasLive = session.savedPeers.contains { $0.host && $0.access?.live == true }
        let paused = UserDefaults.standard.bool(forKey: "remote.standbyPaused")
        StandbyRestoreMarker.update { marker in
            marker.autoResume = enabled
            marker.hasLiveStandby = hasLive
            marker.standbyPaused = paused
        }
        login = enabled
    }

    private func changeLogin(_ enabled: Bool) {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                if enabled { try SMAppService.mainApp.register() }
                else { try await SMAppService.mainApp.unregister() }
                login = enabled && SMAppService.mainApp.status == .enabled
                UserDefaults.standard.set(enabled,forKey:"remote.resumeAfterLogin")
                if enabled && !login { session.status = "请在系统设置里允许登录项。" }
            } catch { session.status = "未能更新登录项，请检查应用位置和系统设置。" }
        }
    }
}

@MainActor
struct RemotePeerOptions: View {
    @ObservedObject var session: RemoteSession
    let device: SavedRemote
    let onDone: () -> Void
    @State private var forgetting = false

    var body: some View {
        if !device.host {
            RemoteCard {
                HStack(spacing: 13) {
                    RemoteDeviceArt(name: device.name, size: 60)
                    Text(device.displayName).font(.headline).lineLimit(1)
                    Spacer()
                }.padding(.horizontal, 18).frame(height: 80)
                if let wake = device.wakeOnDemand {
                    Divider().padding(.leading, 65)
                    Toggle("按需唤醒", isOn: Binding(get: { wake }, set: { session.configureWake(device, enabled: $0) }))
                        .toggleStyle(.switch).padding(18)
                }
            }
        }
        HStack {
            Button("忘记设备", role: .destructive) { forgetting = true }
                .buttonStyle(.plain).foregroundStyle(.red)
            Spacer()
            if device.host && device.access == nil && (CloudMailbox.isConfigured || device.worker != nil) {
                Button("允许跨网 10 分钟") { session.listenCloud(device); onDone() }.disabled(!session.mayInvite)
            }
        }.padding(.horizontal, 4)
        .alert("忘记「\(device.name)」？", isPresented: $forgetting) {
            Button("取消", role: .cancel) {}
            Button("忘记设备", role: .destructive) { session.forget(device); onDone() }
        } message: { Text("将断开连接并移除这台设备的配对和授权。") }
    }
}
