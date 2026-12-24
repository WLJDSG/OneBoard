import AppKit
import SwiftUI

@MainActor
struct RemoteDesktopSettingsView: View {
    @ObservedObject var launcher: RemoteDesktopLauncher
    @ObservedObject private var theme = PluginThemeObserver.shared

    enum Tab: String, CaseIterable, Identifiable {
        case devices
        case away
        case securityAndNetwork
        case history

        var id: String { rawValue }
        var title: String {
            switch self {
            case .devices: "设备"
            case .away: "外出待机"
            case .securityAndNetwork: "安全与网络"
            case .history: "连接记录"
            }
        }
    }

    enum ActiveSheet: Identifiable, Equatable {
        case add
        case access(String)

        var id: String {
            switch self {
            case .add: "add"
            case .access(let peerID): "access-\(peerID)"
            }
        }
    }

    @State private var selectedTab: Tab = .devices
    @State private var activeSheet: ActiveSheet?
    @State private var confirmStop = false
    @State private var confirmClearHistory = false
    @State private var confirmUnbindWorker = false
    @State private var confirmRegisterPeerID: String?

    // Away tab local draft state (synced when snapshot arrives / running changes)
    @State private var awayOwnerID = ""
    @State private var awayHours = 8
    @State private var awayPreventIdle = true
    @State private var awayPreventDisplaySleep = false

    // Departure check local expand state
    @State private var expandedTrial: String? // "nearby" | "external"
    @State private var showDepartureDetails = false

    // Cross-network local state
    @State private var showAdvancedCrossNetwork = false
    @State private var manualWorkerURL = ""
    @State private var copiedDeployCommand = false
    @State private var copiedParamKey: String?
    @State private var showDeployParams = false
    @State private var selectedWorkerPeerID = ""
    @FocusState private var workerURLFocused: Bool

    private var snap: RemoteEngineSnapshot? { launcher.snapshot }

    var body: some View {
        let _ = theme.revision
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let snap {
                    if snap.connected && snap.hosting {
                        liveSharingBanner(snap)
                    }
                    topTabBar(snap)
                    if !launcher.transientNotice.isEmpty {
                        noticeText(launcher.transientNotice)
                    } else if !snap.statusNotice.isEmpty && activeSheet != .add {
                        noticeText(snap.statusNotice)
                    }
                    tabBody(snap)
                } else if let err = launcher.error {
                    errorCard(err)
                } else {
                    loadingCard
                }
            }
            .padding(.horizontal, PluginMetrics.pageInset)
            .padding(.top, 8)
            .padding(.bottom, 28)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicators(.hidden)
        .onAppear {
            launcher.setSettingsUIVisible(true)
        }
        .onDisappear {
            launcher.setSettingsUIVisible(false)
        }
        .onChange(of: selectedTab) { _, tab in
            if tab == .away {
                launcher.send(.prepareAwayTab)
            } else if tab == .devices {
                launcher.send(.refresh)
            }
        }
        .onChange(of: snap?.away.running) { _, running in
            guard running == true, let away = snap?.away else { return }
            awayHours = away.awayHours
            awayPreventIdle = away.preventIdle
            awayPreventDisplaySleep = away.preventDisplaySleep
        }
        .onChange(of: snap?.crossNetwork.boundHost) { _, host in
            if host != nil {
                showAdvancedCrossNetwork = true
            }
        }
        .onChange(of: snap?.pendingApproval?.id) { _, id in
            if id != nil {
                activeSheet = nil
                selectedTab = .devices
            }
        }
        .sheet(item: $activeSheet, onDismiss: {
            launcher.send(.endInvite)
        }) { sheet in
            if let snap {
                switch sheet {
                case .add:
                    RemoteEmbeddedAddDeviceSheet(
                        launcher: launcher,
                        snap: snap,
                        onClose: { activeSheet = nil }
                    )
                case .access(let peerID):
                    RemoteEmbeddedPeerAccessSheet(
                        launcher: launcher,
                        snap: snap,
                        peerID: peerID,
                        onClose: { activeSheet = nil }
                    )
                }
            }
        }
        .sheet(item: Binding(
            get: { snap?.pendingApproval },
            set: { _ in }
        )) { approval in
            RemoteEmbeddedApprovalSheet(
                launcher: launcher,
                approval: approval
            )
            .interactiveDismissDisabled(true)
        }
        .alert("关闭远程访问？", isPresented: $confirmStop) {
            Button("取消", role: .cancel) {}
            Button("停止共享和待命", role: .destructive) {
                launcher.send(.disableAccess)
            }
        }
        .alert("连接期间将暂停待命", isPresented: Binding(
            get: { launcher.deferredConnectPrompt != nil },
            set: { if !$0 { launcher.deferredConnectPrompt = nil } }
        )) {
            Button("取消", role: .cancel) { launcher.deferredConnectPrompt = nil }
            Button("继续连接") {
                if let req = launcher.deferredConnectPrompt {
                    launcher.deferredConnectPrompt = nil
                    launcher.send(.connectMac(peerID: req.id, confirmPauseStandby: true))
                }
            }
        }
        .alert("清空全部连接记录？", isPresented: $confirmClearHistory) {
            Button("取消", role: .cancel) {}
            Button("清空", role: .destructive) {
                launcher.send(.clearHistory)
            }
        } message: {
            Text("仅移除最近 30 天的本地记录，不影响已配对设备。")
        }
        .alert("解除绑定自建服务？", isPresented: $confirmUnbindWorker) {
            Button("取消", role: .cancel) {}
            Button("解除绑定", role: .destructive) {
                launcher.send(.unbindPersonalWorker)
            }
        } message: {
            if let host = snap?.crossNetwork.boundHost {
                Text("将移除本机与 \(host) 的绑定，不会删除 Cloudflare 账户中的 Worker。")
            }
        }
        .alert("允许这台设备使用自建服务？", isPresented: Binding(
            get: { confirmRegisterPeerID != nil },
            set: { if !$0 { confirmRegisterPeerID = nil } }
        )) {
            Button("取消", role: .cancel) { confirmRegisterPeerID = nil }
            Button("登记并发送") {
                if let id = confirmRegisterPeerID {
                    confirmRegisterPeerID = nil
                    launcher.send(.registerPeerOnWorker(peerID: id))
                }
            }
        } message: {
            if let id = confirmRegisterPeerID,
               let peer = snap?.savedPeers.first(where: { $0.id == id }) {
                Text("将向自建服务登记 \(peer.name) 的公钥。")
            }
        }
    }

    // MARK: - Top Chrome

    private var loadingCard: some View {
        PluginSettingsCard {
            HStack(spacing: 12) {
                ProgressView().controlSize(.small)
                Text("正在连接远程桌面服务…")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .padding(18)
        }
    }

    private func errorCard(_ message: String) -> some View {
        PluginSettingsCard {
            HStack(spacing: 12) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                Text(message)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("重试") {
                    launcher.open(background: true)
                }
                .buttonStyle(PluginActionStyle(prominent: true))
            }
            .padding(18)
        }
    }

    private func topTabBar(_ snap: RemoteEngineSnapshot) -> some View {
        HStack {
            RemoteSegmentedControl(
                selection: $selectedTab,
                options: Tab.allCases.map { PluginPickerOption($0, $0.title) }
            )
            Spacer()
            if snap.away.running {
                HStack(spacing: 5) {
                    Circle().fill(Color.green).frame(width: 7, height: 7)
                    Text("外出待机中")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                }
            } else if snap.departure.needsAttention && selectedTab != .away && !snap.savedPeers.isEmpty {
                Button {
                    selectedTab = .away
                } label: {
                    HStack(spacing: 5) {
                        Circle().fill(Color.orange).frame(width: 7, height: 7)
                        Text("待处理")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func liveSharingBanner(_ snap: RemoteEngineSnapshot) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "rectangle.on.rectangle.fill")
                .foregroundStyle(PluginPalette.accent)
            Button {
                selectedTab = .devices
            } label: {
                Text("正在共享屏幕 · \(snap.connectedLabel)")
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
            }
            .buttonStyle(.plain)
            Spacer()
            if selectedTab != .devices && snap.hasPendingControlOrBinding {
                Button("处理请求") {
                    launcher.send(.endInvite)
                    selectedTab = .devices
                }
                .buttonStyle(PluginActionStyle(prominent: true))
            }
            Button("停止共享") {
                launcher.send(.stopSharing)
            }
            .buttonStyle(.plain)
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundStyle(.red)
            .padding(.horizontal, 11)
            .frame(height: 28)
            .background(Color.red.opacity(0.10), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .padding(.horizontal, 14)
        .frame(height: 44)
        .background(PluginPalette.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(PluginPalette.accent.opacity(0.18))
        )
    }

    private func noticeText(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12.5))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 4)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private func tabBody(_ snap: RemoteEngineSnapshot) -> some View {
        switch selectedTab {
        case .devices:
            devicesTab(snap)
        case .away:
            awayTab(snap)
        case .securityAndNetwork:
            securityAndNetworkTab(snap)
        case .history:
            historyTab(snap)
        }
    }

    // MARK: - Tab 1: 设备

    @ViewBuilder
    private func devicesTab(_ snap: RemoteEngineSnapshot) -> some View {
        if snap.connecting && !snap.hosting {
            PluginSettingsCard {
                HStack(spacing: 12) {
                    ProgressView().controlSize(.small)
                    Text(snap.statusNotice.isEmpty ? "正在连接…" : snap.statusNotice)
                        .font(.system(size: 13))
                    Spacer()
                    Button("取消连接") {
                        launcher.send(.cancelConnect)
                    }
                    .buttonStyle(PluginActionStyle(prominent: false))
                }
                .padding(16)
            }
        }

        ForEach(snap.activeLinks) { link in
            activeLinkCard(link)
        }

        PluginSettingsCard {
            HStack(spacing: 14) {
                RemoteDeviceArt(name: snap.modelName, size: 78)
                    .frame(width: 78, height: 64)
                VStack(alignment: .leading, spacing: 5) {
                    Text(snap.modelName)
                        .font(.system(size: 16, weight: .semibold))
                    HStack(spacing: 6) {
                        Circle()
                            .fill(toneColor(snap.statusTone))
                            .frame(width: 7, height: 7)
                        Text(snap.statusText)
                            .font(.system(size: 12.5))
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 12)
                Toggle("远程访问", isOn: Binding(
                    get: { snap.accepting },
                    set: { enabled in
                        if enabled {
                            if snap.trustedCount == 0 {
                                openAddSheet()
                            } else {
                                launcher.send(.enableAccess)
                            }
                        } else if snap.needsConfirmStop {
                            confirmStop = true
                        } else {
                            launcher.send(.disableAccess)
                        }
                    }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .help("开启或关闭远程访问")

                Button("添加设备") {
                    openAddSheet()
                }
                .buttonStyle(PluginActionStyle(prominent: true))
                .disabled(!(snap.canSwitch || snap.mayInvite))
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
        }

        sectionHeader("我的设备")

        if snap.savedPeers.isEmpty {
            PluginSettingsCard {
                HStack(spacing: 12) {
                    Image(systemName: "display.2")
                        .font(.system(size: 18))
                        .foregroundStyle(.secondary)
                    Text("尚未配对设备")
                        .font(.system(size: 13.5))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("添加设备") {
                        openAddSheet()
                    }
                    .buttonStyle(PluginActionStyle(prominent: true))
                    .disabled(!(snap.canSwitch || snap.mayInvite))
                }
                .padding(18)
            }
        } else {
            PluginSettingsCard {
                VStack(spacing: 0) {
                    ForEach(Array(snap.savedPeers.enumerated()), id: \.element.id) { index, peer in
                        if index > 0 {
                            Divider().padding(.leading, 76)
                        }
                        peerRow(peer, canConnect: snap.canSwitch)
                    }
                }
            }
        }

        if !snap.transferStatus.isEmpty {
            noticeText(snap.transferStatus)
        }
    }

    private func peerRow(_ peer: RemotePeerDTO, canConnect: Bool) -> some View {
        HStack(spacing: 12) {
            Button {
                launcher.send(.prepareAccessSheet)
                activeSheet = .access(peer.id)
            } label: {
                HStack(spacing: 14) {
                    RemoteDeviceArt(name: peer.name, size: peer.host ? 44 : 52)
                        .frame(width: 48, height: 48)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(peer.displayName)
                                .font(.system(size: 14, weight: .medium))
                                .lineLimit(1)
                            if let suffix = peer.disambiguator {
                                Text(verbatim: suffix)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(.tertiary)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(PluginPalette.hover, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                            }
                        }
                        Text(peer.statusText)
                            .font(.system(size: 12))
                            .foregroundStyle(peer.isConnected ? Color.green : .secondary)
                    }
                    Spacer(minLength: 4)
                    if peer.host {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.tertiary)
                    }
                }
                .frame(minHeight: 64)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("设备权限")

            if !peer.host {
                Button("连接") {
                    launcher.send(.connectMac(peerID: peer.id, confirmPauseStandby: false))
                }
                .buttonStyle(PluginActionStyle(prominent: true))
                .disabled(!canConnect)
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, 18)
    }

    private func activeLinkCard(_ link: RemoteActiveLinkDTO) -> some View {
        PluginSettingsCard {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 14) {
                    RemoteDeviceArt(name: link.name, size: 42).frame(width: 46, height: 46)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(link.displayName)
                            .font(.system(size: 14.5, weight: .medium))
                            .lineLimit(1)
                        Text(link.stateText)
                            .font(.system(size: 12))
                            .foregroundStyle(link.controls ? PluginPalette.accent : .secondary)
                    }
                    Spacer(minLength: 6)
                    if link.controls {
                        Button("收回操作") {
                            launcher.send(.revokeControl)
                        }
                        .buttonStyle(PluginActionStyle(prominent: false))
                    }
                    Button(link.connected ? "断开" : "取消", role: .destructive) {
                        launcher.send(.disconnectLink(linkID: link.id))
                    }
                    .buttonStyle(PluginActionStyle(prominent: false))
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)

                if link.requestingControl {
                    Divider()
                    VStack(alignment: .leading, spacing: 8) {
                        Text("允许控制整个桌面？").font(.system(size: 13.5, weight: .semibold))
                        Text(link.controlRequestIsUpgrade ? "更新授权后，验证身份即可控制桌面。" : "允许在本次连接中操作桌面。")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                        if link.hasOtherController {
                            Text("允许后将收回另一台设备的操作权限。")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                        }
                        HStack {
                            Spacer()
                            if link.isGranting {
                                Button("取消授权") { launcher.send(.cancelGrant) }
                                    .buttonStyle(PluginActionStyle(prominent: false))
                            } else {
                                Button("拒绝") { launcher.send(.denyControl(linkID: link.id)) }
                                    .buttonStyle(PluginActionStyle(prominent: false))
                                Button("允许控制") { launcher.send(.grantControl(linkID: link.id)) }
                                    .buttonStyle(PluginActionStyle(prominent: true))
                                    .disabled(!link.canGrantControl)
                            }
                        }
                    }
                    .padding(16)
                }

                if link.hasLegacyBinding {
                    Divider()
                    HStack {
                        Text("允许此设备以后免重新配对？")
                            .font(.system(size: 13, weight: .medium))
                        Spacer()
                        Button("拒绝") { launcher.send(.rejectLegacyBinding(linkID: link.id)) }
                            .buttonStyle(PluginActionStyle(prominent: false))
                        Button("记住设备") { launcher.send(.acceptLegacyBinding(linkID: link.id)) }
                            .buttonStyle(PluginActionStyle(prominent: true))
                    }
                    .padding(16)
                }

                if link.pairingWaitingSave {
                    Divider()
                    Label("正在等待设备确认保存", systemImage: "clock")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                        .padding(16)
                } else if let receiptTitle = link.receiptTitle {
                    Divider()
                    VStack(alignment: .leading, spacing: 4) {
                        Text(receiptTitle).font(.system(size: 13, weight: .semibold))
                        ForEach(link.receiptDetails, id: \.self) { line in
                            Text(line).font(.system(size: 12)).foregroundStyle(.secondary)
                        }
                    }
                    .padding(16)
                }
            }
        }
    }

    // MARK: - Tab 2: 外出待机

    @ViewBuilder
    private func awayTab(_ snap: RemoteEngineSnapshot) -> some View {
        let trusted = snap.savedPeers.filter { $0.host && $0.accessLive }
        let selectedPeer = snap.away.running
            ? trusted.first { $0.id == snap.away.ownerPeerID }
            : (trusted.first { $0.id == awayOwnerID } ?? trusted.first)

        if let peer = selectedPeer {
            sectionHeader("待机选项")
            PluginSettingsCard {
                VStack(spacing: 0) {
                    if trusted.count > 1 {
                        HStack(spacing: 12) {
                            rowIcon("desktopcomputer")
                            Text("待机设备").font(.system(size: 13.5))
                            Spacer()
                            PluginDropdownPicker(
                                selection: Binding(
                                    get: { peer.id },
                                    set: { awayOwnerID = $0 }
                                ),
                                options: trusted.map { item in
                                    PluginPickerOption(item.id, item.disambiguator.map { "\(item.name) (\($0))" } ?? item.name)
                                },
                                width: 180
                            )
                            .disabled(snap.away.running)
                        }
                        .padding(.horizontal, 16)
                        .frame(minHeight: 48)
                        Divider().padding(.leading, 56)
                    }

                    HStack(spacing: 12) {
                        rowIcon("clock")
                        VStack(alignment: .leading, spacing: 2) {
                            Text("待机时长").font(.system(size: 13.5))
                            if let end = snap.away.awayUntil, snap.away.running {
                                Text("待机至 \(end.formatted(date: .omitted, time: .shortened))")
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        RemoteSegmentedControl(
                            selection: $awayHours,
                            options: [1, 8, 24].map { PluginPickerOption($0, "\($0) 小时") },
                            compact: true
                        )
                        .disabled(snap.away.running)
                    }
                    .padding(.horizontal, 16)
                    .frame(minHeight: 50)

                    Divider().padding(.leading, 56)
                    toggleRow("powerplug", "接电时防止闲置睡眠", nil, isOn: $awayPreventIdle, disabled: snap.away.running)
                    Divider().padding(.leading, 56)
                    toggleRow("sun.max", "接电时保持屏幕唤醒", "防止待机期间自动锁屏", isOn: $awayPreventDisplaySleep, disabled: snap.away.running || !awayPreventIdle)
                    Divider().padding(.leading, 56)
                    toggleRow("eye.slash", "隐私黑屏", "远程操作时遮蔽本机画面，按 ⌃⌥Esc 退出", isOn: Binding(
                        get: { snap.away.privacyCurtain },
                        set: { launcher.send(.setPrivacyCurtain($0)) }
                    ))
                    Divider()
                    HStack(spacing: 12) {
                        Label("锁屏后仍需在 Mac 上解锁", systemImage: "lock.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 12)
                        if snap.away.running {
                            Button("结束待机") {
                                launcher.send(.stopAway)
                            }
                            .buttonStyle(PluginActionStyle(prominent: false))
                        } else if !snap.waiting {
                            Button("开启远程访问") {
                                launcher.send(.enableAccess)
                            }
                            .buttonStyle(PluginActionStyle(prominent: true))
                        } else if snap.away.powerActive {
                            Button("结束现有防睡眠") {
                                launcher.send(.stopPowerLease)
                            }
                            .buttonStyle(PluginActionStyle(prominent: false))
                        } else {
                            Button("待机 \(awayHours) 小时") {
                                launcher.send(.startAway(
                                    peerID: peer.id,
                                    hours: awayHours,
                                    preventIdle: awayPreventIdle,
                                    preventDisplaySleep: awayPreventIdle && awayPreventDisplaySleep
                                ))
                            }
                            .buttonStyle(PluginActionStyle(prominent: true))
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                }
            }
        } else if snap.away.running {
            PluginSettingsCard {
                HStack {
                    Text("待机设备授权已失效。").font(.system(size: 13.5))
                    Spacer()
                    Button("结束待机") { launcher.send(.stopAway) }
                        .buttonStyle(PluginActionStyle(prominent: false))
                }
                .padding(16)
            }
        } else {
            PluginSettingsCard {
                HStack(spacing: 12) {
                    Image(systemName: "suitcase.fill")
                        .foregroundStyle(.secondary)
                    Text("信任一台设备后可开启外出待机。")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("添加设备") { openAddSheet() }
                        .buttonStyle(PluginActionStyle(prominent: true))
                }
                .padding(16)
            }
        }

        departureSection(snap.departure, peers: snap.savedPeers.filter(\.host))
    }

    @ViewBuilder
    private func departureSection(_ dep: RemoteDepartureDTO, peers: [RemotePeerDTO]) -> some View {
        sectionHeader("出门前检查")

        PluginSettingsCard {
            HStack(spacing: 12) {
                Image(systemName: dep.needsAttention ? "exclamationmark.circle.fill" : (dep.localStatusTone == "green" ? "checkmark.circle.fill" : "clock.fill"))
                    .font(.system(size: 26, weight: .medium))
                    .foregroundStyle(dep.needsAttention ? .orange : (dep.localStatusTone == "green" ? .green : PluginPalette.accent))
                VStack(alignment: .leading, spacing: 3) {
                    Text(dep.overviewTitle)
                        .font(.system(size: 14.5, weight: .semibold))
                    HStack(spacing: 6) {
                        if peers.count > 1 {
                            PluginDropdownPicker(
                                selection: Binding(
                                    get: { dep.selectedPeerID },
                                    set: { launcher.send(.selectDeparturePeer(peerID: $0)) }
                                ),
                                options: peers.map { item in
                                    PluginPickerOption(item.id, item.disambiguator.map { "\(item.name) (\($0))" } ?? item.name)
                                },
                                width: 160,
                                compact: true
                            )
                        } else if let first = peers.first {
                            Text(first.name)
                        }
                        if !peers.isEmpty { Text("·") }
                        Text(dep.detailTimestampText)
                    }
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                }
                Spacer()
                Button("重新检测") { launcher.send(.refreshDeparture) }
                    .buttonStyle(PluginActionStyle(prominent: false))
            }
            .padding(16)
        }

        if !dep.issues.isEmpty {
            PluginSettingsCard {
                VStack(spacing: 0) {
                    ForEach(Array(dep.issues.enumerated()), id: \.element.id) { idx, issue in
                        if idx > 0 { Divider().padding(.leading, 16) }
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(issue.title).font(.system(size: 13.5, weight: .medium))
                                Text(issue.hint).font(.system(size: 12)).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if let buttonTitle = issue.buttonTitle {
                                Button(buttonTitle) {
                                    handleDepartureIssue(issue.actionKind, peerID: dep.selectedPeerID)
                                }
                                .buttonStyle(PluginActionStyle(prominent: false))
                            }
                        }
                        .padding(.horizontal, 16)
                        .frame(minHeight: 56)
                    }
                }
            }
        }

        PluginSettingsCard {
            VStack(spacing: 0) {
                trialRow("wifi", "同网试连", dep.localStatusText, tone: dep.localStatusTone, expanded: expandedTrial == "nearby") {
                    expandedTrial = expandedTrial == "nearby" ? nil : "nearby"
                }
                if expandedTrial == "nearby" {
                    Divider()
                    trialGuide(dep, external: false)
                }
                Divider().padding(.leading, expandedTrial == "nearby" ? 0 : 56)
                trialRow("globe", "跨网试连", dep.remoteStatusText, tone: dep.remoteStatusTone, expanded: expandedTrial == "external") {
                    expandedTrial = expandedTrial == "external" ? nil : "external"
                }
                if expandedTrial == "external" {
                    Divider()
                    trialGuide(dep, external: true)
                }
            }
        }

        let readyCount = dep.statusRows.filter { $0.tone == "green" }.count
        PluginSettingsCard {
            VStack(spacing: 0) {
                Button {
                    withAnimation(.easeOut(duration: 0.18)) {
                        showDepartureDetails.toggle()
                    }
                } label: {
                    HStack(spacing: 12) {
                        rowIcon("checklist")
                        Text("各项状态详情")
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(.primary)
                        Spacer()
                        Text("\(readyCount)/\(dep.statusRows.count) 项就绪")
                            .font(.system(size: 12))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                        Image(systemName: showDepartureDetails ? "chevron.down" : "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.horizontal, 16)
                    .frame(minHeight: 46)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if showDepartureDetails {
                    Divider()
                    ForEach(Array(dep.statusRows.enumerated()), id: \.element.id) { idx, row in
                        if idx > 0 { Divider().padding(.leading, 56) }
                        HStack(spacing: 12) {
                            rowIcon(statusRowSymbol(row.id))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(row.title)
                                    .font(.system(size: 13.5))
                                    .foregroundStyle(.primary)
                                if let tip = row.tip, !tip.isEmpty {
                                    Text(tip)
                                        .font(.system(size: 12))
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Spacer(minLength: 12)
                            HStack(spacing: 5) {
                                Circle()
                                    .fill(toneColor(row.tone).opacity(row.tone == "secondary" ? 0.55 : 1))
                                    .frame(width: 6.5, height: 6.5)
                                Text(row.stateText)
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(row.tone == "secondary" ? .secondary : toneColor(row.tone))
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .frame(minHeight: 48)
                    }
                }
            }
        }
    }

    private func statusRowSymbol(_ id: String) -> String {
        switch id {
        case "recording": "record.circle"
        case "accessibility": "hand.raised"
        case "grant": "checkmark.shield"
        case "power": "bolt.fill"
        case "localTrial": "wifi"
        case "remoteTrial": "globe"
        default: "circle.grid.2x2"
        }
    }

    private func handleDepartureIssue(_ kind: String, peerID: String) {
        switch kind {
        case "add": openAddSheet()
        case "manage":
            guard !peerID.isEmpty else { return }
            launcher.send(.prepareAccessSheet)
            activeSheet = .access(peerID)
        case "enable": launcher.send(.enableAccess)
        case "recording": launcher.send(.requestRecordingPermission)
        case "accessibility": launcher.send(.requestAccessibilityPermission)
        case "trialNearby": expandedTrial = "nearby"
        default: break
        }
    }

    private func trialRow(_ symbol: String, _ title: String, _ value: String, tone: String, expanded: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                rowIcon(symbol)
                Text(title).font(.system(size: 13.5))
                Spacer()
                Text(value)
                    .font(.system(size: 12, weight: tone == "secondary" ? .regular : .medium))
                    .foregroundStyle(toneColor(tone))
                Image(systemName: expanded ? "chevron.down" : "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 46)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func trialGuide(_ dep: RemoteDepartureDTO, external: Bool) -> some View {
        let result = external ? dep.remoteResult : dep.localResult
        let liveRoute = external ? dep.remoteLiveRoute : dep.localLiveRoute
        VStack(alignment: .leading, spacing: 10) {
            if let result {
                HStack(spacing: 6) {
                    Text(result.passed ? "上次通过：" : "上次失败：")
                        .fontWeight(.medium)
                        .foregroundStyle(result.passed ? Color.green : Color.red)
                    Text("\(result.dateText) · \(result.summary)")
                        .foregroundStyle(.secondary)
                }
                .font(.system(size: 12))
                if let next = result.nextStep {
                    Text(next).font(.system(size: 12)).foregroundStyle(.orange)
                }
            }
            if dep.selectedPeerID.isEmpty {
                Text("请先添加并信任一台设备。").font(.system(size: 12)).foregroundStyle(.secondary)
            } else if external && !dep.wideAvailable {
                HStack {
                    Text("请先在「安全与网络」配置邀请服务。").font(.system(size: 12)).foregroundStyle(.secondary)
                    Spacer()
                    Button("前往设置") { selectedTab = .securityAndNetwork }
                        .buttonStyle(PluginActionStyle(prominent: false))
                }
            } else if external && !dep.wideAllowed {
                HStack {
                    Text("请先在设备权限中允许跨网直连。").font(.system(size: 12)).foregroundStyle(.secondary)
                    Spacer()
                    Button("设备权限") {
                        launcher.send(.prepareAccessSheet)
                        activeSheet = .access(dep.selectedPeerID)
                    }
                    .buttonStyle(PluginActionStyle(prominent: false))
                }
            } else {
                Text(external ? "关闭手机 Wi-Fi，用蜂窝网络重连本机。" : "用已配对设备在同一 Wi-Fi 下重连本机。")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                HStack(spacing: 6) {
                    Circle().fill(liveRoute != nil ? Color.green : Color.secondary.opacity(0.45)).frame(width: 7, height: 7)
                    Text(liveRoute != nil ? "已连接（\(liveRoute!)）" : "等待设备连接…")
                        .font(.system(size: 12))
                        .foregroundStyle(liveRoute != nil ? .primary : .secondary)
                }
                HStack {
                    Button("无法连接") {
                        launcher.send(.recordTrial(peerID: dep.selectedPeerID, external: external, passed: false))
                        expandedTrial = nil
                    }
                    .buttonStyle(PluginActionStyle(prominent: false))
                    Spacer()
                    Button("画面正常") {
                        launcher.send(.recordTrial(peerID: dep.selectedPeerID, external: external, passed: true))
                        expandedTrial = nil
                    }
                    .buttonStyle(PluginActionStyle(prominent: true))
                    .disabled(liveRoute == nil)
                }
            }
        }
        .padding(16)
    }

    // MARK: - Tab 3: 安全与网络

    @ViewBuilder
    private func securityAndNetworkTab(_ snap: RemoteEngineSnapshot) -> some View {
        sectionHeader("启动与隐私")
        PluginSettingsCard {
            VStack(spacing: 0) {
                toggleRow(
                    "power",
                    "启动时自动待命",
                    "打开 OneBoard 后自动恢复可信设备连接",
                    isOn: Binding(
                        get: { snap.preferences.autoResume },
                        set: { launcher.send(.setAutoResume($0)) }
                    ),
                    disabled: snap.preferences.autoResumeDisabled
                )
                Divider().padding(.leading, 56)
                toggleRow(
                    "eye.slash",
                    "隐私黑屏",
                    "远程操作时遮蔽本机画面，按 ⌃⌥Esc 退出",
                    isOn: Binding(
                        get: { snap.preferences.privacyCurtain },
                        set: { launcher.send(.setPrivacyCurtain($0)) }
                    )
                )
                Divider().padding(.leading, 56)
                toggleRow(
                    "lock",
                    "断开后锁屏",
                    "最后一台设备断开后自动锁定 Mac",
                    isOn: Binding(
                        get: { snap.preferences.lockOnDisconnect },
                        set: { launcher.send(.setLockOnDisconnect($0)) }
                    )
                )
            }
        }

        sectionHeader("跨网连接")
        PluginSettingsCard {
            HStack(spacing: 12) {
                rowIcon("network")
                VStack(alignment: .leading, spacing: 2) {
                    Text("自动直连").font(.system(size: 13.5, weight: .medium))
                    Text("同网与蜂窝网络均支持加密直连")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                HStack(spacing: 5) {
                    Circle()
                        .fill(snap.crossNetwork.builtInReady ? Color.green : Color.secondary)
                        .frame(width: 7, height: 7)
                    Text(snap.crossNetwork.builtInReady ? "已就绪" : "需自建服务")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(snap.crossNetwork.builtInReady ? .primary : .secondary)
                }
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 54)
        }

        PluginSettingsCard {
            VStack(spacing: 0) {
                Button {
                    withAnimation(.easeOut(duration: 0.18)) {
                        showAdvancedCrossNetwork.toggle()
                    }
                } label: {
                    HStack(spacing: 12) {
                        rowIcon("server.rack")
                        VStack(alignment: .leading, spacing: 2) {
                            Text("自建服务（高级）")
                                .font(.system(size: 13.5, weight: .medium))
                                .foregroundStyle(.primary)
                            Text("自部署 Cloudflare Worker，仅转发加密信令")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 12)
                        Text(snap.crossNetwork.boundHost != nil ? "已绑定" : "未配置")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(snap.crossNetwork.boundHost != nil ? PluginPalette.accent : .secondary)
                        Image(systemName: showAdvancedCrossNetwork ? "chevron.down" : "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .frame(minHeight: 54)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if showAdvancedCrossNetwork {
                    Divider()
                    VStack(alignment: .leading, spacing: 12) {
                        if let host = snap.crossNetwork.boundHost {
                            HStack(spacing: 12) {
                                rowIcon("link")
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(verbatim: host)
                                        .font(.system(size: 13.5, weight: .medium))
                                        .textSelection(.enabled)
                                    Text(snap.crossNetwork.boundIsManual ? "已绑定自部署 Worker" : "已绑定个人邀请服务")
                                        .font(.system(size: 12))
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button("解除绑定", role: .destructive) {
                                    confirmUnbindWorker = true
                                }
                                .buttonStyle(PluginActionStyle(prominent: false))
                            }
                            Divider()
                            let onlinePeers = snap.savedPeers.filter { snap.crossNetwork.onlinePeerIDs.contains($0.id) }
                            if onlinePeers.isEmpty {
                                Text("向已配对设备共享本机后，可在此登记使用该服务。")
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary)
                            } else {
                                HStack {
                                    Text("已连接设备").font(.system(size: 13))
                                    Spacer()
                                    PluginDropdownPicker(
                                        selection: $selectedWorkerPeerID,
                                        options: [PluginPickerOption("", "选择设备")] + onlinePeers.map { PluginPickerOption($0.id, $0.name) },
                                        width: 180
                                    )
                                }
                                if let peer = onlinePeers.first(where: { $0.id == selectedWorkerPeerID }) {
                                    if peer.hasWorker {
                                        Button("重新发送服务地址") {
                                            launcher.send(.resendWorkerOffer(peerID: peer.id))
                                        }
                                        .buttonStyle(PluginActionStyle(prominent: false))
                                    } else {
                                        Button("授权这台设备") {
                                            confirmRegisterPeerID = peer.id
                                        }
                                        .buttonStyle(PluginActionStyle(prominent: true))
                                    }
                                }
                            }
                        } else {
                            HStack(spacing: 10) {
                                HStack(spacing: 8) {
                                    Image(systemName: "link")
                                        .font(.system(size: 12))
                                        .foregroundStyle(.tertiary)
                                    TextField("https://oneboard-remote.<子域>.workers.dev", text: $manualWorkerURL)
                                        .textFieldStyle(.plain)
                                        .font(.system(size: 12.5))
                                        .focused($workerURLFocused)
                                }
                                .padding(.horizontal, 10)
                                .frame(height: 32)
                                .background(PluginPalette.hover, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .strokeBorder(workerURLFocused ? PluginPalette.accent : PluginPalette.border, lineWidth: 1)
                                )

                                Button("验证并绑定") {
                                    launcher.send(.bindManualWorker(url: manualWorkerURL))
                                }
                                .buttonStyle(PluginActionStyle(prominent: true))
                                .disabled(manualWorkerURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !snap.crossNetwork.canManualBind)
                            }

                            HStack(spacing: 10) {
                                Button {
                                    let board = NSPasteboard.general
                                    board.clearContents()
                                    board.setString(snap.crossNetwork.deployCommand, forType: .string)
                                    copiedDeployCommand = true
                                } label: {
                                    Label(copiedDeployCommand ? "已复制命令" : "复制部署命令",
                                          systemImage: copiedDeployCommand ? "checkmark" : "doc.on.doc")
                                }
                                .buttonStyle(PluginActionStyle(prominent: false))
                                .disabled(!snap.crossNetwork.canManualBind)

                                if !snap.crossNetwork.ownerDeviceID.isEmpty {
                                    Button {
                                        withAnimation(.easeOut(duration: 0.16)) {
                                            showDeployParams.toggle()
                                        }
                                    } label: {
                                        HStack(spacing: 4) {
                                            Text("本机公开部署参数")
                                            Image(systemName: "chevron.right")
                                                .font(.system(size: 9.5, weight: .semibold))
                                                .rotationEffect(.degrees(showDeployParams ? 90 : 0))
                                        }
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(.secondary)
                                    }
                                    .buttonStyle(.plain)
                                }

                                Spacer()

                                Text("免费 · 无需绑卡")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.tertiary)
                            }

                            if showDeployParams && !snap.crossNetwork.ownerDeviceID.isEmpty {
                                VStack(spacing: 0) {
                                    copyableParamRow("ACCOUNT_ID", snap.crossNetwork.manualAccountID)
                                    Divider().padding(.vertical, 6)
                                    copyableParamRow("OWNER_DEVICE_ID", snap.crossNetwork.ownerDeviceID)
                                    Divider().padding(.vertical, 6)
                                    copyableParamRow("OWNER_PUBLIC_KEY", snap.crossNetwork.ownerPublicKey)
                                }
                                .padding(12)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(PluginPalette.hover.opacity(0.55), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .strokeBorder(PluginPalette.border, lineWidth: 1)
                                )
                            }
                        }

                        if let progress = snap.crossNetwork.progress {
                            HStack(spacing: 8) {
                                ProgressView().controlSize(.small)
                                Text(progress).font(.system(size: 12)).foregroundStyle(.secondary)
                            }
                        }
                        if let message = snap.crossNetwork.message {
                            Text(message).font(.system(size: 12)).foregroundStyle(.secondary)
                        }
                    }
                    .padding(16)
                    .disabled(snap.crossNetwork.progress != nil)
                }
            }
        }

        if showAdvancedCrossNetwork {
            PluginSettingsCard {
                VStack(spacing: 0) {
                    HStack(spacing: 12) {
                        rowIcon("icloud")
                        Text("iCloud 邀请").font(.system(size: 13.5))
                        Spacer()
                        Text(snap.crossNetwork.iCloudConfigured ? "已配置" : "未配置")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 16)
                    .frame(minHeight: 46)
                    Divider().padding(.leading, 56)
                    HStack(spacing: 12) {
                        rowIcon("arrow.triangle.branch")
                        VStack(alignment: .leading, spacing: 2) {
                            Text("备用中继").font(.system(size: 13.5))
                            Text(snap.crossNetwork.relayDescription)
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(snap.crossNetwork.fallbackRelayReady ? "自动兜底" : "仅直连")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(snap.crossNetwork.fallbackRelayReady ? PluginPalette.accent : .secondary)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                }
            }
        }
    }

    // MARK: - Tab 4: 连接记录

    @ViewBuilder
    private func historyTab(_ snap: RemoteEngineSnapshot) -> some View {
        if !snap.history.isEmpty {
            RemoteHistoryAnalyticsCard(items: snap.history)
        }

        HStack {
            Text("最近 30 天")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(.secondary)
            Spacer()
            if !snap.history.isEmpty {
                Button("清空") {
                    confirmClearHistory = true
                }
                .buttonStyle(.plain)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 4)

        PluginSettingsCard {
            if snap.history.isEmpty {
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
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(snap.history.enumerated()), id: \.element.id) { idx, item in
                        if idx > 0 { Divider().padding(.leading, 62) }
                        HStack(spacing: 12) {
                            RemoteDeviceArt(name: item.name, size: 34)
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(item.name)
                                        .font(.system(size: 13.5, weight: .medium))
                                        .lineLimit(1)
                                    if let suffix = item.disambiguator {
                                        Text(verbatim: suffix)
                                            .font(.system(size: 11, design: .monospaced))
                                            .foregroundStyle(.tertiary)
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 1)
                                            .background(PluginPalette.hover, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                                    }
                                }
                                if item.isActive {
                                    HStack(spacing: 5) {
                                        Circle().fill(Color.green).frame(width: 6, height: 6)
                                        Text(item.summary)
                                            .font(.system(size: 11.5, weight: .medium))
                                            .foregroundStyle(Color.green)
                                    }
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(Color.green.opacity(0.10), in: Capsule())
                                } else {
                                    Text(item.summary)
                                        .font(.system(size: 12))
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Spacer(minLength: 8)
                            Text(item.timeText)
                                .font(.system(size: 12))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 16)
                        .frame(minHeight: 54)
                    }
                }
            }
        }
    }

    // MARK: - Helpers

    private func openAddSheet() {
        launcher.send(.startInvite)
        activeSheet = .add
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.leading, 4)
            .padding(.top, 2)
    }

    private func rowIcon(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(PluginPalette.accent)
            .frame(width: 28, height: 28)
            .background(PluginPalette.accent.opacity(0.09), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func toggleRow(_ symbol: String, _ title: String, _ subtitle: String? = nil, isOn: Binding<Bool>, disabled: Bool = false) -> some View {
        HStack(spacing: 12) {
            rowIcon(symbol)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13.5))
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 12)
            Toggle(title, isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .disabled(disabled)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, subtitle == nil ? 0 : 10)
        .frame(minHeight: subtitle == nil ? 46 : 54)
    }

    private func copyableParamRow(_ label: String, _ value: String) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: label)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                Text(verbatim: value)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
            }
            Spacer(minLength: 8)
            Button {
                let board = NSPasteboard.general
                board.clearContents()
                board.setString(value, forType: .string)
                copiedParamKey = label
            } label: {
                Image(systemName: copiedParamKey == label ? "checkmark" : "doc.on.doc")
                    .font(.system(size: 11.5))
                    .foregroundStyle(copiedParamKey == label ? PluginPalette.accent : .secondary)
                    .frame(width: 24, height: 24)
                    .background(PluginPalette.hover, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .buttonStyle(.plain)
            .help("复制 \(label)")
        }
    }

    private func toneColor(_ tone: String) -> Color {
        switch tone {
        case "green": .green
        case "blue": PluginPalette.accent
        case "orange": .orange
        case "red": .red
        default: .secondary
        }
    }
}

/// Matches the host `SettingsSegmentedPicker` + `FeatureSelectionStyle` appearance:
/// muted outer track with subtle border, no white background/border on unselected items,
/// accent-tinted pill on the selected item.
struct RemoteSegmentedControl<Value: Hashable>: View {
    @Binding var selection: Value
    let options: [PluginPickerOption<Value>]
    var compact: Bool = false
    @ObservedObject private var theme = PluginThemeObserver.shared

    var body: some View {
        let _ = theme.revision
        let itemRadius = PluginMetrics.controlRadius
        let trackBg = PluginPalette.hover.opacity(0.65)
        let accent = PluginPalette.accent
        let selectedFg = accent

        HStack(spacing: 3) {
            ForEach(options) { option in
                RemoteSegmentedTabButton(
                    title: option.label,
                    selected: selection == option.value,
                    compact: compact,
                    radius: itemRadius,
                    accent: accent,
                    selectedForeground: selectedFg
                ) {
                    selection = option.value
                }
            }
        }
        .padding(3)
        .background(trackBg, in: RoundedRectangle(cornerRadius: itemRadius + 3, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: itemRadius + 3, style: .continuous)
                .strokeBorder(PluginPalette.border, lineWidth: 1)
        )
        .fixedSize(horizontal: true, vertical: true)
    }
}

private struct RemoteSegmentedTabButton: View {
    let title: String
    let selected: Bool
    let compact: Bool
    let radius: CGFloat
    let accent: Color
    let selectedForeground: Color
    let action: () -> Void
    @State private var hovered = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: compact ? 11.5 : 12, weight: selected ? .semibold : .medium))
                .lineLimit(1)
                .padding(.horizontal, compact ? 8 : 11)
                .frame(minHeight: compact ? 26 : 30)
                .foregroundStyle(selected ? selectedForeground : PluginPalette.ink)
                .background(
                    selected ? accent.opacity(0.14) : (hovered && enabled ? PluginPalette.hover : .clear),
                    in: RoundedRectangle(cornerRadius: radius, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .strokeBorder(selected ? accent.opacity(0.28) : .clear, lineWidth: 1)
                )
                .contentShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        }
        .buttonStyle(.plain)
        .opacity(enabled ? 1 : 0.45)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: hovered)
        .onHover { hovered = $0 }
    }
}

private struct RemoteHistoryAnalyticsCard: View {
    enum Breakdown: String, CaseIterable {
        case device
        case mode
    }

    enum Metric: String, CaseIterable {
        case duration
        case count
    }

    enum RangeDays: Int, CaseIterable {
        case week = 7
        case month = 30
    }

    struct DayBucket {
        let date: Date
        let shortLabel: String
        let fullLabel: String
    }

    struct Series: Identifiable {
        let id: String
        let title: String
        let color: Color
        let isTotal: Bool
        let dailySessions: [Int]
        let dailySeconds: [Int]

        var totalSessions: Int { dailySessions.reduce(0, +) }
        var totalSeconds: Int { dailySeconds.reduce(0, +) }

        func values(for metric: Metric) -> [Double] {
            metric == .duration
                ? dailySeconds.map { Double($0) / 60.0 }
                : dailySessions.map { Double($0) }
        }
    }

    private static let seriesPalette: [Color] = [
        Color(red: 0.16, green: 0.67, blue: 0.46), // 翡翠绿
        Color(red: 0.92, green: 0.52, blue: 0.16), // 琥珀橙
        Color(red: 0.58, green: 0.38, blue: 0.90), // 紫罗兰
        Color(red: 0.88, green: 0.32, blue: 0.50), // 玫红
    ]
    private static let othersColor = Color(red: 0.50, green: 0.56, blue: 0.64)

    let items: [RemoteHistoryItemDTO]
    @State private var breakdown: Breakdown = .device
    @State private var metric: Metric = .duration
    @State private var rangeDays: RangeDays = .week
    @State private var hiddenSeriesIDs: Set<String> = []
    @State private var hoveredIndex: Int?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private func deviceKey(for item: RemoteHistoryItemDTO) -> String {
        item.disambiguator.map { "\(item.name)#\($0)" } ?? item.name
    }

    private func deviceTitle(for item: RemoteHistoryItemDTO) -> String {
        item.disambiguator.map { "\(item.name) (\($0))" } ?? item.name
    }

    private var filteredItems: [RemoteHistoryItemDTO] {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        guard let start = cal.date(byAdding: .day, value: -(rangeDays.rawValue - 1), to: today) else {
            return items
        }
        return items.filter { $0.timestamp >= start }
    }

    private var dayBuckets: [DayBucket] {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        return (0..<rangeDays.rawValue).compactMap { offset in
            guard let date = cal.date(byAdding: .day, value: -(rangeDays.rawValue - 1 - offset), to: today) else {
                return nil
            }
            let isToday = cal.isDateInToday(date)
            let short = isToday ? "今天" : "\(cal.component(.month, from: date))/\(cal.component(.day, from: date))"
            let full = isToday ? "今天" : "\(cal.component(.month, from: date))月\(cal.component(.day, from: date))日"
            return DayBucket(date: date, shortLabel: short, fullLabel: full)
        }
    }

    private func buildSeries(buckets: [DayBucket], periodItems: [RemoteHistoryItemDTO]) -> [Series] {
        let cal = Calendar.current
        let dayCount = buckets.count
        let dayIndexByDate = Dictionary(uniqueKeysWithValues: buckets.enumerated().map { ($0.element.date, $0.offset) })

        var totalSessions = [Int](repeating: 0, count: dayCount)
        var totalSeconds = [Int](repeating: 0, count: dayCount)
        for item in periodItems {
            let day = cal.startOfDay(for: item.timestamp)
            guard let idx = dayIndexByDate[day] else { continue }
            totalSessions[idx] += 1
            totalSeconds[idx] += item.durationSeconds ?? 0
        }

        var result: [Series] = [
            Series(
                id: "total",
                title: "总计",
                color: PluginPalette.accent,
                isTotal: true,
                dailySessions: totalSessions,
                dailySeconds: totalSeconds
            )
        ]

        switch breakdown {
        case .device:
            // 基于全部历史（30 天）固定设备排序与颜色，避免切换 7 天/30 天时同一设备变色。
            var titleByKey: [String: String] = [:]
            var allSecondsByKey: [String: Int] = [:]
            var allSessionsByKey: [String: Int] = [:]
            for item in items {
                let key = deviceKey(for: item)
                titleByKey[key] = deviceTitle(for: item)
                allSecondsByKey[key, default: 0] += item.durationSeconds ?? 0
                allSessionsByKey[key, default: 0] += 1
            }
            let rankedKeys = titleByKey.keys.sorted { lhs, rhs in
                let ls = allSecondsByKey[lhs, default: 0]
                let rs = allSecondsByKey[rhs, default: 0]
                if ls != rs { return ls > rs }
                let lc = allSessionsByKey[lhs, default: 0]
                let rc = allSessionsByKey[rhs, default: 0]
                if lc != rc { return lc > rc }
                return (titleByKey[lhs] ?? lhs) < (titleByKey[rhs] ?? rhs)
            }
            let topKeys = Array(rankedKeys.prefix(4))
            let topKeySet = Set(topKeys)
            let hasOthers = rankedKeys.count > 4

            var sessionsByKey: [String: [Int]] = [:]
            var secondsByKey: [String: [Int]] = [:]
            for key in topKeys {
                sessionsByKey[key] = [Int](repeating: 0, count: dayCount)
                secondsByKey[key] = [Int](repeating: 0, count: dayCount)
            }
            var otherSessions = [Int](repeating: 0, count: dayCount)
            var otherSeconds = [Int](repeating: 0, count: dayCount)

            for item in periodItems {
                let day = cal.startOfDay(for: item.timestamp)
                guard let idx = dayIndexByDate[day] else { continue }
                let key = deviceKey(for: item)
                let secs = item.durationSeconds ?? 0
                if topKeySet.contains(key) {
                    sessionsByKey[key]?[idx] += 1
                    secondsByKey[key]?[idx] += secs
                } else if hasOthers {
                    otherSessions[idx] += 1
                    otherSeconds[idx] += secs
                }
            }

            for (offset, key) in topKeys.enumerated() {
                result.append(Series(
                    id: "device:\(key)",
                    title: titleByKey[key] ?? key,
                    color: Self.seriesPalette[offset % Self.seriesPalette.count],
                    isTotal: false,
                    dailySessions: sessionsByKey[key] ?? [Int](repeating: 0, count: dayCount),
                    dailySeconds: secondsByKey[key] ?? [Int](repeating: 0, count: dayCount)
                ))
            }
            if hasOthers && (otherSessions.contains(where: { $0 > 0 }) || rankedKeys.count > 4) {
                result.append(Series(
                    id: "device:others",
                    title: "其他设备",
                    color: Self.othersColor,
                    isTotal: false,
                    dailySessions: otherSessions,
                    dailySeconds: otherSeconds
                ))
            }

        case .mode:
            var controlSessions = [Int](repeating: 0, count: dayCount)
            var controlSeconds = [Int](repeating: 0, count: dayCount)
            var viewSessions = [Int](repeating: 0, count: dayCount)
            var viewSeconds = [Int](repeating: 0, count: dayCount)
            for item in periodItems {
                let day = cal.startOfDay(for: item.timestamp)
                guard let idx = dayIndexByDate[day] else { continue }
                let secs = item.durationSeconds ?? 0
                if item.controlled {
                    controlSessions[idx] += 1
                    controlSeconds[idx] += secs
                } else {
                    viewSessions[idx] += 1
                    viewSeconds[idx] += secs
                }
            }
            result.append(Series(
                id: "mode:control",
                title: "远程控制",
                color: Self.seriesPalette[0],
                isTotal: false,
                dailySessions: controlSessions,
                dailySeconds: controlSeconds
            ))
            result.append(Series(
                id: "mode:view",
                title: "仅观看",
                color: Self.seriesPalette[1],
                isTotal: false,
                dailySessions: viewSessions,
                dailySeconds: viewSeconds
            ))
        }

        return result
    }

    private func toggleSeries(_ id: String, allIDs: [String]) {
        if hiddenSeriesIDs.contains(id) {
            hiddenSeriesIDs.remove(id)
        } else {
            let nextHidden = hiddenSeriesIDs.union([id])
            if nextHidden.count >= allIDs.count {
                hiddenSeriesIDs.removeAll()
            } else {
                hiddenSeriesIDs = nextHidden
            }
        }
    }

    private func formatDuration(_ seconds: Int) -> String {
        if seconds <= 0 { return "0 分钟" }
        if seconds < 60 { return "不足 1 分钟" }
        if seconds < 3600 { return "\(seconds / 60) 分钟" }
        let h = seconds / 3600
        let m = (seconds % 3600) / 60
        return m > 0 ? "\(h) 小时 \(m) 分" : "\(h) 小时"
    }

    private func formatCompactValue(sessions: Int, seconds: Int) -> String {
        if metric == .count {
            return "\(sessions) 次"
        }
        if seconds <= 0 { return "0m" }
        if seconds < 60 { return "<1m" }
        if seconds < 3600 { return "\(seconds / 60)m" }
        let h = Double(seconds) / 3600.0
        return String(format: "%.1fh", h)
    }

    private func axisCeiling(for values: [Double]) -> Double {
        let peak = values.max() ?? 0
        if metric == .count {
            let maxCount = max(2, Int(ceil(peak)))
            return maxCount % 2 == 0 ? Double(maxCount) : Double(maxCount + 1)
        }
        if peak <= 0 { return 10 }
        if peak <= 5 { return 5 }
        if peak <= 10 { return 10 }
        let step = pow(10, floor(log10(peak)))
        let scaled = ceil(peak / (step / 2)) * (step / 2)
        return max(10, scaled)
    }

    private func formatAxisLabel(_ value: Double) -> String {
        if value <= 0 { return "0" }
        if metric == .count {
            return "\(Int(value.rounded()))"
        }
        if value >= 60 {
            return String(format: "%.1fh", value / 60)
        }
        return "\(Int(value.rounded()))m"
    }

    private func tickIndices(count: Int) -> [Int] {
        guard count > 1 else { return [0] }
        if count <= 7 { return Array(0..<count) }
        return [0, 7, 14, 21, count - 1].filter { $0 < count }
    }

    private func seriesCoords(for series: Series, count: Int, width: CGFloat, height: CGFloat, padY: CGFloat, maxVal: Double) -> [CGPoint] {
        let plotH = max(1, height - padY * 2)
        let denom = max(0.0001, maxVal)
        return series.values(for: metric).enumerated().map { idx, val in
            let x = count > 1 ? width * CGFloat(idx) / CGFloat(count - 1) : width / 2
            let ratio = min(1, max(0, val / denom))
            let y = padY + plotH * (1 - CGFloat(ratio))
            return CGPoint(x: x, y: y)
        }
    }

    private func closedAreaPath(for linePath: Path, points: [CGPoint], floorY: CGFloat) -> Path {
        var p = linePath
        if let last = points.last, let first = points.first {
            p.addLine(to: CGPoint(x: last.x, y: floorY))
            p.addLine(to: CGPoint(x: first.x, y: floorY))
            p.closeSubpath()
        }
        return p
    }

    @ViewBuilder
    private func headerRow() -> some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text("连接趋势")
                    .font(.system(size: 13.5, weight: .semibold))
                Text("\(breakdown == .device ? "按设备" : "按方式") · 最近 \(rangeDays.rawValue) 天")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 6)
            HStack(spacing: 6) {
                RemoteSegmentedControl(
                    selection: $breakdown,
                    options: [
                        PluginPickerOption(.device, "设备"),
                        PluginPickerOption(.mode, "方式"),
                    ],
                    compact: true
                )
                RemoteSegmentedControl(
                    selection: $metric,
                    options: [
                        PluginPickerOption(.duration, "时长"),
                        PluginPickerOption(.count, "次数"),
                    ],
                    compact: true
                )
                RemoteSegmentedControl(
                    selection: $rangeDays,
                    options: [
                        PluginPickerOption(.week, "7 天"),
                        PluginPickerOption(.month, "30 天"),
                    ],
                    compact: true
                )
            }
        }
        .onChange(of: breakdown) { _, _ in
            hiddenSeriesIDs.removeAll()
        }
    }

    @ViewBuilder
    private func legendChip(series: Series, allIDs: [String], hasVisibleBreakdown: Bool) -> some View {
        let isVisible = !hiddenSeriesIDs.contains(series.id)
        let showDashed = series.isTotal && hasVisibleBreakdown
        Button {
            if reduceMotion {
                toggleSeries(series.id, allIDs: allIDs)
            } else {
                withAnimation(.easeOut(duration: 0.16)) {
                    toggleSeries(series.id, allIDs: allIDs)
                }
            }
        } label: {
            HStack(spacing: 6) {
                if showDashed {
                    Path { p in
                        p.move(to: CGPoint(x: 0, y: 1.5))
                        p.addLine(to: CGPoint(x: 14, y: 1.5))
                    }
                    .stroke(series.color, style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [4, 3]))
                    .frame(width: 14, height: 3)
                } else {
                    RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                        .fill(series.color)
                        .frame(width: 10, height: 3)
                }
                Text(series.title)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text(formatCompactValue(sessions: series.totalSessions, seconds: series.totalSeconds))
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                isVisible ? series.color.opacity(0.10) : PluginPalette.hover.opacity(0.6),
                in: Capsule()
            )
            .overlay(
                Capsule()
                    .strokeBorder(isVisible ? series.color.opacity(0.28) : PluginPalette.border, lineWidth: 1)
            )
            .opacity(isVisible ? 1 : 0.45)
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func hoverSummaryRow(
        buckets: [DayBucket],
        visibleSeries: [Series],
        visibleTotal: Series?,
        visibleBreakdown: [Series]
    ) -> some View {
        HStack(spacing: 8) {
            if let idx = hoveredIndex, buckets.indices.contains(idx) {
                Text(buckets[idx].fullLabel)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.primary)
                let summarySeries: [Series] = {
                    var list: [Series] = []
                    if let total = visibleTotal { list.append(total) }
                    list.append(contentsOf: visibleBreakdown.filter { $0.dailySessions[idx] > 0 || $0.dailySeconds[idx] > 0 })
                    if list.isEmpty, let first = visibleSeries.first { list.append(first) }
                    return list
                }()
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(summarySeries) { series in
                            HStack(spacing: 4) {
                                Circle()
                                    .fill(series.color)
                                    .frame(width: 6, height: 6)
                                Text("\(series.title) \(formatCompactValue(sessions: series.dailySessions[idx], seconds: series.dailySeconds[idx]))")
                                    .font(.system(size: 11.5, weight: series.isTotal ? .medium : .regular))
                                    .monospacedDigit()
                                    .foregroundStyle(series.isTotal ? .primary : .secondary)
                                    .lineLimit(1)
                            }
                        }
                    }
                }
            } else {
                Text("悬停查看每日明细 · 点击图例可显隐折线")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.tertiary)
            }
            Spacer(minLength: 0)
        }
        .frame(height: 22)
    }

    @ViewBuilder
    private func chartPlot(
        buckets: [DayBucket],
        visibleSeries: [Series],
        visibleTotal: Series?,
        visibleBreakdown: [Series],
        maxVal: Double
    ) -> some View {
        GeometryReader { geo in
            let w = max(1, geo.size.width)
            let h = max(1, geo.size.height)
            let padY: CGFloat = 6
            let plotH = max(1, h - padY * 2)
            let floorY = padY + plotH
            let count = buckets.count

            ZStack(alignment: .topLeading) {
                Path { p in
                    for frac in [0.0, 0.5, 1.0] {
                        let y = padY + plotH * CGFloat(frac)
                        p.move(to: CGPoint(x: 0, y: y))
                        p.addLine(to: CGPoint(x: w, y: y))
                    }
                }
                .stroke(PluginPalette.border, style: StrokeStyle(lineWidth: 1, dash: [3, 3]))

                if let total = visibleTotal {
                    let pts = seriesCoords(for: total, count: count, width: w, height: h, padY: padY, maxVal: maxVal)
                    let linePath = monotoneCubicPath(points: pts, floorY: floorY)
                    let areaPath = closedAreaPath(for: linePath, points: pts, floorY: floorY)
                    let topAlpha: Double = visibleBreakdown.isEmpty ? 0.22 : 0.10
                    areaPath.fill(
                        LinearGradient(
                            colors: [total.color.opacity(topAlpha), total.color.opacity(0.01)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                } else if visibleBreakdown.count == 1, let single = visibleBreakdown.first {
                    let pts = seriesCoords(for: single, count: count, width: w, height: h, padY: padY, maxVal: maxVal)
                    let linePath = monotoneCubicPath(points: pts, floorY: floorY)
                    let areaPath = closedAreaPath(for: linePath, points: pts, floorY: floorY)
                    areaPath.fill(
                        LinearGradient(
                            colors: [single.color.opacity(0.16), single.color.opacity(0.01)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                }

                if let idx = hoveredIndex, count > 0, idx < count {
                    let x = count > 1 ? w * CGFloat(idx) / CGFloat(count - 1) : w / 2
                    Path { p in
                        p.move(to: CGPoint(x: x, y: padY))
                        p.addLine(to: CGPoint(x: x, y: floorY))
                    }
                    .stroke(PluginPalette.accent.opacity(0.45), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                }

                ForEach(visibleBreakdown) { series in
                    let pts = seriesCoords(for: series, count: count, width: w, height: h, padY: padY, maxVal: maxVal)
                    monotoneCubicPath(points: pts, floorY: floorY)
                        .stroke(series.color, style: StrokeStyle(lineWidth: 1.85, lineCap: .round, lineJoin: .round))
                }

                if let total = visibleTotal {
                    let pts = seriesCoords(for: total, count: count, width: w, height: h, padY: padY, maxVal: maxVal)
                    let linePath = monotoneCubicPath(points: pts, floorY: floorY)
                    if !visibleBreakdown.isEmpty {
                        linePath.stroke(total.color, style: StrokeStyle(lineWidth: 2.0, lineCap: .round, lineJoin: .round, dash: [5, 4]))
                    } else {
                        linePath.stroke(total.color, style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
                    }
                }

                if rangeDays == .week {
                    ForEach(visibleSeries) { series in
                        let pts = seriesCoords(for: series, count: count, width: w, height: h, padY: padY, maxVal: maxVal)
                        ForEach(Array(pts.enumerated()), id: \.offset) { idx, pt in
                            if hoveredIndex != idx && (series.dailySessions[idx] > 0 || series.dailySeconds[idx] > 0) {
                                Circle()
                                    .fill(PluginPalette.surface)
                                    .frame(width: 5.5, height: 5.5)
                                    .overlay(
                                        Circle().strokeBorder(series.color, lineWidth: 1.6)
                                    )
                                    .position(pt)
                            }
                        }
                    }
                }

                if let idx = hoveredIndex, buckets.indices.contains(idx) {
                    ForEach(visibleSeries) { series in
                        let pts = seriesCoords(for: series, count: count, width: w, height: h, padY: padY, maxVal: maxVal)
                        Circle()
                            .fill(series.color)
                            .frame(width: 8, height: 8)
                            .overlay(
                                Circle().strokeBorder(PluginPalette.surface, lineWidth: 1.5)
                            )
                            .position(pts[idx])
                    }
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let loc):
                    guard count > 1 else { hoveredIndex = 0; return }
                    let clampedX = min(max(0, loc.x), w)
                    let raw = clampedX / w * CGFloat(count - 1)
                    let idx = min(count - 1, max(0, Int(raw.rounded())))
                    if hoveredIndex != idx {
                        if reduceMotion {
                            hoveredIndex = idx
                        } else {
                            withAnimation(.easeOut(duration: 0.1)) { hoveredIndex = idx }
                        }
                    }
                case .ended:
                    hoveredIndex = nil
                }
            }
        }
        .frame(height: 136)
    }

    var body: some View {
        let periodItems = filteredItems
        let buckets = dayBuckets
        let allSeries = buildSeries(buckets: buckets, periodItems: periodItems)
        let allIDs = allSeries.map(\.id)
        let filteredVisible = allSeries.filter { !hiddenSeriesIDs.contains($0.id) }
        let visibleSeries = filteredVisible.isEmpty ? allSeries : filteredVisible
        let visibleTotal = visibleSeries.first(where: \.isTotal)
        let visibleBreakdown = visibleSeries.filter { !$0.isTotal }
        let allVisibleValues = visibleSeries.flatMap { $0.values(for: metric) }
        let maxVal = axisCeiling(for: allVisibleValues)

        let totalCount = periodItems.count
        let totalSeconds = periodItems.reduce(0) { $0 + ($1.durationSeconds ?? 0) }
        let controlCount = periodItems.filter(\.controlled).count
        let controlRatioText = totalCount > 0 ? "\(Int((Double(controlCount) / Double(totalCount) * 100).rounded()))%" : "0%"
        let activeDeviceCount = Set(periodItems.map(deviceKey(for:))).count

        PluginSettingsCard {
            VStack(alignment: .leading, spacing: 14) {
                headerRow()

                HStack(spacing: 0) {
                    kpiCell(
                        title: "连接次数",
                        value: "\(totalCount) 次",
                        detail: activeDeviceCount > 0 ? "\(activeDeviceCount) 台设备" : nil
                    )
                    Divider().frame(height: 28)
                    kpiCell(title: "累计时长", value: formatDuration(totalSeconds), detail: nil)
                    Divider().frame(height: 28)
                    kpiCell(title: "桌面控制", value: "\(controlCount) 次", detail: "占比 \(controlRatioText)")
                }
                .padding(.vertical, 8)
                .background(PluginPalette.hover.opacity(0.45), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                RemoteLegendFlowLayout(spacing: 6, lineSpacing: 6) {
                    ForEach(allSeries) { series in
                        legendChip(series: series, allIDs: allIDs, hasVisibleBreakdown: !visibleBreakdown.isEmpty)
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    hoverSummaryRow(
                        buckets: buckets,
                        visibleSeries: visibleSeries,
                        visibleTotal: visibleTotal,
                        visibleBreakdown: visibleBreakdown
                    )

                    HStack(alignment: .top, spacing: 8) {
                        VStack {
                            Text(formatAxisLabel(maxVal))
                            Spacer()
                            Text(formatAxisLabel(maxVal / 2))
                            Spacer()
                            Text("0")
                        }
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.tertiary)
                        .frame(width: 30, height: 136, alignment: .trailing)

                        chartPlot(
                            buckets: buckets,
                            visibleSeries: visibleSeries,
                            visibleTotal: visibleTotal,
                            visibleBreakdown: visibleBreakdown,
                            maxVal: maxVal
                        )
                    }

                    HStack {
                        let ticks = tickIndices(count: buckets.count)
                        ForEach(Array(ticks.enumerated()), id: \.element) { pos, idx in
                            if pos > 0 { Spacer() }
                            Text(buckets[idx].shortLabel)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(hoveredIndex == idx ? PluginPalette.accent : .secondary)
                        }
                    }
                    .padding(.leading, 38)
                }
            }
            .padding(16)
        }
    }

    private func kpiCell(title: String, value: String, detail: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(value)
                    .font(.system(size: 15, weight: .semibold))
                    .monospacedDigit()
                if let detail {
                    Text(detail)
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
    }

    /// Monotone cubic Hermite spline (Fritsch-Carlson) clamped to floorY so the curve never dips below 0.
    private func monotoneCubicPath(points: [CGPoint], floorY: CGFloat) -> Path {
        var path = Path()
        guard let first = points.first else { return path }
        path.move(to: first)
        guard points.count > 1 else { return path }
        if points.count == 2 {
            path.addLine(to: points[1])
            return path
        }
        let n = points.count
        var dx = [CGFloat](repeating: 0, count: n - 1)
        var m = [CGFloat](repeating: 0, count: n - 1)
        for i in 0..<(n - 1) {
            dx[i] = max(0.0001, points[i + 1].x - points[i].x)
            m[i] = (points[i + 1].y - points[i].y) / dx[i]
        }
        var tangents = [CGFloat](repeating: 0, count: n)
        tangents[0] = m[0]
        tangents[n - 1] = m[n - 2]
        for i in 1..<(n - 1) {
            if m[i - 1] * m[i] <= 0 {
                tangents[i] = 0
            } else {
                tangents[i] = (m[i - 1] + m[i]) / 2
            }
        }
        for i in 0..<(n - 1) {
            if abs(m[i]) < 0.0001 {
                tangents[i] = 0
                tangents[i + 1] = 0
            } else {
                let a = tangents[i] / m[i]
                let b = tangents[i + 1] / m[i]
                let s = a * a + b * b
                if s > 9 {
                    let t = 3 / sqrt(s)
                    tangents[i] = t * a * m[i]
                    tangents[i + 1] = t * b * m[i]
                }
            }
        }
        for i in 0..<(n - 1) {
            let p0 = points[i]
            let p1 = points[i + 1]
            let h = dx[i]
            let c1 = CGPoint(x: p0.x + h / 3, y: min(floorY, p0.y + tangents[i] * h / 3))
            let c2 = CGPoint(x: p1.x - h / 3, y: min(floorY, p1.y - tangents[i + 1] * h / 3))
            path.addCurve(to: p1, control1: c1, control2: c2)
        }
        return path
    }
}

private struct RemoteLegendFlowLayout: Layout {
    var spacing: CGFloat = 6
    var lineSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var usedWidth: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > maxWidth {
                usedWidth = max(usedWidth, x - spacing)
                x = 0
                y += rowHeight + lineSpacing
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        usedWidth = max(usedWidth, max(0, x - spacing))
        return CGSize(width: proposal.width ?? usedWidth, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + lineSpacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}
