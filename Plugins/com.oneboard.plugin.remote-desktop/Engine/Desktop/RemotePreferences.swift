import AppKit
import ServiceManagement
import SwiftUI

@MainActor
struct RemoteSecurityPreferencesView: View {
    @ObservedObject var session: RemoteSession
    @Binding var enabled: Bool
    @State private var login = false
    @State private var busy = false
    @State private var lockOnDisconnect = RemoteAutoLock.isEnabled
    @State private var privacyCurtain = RemotePrivacyCurtain.isEnabled

    private var inset: some View { Divider().padding(.leading, 65) }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 8) {
                RemoteSectionHeader("访问与启动")
                RemoteCard {
                    RemoteToggleRow("display", "远程访问", isOn: $enabled)
                    inset
                    if ProcessInfo.processInfo.arguments.contains("--oneboard-parent") {
                        RemoteToggleRow("power", "随 OneBoard 启动恢复待命",
                                        isOn: Binding(get: { login }, set: { changeHostAutoResume($0) }),
                                        disabled: busy || (!login && !session.waiting))
                    } else {
                        RemoteToggleRow("power", "登录后恢复待命",
                                        isOn: Binding(get: { login }, set: { changeLogin($0) }),
                                        disabled: busy || (!login && !session.waiting))
                    }
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                RemoteSectionHeader("隐私与安全")
                RemoteCard {
                    RemoteToggleRow("eye.slash", "远程操作时黑屏遮罩",
                                    subtitle: "仅本机黑屏，按 ⌃⌥Esc 退出",
                                    isOn: Binding(
                                        get: { privacyCurtain },
                                        set: { value in
                                            privacyCurtain = value
                                            RemotePrivacyCurtain.isEnabled = value
                                            session.syncPrivacyCurtain()
                                        }
                                    ))
                    inset
                    RemoteToggleRow("lock", "断开后熄屏锁定",
                                    subtitle: "锁屏后需在 Mac 上解锁",
                                    isOn: Binding(
                                        get: { lockOnDisconnect },
                                        set: { value in
                                            lockOnDisconnect = value
                                            RemoteAutoLock.isEnabled = value
                                        }
                                    ))
                }
            }
        }
        .onAppear {
            privacyCurtain = RemotePrivacyCurtain.isEnabled
            lockOnDisconnect = RemoteAutoLock.isEnabled
            if ProcessInfo.processInfo.arguments.contains("--oneboard-parent") {
                login = StandbyRestoreMarker.load().autoResume
            } else {
                login = SMAppService.mainApp.status == .enabled &&
                    UserDefaults.standard.bool(forKey: "remote.resumeAfterLogin")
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
                UserDefaults.standard.set(enabled, forKey: "remote.resumeAfterLogin")
                if enabled && !login { session.status = "请在系统设置里允许登录项。" }
            } catch { session.status = "未能更新登录项，请检查应用位置和系统设置。" }
        }
    }
}

@MainActor
struct RemoteCrossNetworkView: View {
    @ObservedObject var session: RemoteSession
    @State private var showAdvanced = WorkerTransport.defaultEndpoint == nil

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if WorkerTransport.defaultEndpoint != nil {
                RemoteCard {
                    HStack(alignment: .top, spacing: 14) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 24))
                            .foregroundStyle(.green)
                            .padding(.top, 2)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("内置跨网直连已就绪")
                                .font(.system(size: 15, weight: .semibold))
                            Text("可信设备在同网和蜂窝网络下会自动建立端到端加密直连，无需额外配置或手动开启。媒体流不经中继。")
                                .font(.system(size: 12.5))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(18)
                }
                DisclosureGroup("高级选项：自建邀请服务与状态", isExpanded: $showAdvanced) {
                    VStack(alignment: .leading, spacing: 18) {
                        PersonalServiceView(session: session)
                        VStack(alignment: .leading, spacing: 8) {
                            RemoteSectionHeader("其他邀请通道")
                            RemoteCard {
                                RemoteRow("icloud", "iCloud 邀请", value: CloudMailbox.isConfigured ? "已配置" : "未配置")
                            }
                        }
                    }
                    .padding(.top, 12)
                }
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)
                .task {
                    if (try? await PersonalServiceStore.shared.load()) != nil {
                        showAdvanced = true
                    }
                }
            } else {
                PersonalServiceView(session: session)
                VStack(alignment: .leading, spacing: 8) {
                    RemoteSectionHeader("其他邀请通道")
                    RemoteCard {
                        RemoteRow("icloud", "iCloud 邀请", value: CloudMailbox.isConfigured ? "已配置" : "未配置")
                    }
                }
            }
        }
    }
}

@MainActor
struct RemoteHistoryView: View {
    @ObservedObject var session: RemoteSession

    private var inset: some View { Divider().padding(.leading, 65) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            RemoteSectionHeader("最近 30 天（最多 80 条）")
            RemoteCard {
                if session.history.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "clock.arrow.circlepath")
                            .font(.system(size: 22))
                            .foregroundStyle(.tertiary)
                        Text("暂无连接记录")
                            .font(.system(size: 14, weight: .medium))
                        Text("连接、授权与断开记录会显示在这里")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 28)
                }
                ForEach(session.history) { item in
                    if item.id != session.history.first?.id { inset }
                    HStack(spacing: 13) {
                        RemoteDeviceArt(name: item.name, size: 36)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.name).font(.system(size: 14, weight: .medium)).lineLimit(1)
                            Text(item.action).font(.system(size: 12)).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(item.timestamp.formatted(date: .abbreviated, time: .shortened))
                            .font(.system(size: 12)).monospacedDigit().foregroundStyle(.secondary)
                    }.padding(.horizontal, 18).frame(minHeight: 56)
                }
            }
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
                    RemoteToggleRow("bolt.horizontal", "按需唤醒",
                                    subtitle: "同网连接时尝试唤醒睡眠中的 Mac",
                                    isOn: Binding(get: { wake }, set: { session.configureWake(device, enabled: $0) }))
                }
            }
        }
        HStack {
            Button("忘记设备", role: .destructive) { forgetting = true }
                .buttonStyle(.plain)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.red)
            Spacer()
            if device.host && device.access == nil && (RemoteSession.hasCrossNetworkSignaling || device.worker != nil) {
                Button("允许跨网 10 分钟") { session.listenCloud(device); onDone() }
                    .buttonStyle(RemoteSecondaryButton())
                    .disabled(!session.mayInvite)
            }
        }.padding(.horizontal, 4)
        .alert("忘记「\(device.name)」？", isPresented: $forgetting) {
            Button("取消", role: .cancel) {}
            Button("忘记设备", role: .destructive) { session.forget(device); onDone() }
        } message: { Text("将断开连接并移除这台设备的配对和授权。") }
    }
}
