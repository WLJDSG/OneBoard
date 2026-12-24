import AppKit
import ServiceManagement
import SwiftUI

@MainActor
struct RemoteSecurityPreferencesView: View {
    @ObservedObject var session: RemoteSession
    @State private var login = false
    @State private var busy = false
    @State private var lockOnDisconnect = RemoteAutoLock.isEnabled
    @State private var privacyCurtain = RemotePrivacyCurtain.isEnabled

    private var inset: some View { Divider().padding(.leading, 65) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            RemoteSectionHeader("启动与隐私")
            RemoteCard {
                if ProcessInfo.processInfo.arguments.contains("--oneboard-parent") {
                    RemoteToggleRow("power", "启动时自动待命",
                                    subtitle: "打开 OneBoard 后自动恢复可信设备连接",
                                    isOn: Binding(get: { login }, set: { changeHostAutoResume($0) }),
                                    disabled: busy || (!login && !session.waiting))
                } else {
                    RemoteToggleRow("power", "登录后自动待命",
                                    subtitle: "登录系统后自动恢复可信设备连接",
                                    isOn: Binding(get: { login }, set: { changeLogin($0) }),
                                    disabled: busy || (!login && !session.waiting))
                }
                inset
                RemoteToggleRow("eye.slash", "隐私黑屏",
                                subtitle: "远程操作时遮蔽本机画面，按 ⌃⌥Esc 退出",
                                isOn: Binding(
                                    get: { privacyCurtain },
                                    set: { value in
                                        privacyCurtain = value
                                        RemotePrivacyCurtain.isEnabled = value
                                        session.syncPrivacyCurtain()
                                    }
                                ))
                inset
                RemoteToggleRow("lock", "断开后锁屏",
                                subtitle: "最后一台设备断开后自动锁定 Mac",
                                isOn: Binding(
                                    get: { lockOnDisconnect },
                                    set: { value in
                                        lockOnDisconnect = value
                                        RemoteAutoLock.isEnabled = value
                                    }
                                ))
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
        VStack(alignment: .leading, spacing: 12) {
            RemoteSectionHeader("跨网连接")
            if WorkerTransport.defaultEndpoint != nil {
                RemoteCard {
                    HStack(spacing: 13) {
                        RemoteIcon("network")
                        VStack(alignment: .leading, spacing: 2) {
                            Text("自动直连")
                                .font(.system(size: 14, weight: .medium))
                            Text("同网与蜂窝网络均支持加密直连")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        HStack(spacing: 5) {
                            Circle().fill(Color.green).frame(width: 7, height: 7)
                            Text("已就绪")
                                .font(.system(size: 12, weight: .medium))
                        }
                    }
                    .padding(.horizontal, 18)
                    .frame(minHeight: 56)
                }
                DisclosureGroup("自建服务（高级）", isExpanded: $showAdvanced) {
                    VStack(alignment: .leading, spacing: 14) {
                        PersonalServiceView(session: session)
                        RemoteCard {
                            RemoteRow("icloud", "iCloud 邀请", value: CloudMailbox.isConfigured ? "已配置" : "未配置")
                        }
                    }
                    .padding(.top, 10)
                }
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.secondary)
                .task {
                    if (try? await PersonalServiceStore.shared.load()) != nil {
                        showAdvanced = true
                    }
                }
            } else {
                PersonalServiceView(session: session)
                RemoteCard {
                    RemoteRow("icloud", "iCloud 邀请", value: CloudMailbox.isConfigured ? "已配置" : "未配置")
                }
            }
        }
    }
}

@MainActor
struct RemoteHistoryView: View {
    @ObservedObject var session: RemoteSession
    @State private var confirmClear = false

    private var inset: some View { Divider().padding(.leading, 65) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                RemoteSectionHeader("最近 30 天")
                Spacer()
                if !session.history.isEmpty {
                    Button("清空") { confirmClear = true }
                        .buttonStyle(.plain)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.trailing, 4)
                }
            }
            RemoteCard {
                if session.history.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "clock.arrow.circlepath")
                            .font(.system(size: 22))
                            .foregroundStyle(.tertiary)
                        Text("暂无连接记录")
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 32)
                }
                let activeIDs = Set(session.links.compactMap(\.historyID))
                ForEach(session.history) { item in
                    if item.id != session.history.first?.id { inset }
                    let suffix = AccessRecord.disambiguator(for: item, savedPeers: session.savedPeers)
                    let active = item.recordKind == "session" && item.endedAt == nil && activeIDs.contains(item.id)
                    HStack(spacing: 13) {
                        RemoteDeviceArt(name: item.name, size: 36)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(item.name).font(.system(size: 14, weight: .medium)).lineLimit(1)
                                if let suffix {
                                    Text(verbatim: suffix)
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(.tertiary)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(RemotePalette.secondaryFill, in: .rect(cornerRadius: 4))
                                }
                            }
                            Text(AccessRecord.displaySummary(for: item, isActive: active))
                                .font(.system(size: 12))
                                .foregroundStyle(active ? Color.green : .secondary)
                        }
                        Spacer()
                        Text(AccessRecord.displayTime(item.timestamp))
                            .font(.system(size: 12)).monospacedDigit().foregroundStyle(.secondary)
                    }.padding(.horizontal, 18).frame(minHeight: 56)
                }
            }
        }
        .alert("清空全部连接记录？", isPresented: $confirmClear) {
            Button("取消", role: .cancel) {}
            Button("清空", role: .destructive) { session.clearHistory() }
        } message: {
            Text("仅移除最近 30 天的本地记录，不影响已配对设备。")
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
