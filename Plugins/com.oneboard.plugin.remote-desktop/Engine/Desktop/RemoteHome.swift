import AppKit
import IOKit
import SwiftUI

@MainActor
struct RemoteHome: View {
    @ObservedObject var session: RemoteSession
    @State private var selectedSection: Section = .overview
    @State private var activeSheet: ActiveSheet?
    @State private var notice = ""
    @State private var confirmStop = false
    @State private var deferredMac: SavedRemote?
    @State private var restoreStandby = false
    @State private var showingNearby = false

    enum Section: String, CaseIterable, Identifiable {
        case overview
        case awayAndCheck
        case crossNetwork
        case preferences
        case history

        var id: String { rawValue }

        var title: String {
            switch self {
            case .overview: "设备概览"
            case .awayAndCheck: "外出与自检"
            case .crossNetwork: "跨网服务"
            case .preferences: "安全与偏好"
            case .history: "连接记录"
            }
        }

        var subtitle: String {
            switch self {
            case .overview: "管理本机远程状态与已配对设备"
            case .awayAndCheck: "配置限时防休眠待机并验证出门前连接就绪状态"
            case .crossNetwork: "已内置自动跨网直连，高级用户可按需自定义"
            case .preferences: "管理黑屏遮罩、自动锁屏与启动恢复行为"
            case .history: "查看最近 30 天的连接、授权与断开记录"
            }
        }

        var symbol: String {
            switch self {
            case .overview: "desktopcomputer"
            case .awayAndCheck: "suitcase.fill"
            case .crossNetwork: "network"
            case .preferences: "shield.lefthalf.filled"
            case .history: "clock.arrow.circlepath"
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

    private var pending: RemoteLink? {
        guard session.hosting else { return nil }
        return session.links.first { link in
            guard link.uuid != nil, !link.approved else { return false }
            guard link.cloudID != nil else { return true }
            guard link.verified, let device = session.known(link) else { return false }
            return device.access == nil
        }
    }

    private var pendingApprovalBinding: Binding<RemoteLink?> {
        Binding(
            get: { pending },
            set: { _ in }
        )
    }

    private var activeLinks: [RemoteLink] {
        guard session.hosting else { return [] }
        return session.links.filter { link in
            if !link.approved { return link.cloudID != nil && !session.isIdleMailbox(link) }
            return !link.connected || link.requesting || link.binding != nil || session.controller == link.id ||
                session.links.filter(\.connected).count > 1 ||
                (link.pairing.choice == .trust && link.pairing.result != .desktop && link.pairing.result != .document && link.pairing.result != .view)
        }
    }

    private var accepting: Bool {
        session.hosting && (session.waiting || session.expires != nil || !session.links.isEmpty)
    }

    private var canSwitch: Bool {
        session.accessWork == nil && !session.connecting && !session.connected && session.links.allSatisfy { session.isIdleMailbox($0) }
    }

    private var trusted: [SavedRemote] { session.savedPeers.filter { $0.host && $0.access?.live == true } }

    var body: some View {
        Group {
            if session.connected && !session.hosting {
                NativeDesktop(session: session).frame(minWidth: 750, idealWidth: 1060, minHeight: 480, idealHeight: 690)
            } else {
                splitShell
            }
        }
        .sheet(item: pendingApprovalBinding) { link in
            RemoteSheetChrome(title: "连接请求", subtitle: "核对设备身份后决定是否允许控制桌面", width: 540, showClose: false) {
                RemoteApproval(session: session, link: link)
            }
            .frame(minHeight: 280, maxHeight: 520)
            .interactiveDismissDisabled(true)
        }
        .onAppear {
            if !session.hosting { session.ensureQuickBrowser() }
        }
        .onChange(of: pending?.id) { _, id in
            if id != nil {
                notice = ""
                activeSheet = nil
                NSApp.windows.first(where: { $0.canBecomeMain })?.makeKeyAndOrderFront(nil)
            }
        }
        .onChange(of: selectedSection) { _, section in
            notice = ""
            prepare(section)
        }
        .onChange(of: session.connected) { _, connected in
            if connected {
                if !session.hosting || activeSheet == .add { activeSheet = nil }
                notice = ""
            } else {
                resumeViewerRoleIfNeeded()
            }
        }
        .onChange(of: session.connecting) { _, connecting in
            if !connecting && !session.connected { resumeViewerRoleIfNeeded() }
        }
        .onChange(of: session.status) { _, status in
            guard !status.isEmpty, session.expires == nil, !session.connecting, pending == nil,
                  status != "邀请已到期", status != "邀请已关闭" else { notice = ""; return }
            if status.hasPrefix("共享中，") || status == "有设备申请观看" { return }
            notice = status
        }
        .alert("关闭远程访问？", isPresented: $confirmStop) {
            Button("取消", role: .cancel) {}
            Button("停止共享和待命", role: .destructive) { disableAccess() }
        }
        .alert("连接期间将暂停待命", isPresented: Binding(
            get: { deferredMac != nil }, set: { if !$0 { deferredMac = nil } }
        )) {
            Button("取消", role: .cancel) {}
            Button("继续连接") {
                if let peer = deferredMac, canSwitch, session.power.awayUntil == nil, !session.power.active {
                    restoreStandby = session.waiting
                    session.pauseStandby()
                    connect(peer)
                }
            }
        }
    }

    private var splitShell: some View {
        HStack(spacing: 0) {
            sidebar
            detailPane
        }
        .frame(minWidth: 720, idealWidth: 780, minHeight: 500, idealHeight: 560)
        .font(.system(size: 14))
        .tint(RemotePalette.accent)
        .background(RemotePalette.canvas.ignoresSafeArea())
        .ignoresSafeArea(.container, edges: .top)
        .sheet(item: $activeSheet, onDismiss: handleSheetDismiss) { sheet in
            switch sheet {
            case .add:
                RemoteSheetChrome(title: "添加设备", subtitle: "扫码、输入六位配对码或连接附近 Mac", closeTitle: "完成", width: 540, onClose: { activeSheet = nil }) {
                    RemoteAddDevice(session: session, nearby: $showingNearby, onInvite: invite, onNearby: browseNearby)
                }
                .frame(minHeight: 330, maxHeight: 460)
            case .access(let id):
                RemoteSheetChrome(title: "设备权限", subtitle: "管理信任状态、有效期与文件接收", closeTitle: "关闭", width: 540, onClose: { activeSheet = nil }) {
                    VStack(alignment: .leading, spacing: 16) {
                        if let peer = session.savedPeers.first(where: { $0.id == id }) {
                            if peer.host {
                                RemoteAccess(session: session, device: peer, onDone: { activeSheet = nil })
                            }
                            RemotePeerOptions(session: session, device: peer, onDone: { activeSheet = nil })
                        } else {
                            Text("设备已移除").foregroundStyle(.secondary)
                        }
                    }
                }
                .frame(minHeight: 280, maxHeight: 540)
            }
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Leave the top 38pt empty exclusively for macOS window traffic lights.
            Spacer().frame(height: 38)

            HStack(spacing: 10) {
                RemoteIcon("display.2")
                VStack(alignment: .leading, spacing: 2) {
                    Text("远程桌面")
                        .font(.system(size: 14, weight: .semibold))
                        .lineLimit(1)
                    HStack(spacing: 5) {
                        Circle()
                            .fill(statusDotColor)
                            .frame(width: 7, height: 7)
                        Text(localStatus)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 16)

            VStack(spacing: 4) {
                ForEach(Section.allCases) { section in
                    RemoteSidebarItem(
                        symbol: section.symbol,
                        title: section.title,
                        selected: selectedSection == section,
                        badgeText: sidebarBadge(for: section),
                        dotColor: sidebarDot(for: section)
                    ) {
                        selectedSection = section
                    }
                }
            }
            .padding(.horizontal, 8)

            Spacer(minLength: 12)

            Text("可信设备 \(trusted.count) 台")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .padding(.horizontal, 14)
                .padding(.bottom, 12)
        }
        .frame(width: 204)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(RemotePalette.sidebarSurface, in: .rect(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(RemotePalette.stroke).allowsHitTesting(false))
        .padding(.leading, 10)
        .padding(.vertical, 10)
    }

    private var detailPane: some View {
        VStack(alignment: .leading, spacing: 0) {
            if session.connected && session.hosting {
                liveBar
                    .padding(.horizontal, 24)
                    .padding(.top, 14)
            }
            if selectedSection == .overview {
                RemotePageHeader(symbol: selectedSection.symbol, title: selectedSection.title, subtitle: selectedSection.subtitle) {
                    Button { openAddSheet() } label: {
                        Label("添加设备", systemImage: "plus")
                    }
                    .buttonStyle(RemotePrimaryButton())
                    .disabled(!(canSwitch || session.mayInvite))
                }
            } else {
                RemotePageHeader(symbol: selectedSection.symbol, title: selectedSection.title, subtitle: selectedSection.subtitle)
            }
            Divider()
                .opacity(0.6)
                .padding(.horizontal, 24)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if session.connecting && !session.hosting {
                        connectionProgress
                    }
                    if !notice.isEmpty && activeSheet != .add {
                        Text(notice)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .task(id: notice) {
                                do { try await Task.sleep(for: .seconds(7)) } catch { return }
                                notice = ""
                            }
                    }
                    sectionContent
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 24)
                .padding(.vertical, 18)
            }
            .hideAppKitScrollIndicators()
            .id(selectedSection)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    @ViewBuilder private var sectionContent: some View {
        switch selectedSection {
        case .overview:
            overviewContent
        case .awayAndCheck:
            RemoteAway(
                session: session,
                showsPreflightLink: false,
                onCheck: { _ in },
                onManage: openAccessSheet,
                onAdd: openAddSheet
            )
            Divider().padding(.vertical, 2)
            VStack(alignment: .leading, spacing: 8) {
                RemoteSectionHeader("出门前自检")
                DepartureCheck(
                    session: session,
                    onManage: openAccessSheet,
                    onAdd: openAddSheet,
                    onAway: nil,
                    onEnable: enableAccess,
                    onAdvanced: { selectedSection = .crossNetwork }
                )
            }
        case .crossNetwork:
            RemoteCrossNetworkView(session: session)
        case .preferences:
            RemoteSecurityPreferencesView(session: session, enabled: access)
        case .history:
            RemoteHistoryView(session: session)
        }
    }

    @ViewBuilder private var overviewContent: some View {
        ForEach(activeLinks) { link in
            RemoteActiveConnection(session: session, link: link)
        }
        RemoteCard {
            HStack(spacing: 16) {
                RemoteDeviceArt(name: Self.modelName, size: 112)
                    .frame(width: 96, height: 74)
                VStack(alignment: .leading, spacing: 6) {
                    Text(Self.modelName)
                        .font(.system(size: 18, weight: .semibold))
                    HStack(spacing: 6) {
                        Circle()
                            .fill(statusDotColor)
                            .frame(width: 8, height: 8)
                        Text("本机 · " + localStatus)
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Toggle("远程访问", isOn: access)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .fixedSize()
                    .font(.system(size: 13, weight: .medium))
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
        }
        VStack(alignment: .leading, spacing: 8) {
            RemoteSectionHeader("我的设备")
            if session.savedPeers.isEmpty {
                RemoteCard {
                    HStack {
                        Label("尚未配对", systemImage: "display.2")
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("添加设备", action: openAddSheet)
                            .buttonStyle(RemotePrimaryButton())
                            .disabled(!(canSwitch || session.mayInvite))
                    }
                    .padding(18)
                    .frame(minHeight: 74)
                }
            } else {
                devices(session.savedPeers.filter { !$0.host } + session.savedPeers.filter(\.host))
            }
        }
        if !session.transferStatus.isEmpty {
            Text(session.transferStatus)
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }

    private var liveBar: some View {
        let connected = session.links.filter(\.connected)
        return HStack(spacing: 10) {
            Image(systemName: "rectangle.on.rectangle.fill")
                .foregroundStyle(RemotePalette.accent)
            Button {
                selectedSection = .overview
            } label: {
                Text("正在共享屏幕 · " + (connected.count == 1 ? connected[0].name : "\(connected.count) 台设备"))
                    .fontWeight(.medium)
                    .lineLimit(1)
            }
            .buttonStyle(.plain)
            Spacer()
            if selectedSection != .overview && connected.contains(where: { $0.requesting || $0.binding != nil }) {
                Button("处理请求") {
                    if session.expires != nil { session.endInvitation() }
                    selectedSection = .overview
                }
                .buttonStyle(RemotePrimaryButton())
            }
            Button("停止共享") {
                session.sharingInterrupted("共享已停止")
                selectedSection = .overview
            }
            .buttonStyle(.plain)
            .fontWeight(.semibold)
            .foregroundStyle(.red)
            .padding(.horizontal, 12)
            .frame(height: 28)
            .background(Color.red.opacity(0.10), in: .rect(cornerRadius: 8))
        }
        .padding(.horizontal, 14)
        .frame(height: 44)
        .background(RemotePalette.accent.opacity(0.08), in: .rect(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(RemotePalette.accent.opacity(0.18)).allowsHitTesting(false))
    }

    private var connectionProgress: some View {
        RemoteCard {
            HStack(spacing: 12) {
                ProgressView().controlSize(.small)
                Text(session.status.isEmpty ? "正在连接…" : session.status)
                Spacer()
                Button("取消连接") { session.stop(); resumeViewerRoleIfNeeded() }
                    .buttonStyle(RemoteSecondaryButton())
            }
            .padding(18)
        }
    }

    private var statusDotColor: Color {
        if !accepting { return .secondary }
        if session.waiting && (!session.capture.canResume || !RemoteMacSession.usable) { return .orange }
        return .green
    }

    private func sidebarBadge(for section: Section) -> String? {
        guard section == .overview, !session.savedPeers.isEmpty else { return nil }
        return "\(session.savedPeers.count)"
    }

    private func sidebarDot(for section: Section) -> Color? {
        guard section == .awayAndCheck else { return nil }
        if session.power.awayUntil != nil { return .green }
        if DepartureCheck.summary(session).contains("需处理") { return .orange }
        return nil
    }

    private var access: Binding<Bool> {
        Binding(get: { accepting }, set: { enabled in
            if enabled { enableAccess() }
            else if session.connected || !session.links.isEmpty { confirmStop = true }
            else { disableAccess() }
        })
    }

    private func openAddSheet() {
        guard !session.connecting, pending == nil, (canSwitch || session.mayInvite) else { return }
        notice = ""
        showingNearby = false
        activeSheet = .add
        invite()
    }

    private func openAccessSheet(_ device: SavedRemote) {
        guard !session.connecting, pending == nil else { return }
        notice = ""
        if !session.hosting && canSwitch {
            session.stopBrowsing()
            session.hosting = true
        }
        activeSheet = .access(device.id)
    }

    private func handleSheetDismiss() {
        if session.expires != nil { session.endInvitation() }
        session.pairingCode = ""
        session.browseIfIdle()
    }

    private func prepare(_ section: Section) {
        switch section {
        case .awayAndCheck:
            if !session.hosting && canSwitch {
                session.stopBrowsing()
                session.hosting = true
            }
        case .overview:
            session.browseIfIdle()
        default:
            break
        }
    }

    private func enableAccess() {
        guard !trusted.isEmpty else { openAddSheet(); return }
        guard canSwitch else { return }
        session.stopBrowsing()
        session.hosting = true
        session.resumeStandby()
    }

    private func disableAccess() {
        restoreStandby = false
        session.pauseStandby(userInitiated: true)
        session.stop()
        session.browse()
        notice = ""
    }

    private func invite() {
        guard !session.connecting else { return }
        session.stopBrowsing()
        session.hosting = true
        session.pairingCode = ""
        session.invite()
    }

    private func browseNearby() {
        if session.expires != nil { session.endInvitation() }
        guard canSwitch, !accepting else { return }
        session.hosting = false
        session.ensureQuickBrowser()
    }

    private func connect(_ peer: SavedRemote) {
        guard !peer.host, canSwitch,
              session.savedPeers.contains(where: { $0.id == peer.id && !$0.host }) else { return }
        if session.power.awayUntil != nil || session.power.active {
            notice = "请先结束外出待机或防睡眠，再连接其他 Mac。"
            return
        }
        if session.waiting { deferredMac = peer; return }
        session.hosting = false
        session.connectCloud(peer)
    }

    private func resumeViewerRoleIfNeeded() {
        guard !session.connected, !session.connecting, session.links.isEmpty else { return }
        if restoreStandby {
            restoreStandby = false
            if !trusted.isEmpty { enableAccess() }
        } else if !session.hosting { session.ensureQuickBrowser() }
    }

    private static let modelName: String = {
        // Use the product family, never the user's computer name or serial number.
        let product = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/product")
        guard product != 0 else { return "Mac" }
        defer { IOObjectRelease(product) }
        guard let data = IORegistryEntryCreateCFProperty(product, "product-name" as CFString, nil, 0)?
            .takeRetainedValue() as? Data, let name = String(data: data, encoding: .utf8) else { return "Mac" }
        return ["MacBook Air", "MacBook Pro", "MacBook", "Mac mini", "iMac", "Mac Studio", "Mac Pro"]
            .first(where: { name.hasPrefix($0) }) ?? "Mac"
    }()

    private var localStatus: String {
        if session.connected { return "共享中" }
        if session.expires != nil { return "可配对" }
        if session.waiting {
            if !session.capture.canResume { return "需录屏权限" }
            if !RemoteMacSession.usable { return "暂不可用" }
            return "已待命"
        }
        if !session.links.isEmpty { return "等待连接" }
        return "已关闭"
    }

    private func devices(_ list: [SavedRemote]) -> some View {
        RemoteCard {
            ForEach(list) { peer in
                if peer.id != list.first?.id { Divider().padding(.leading, 81) }
                let displayName = peer.displayName + (list.filter { $0.name == peer.name }.count > 1
                    ? " · " + String(peer.id.suffix(4)) : "")
                RemoteDeviceRow(peer: peer,
                                displayName: displayName,
                                statusText: deviceStatus(peer),
                                canConnect: canSwitch,
                                onManage: { openAccessSheet(peer) },
                                onConnect: { connect(peer) })
            }
        }
    }

    private func deviceStatus(_ peer: SavedRemote) -> String {
        if session.links.contains(where: { ($0.cloudID == peer.id || $0.pairing.matches(peer)) && $0.connected }) {
            return "已连接"
        }
        if !peer.host { return session.nearby.contains { $0.name == peer.serviceName } ? "同一网络" : "已配对" }
        guard let access = peer.access else { return "每次确认" }
        guard access.live else { return "授权已到期" }
        return access.mode == .timed ? "限时授权" : "已信任"
    }
}

private struct RemoteDeviceRow: View {
    let peer: SavedRemote
    let displayName: String
    let statusText: String
    let canConnect: Bool
    let onManage: () -> Void
    let onConnect: () -> Void
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 12) {
            Button(action: onManage) {
                HStack(spacing: 14) {
                    RemoteDeviceArt(name: peer.name, size: peer.host ? 48 : 60).frame(width: 52)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(displayName).font(.system(size: 14.5, weight: .medium)).lineLimit(1)
                        Text(statusText).font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 2)
                    if peer.host { RemoteChevron() }
                }
                .frame(height: 68)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("设备权限")
            if !peer.host {
                Button("连接", action: onConnect)
                    .buttonStyle(RemotePrimaryButton())
                    .disabled(!canConnect)
            }
        }
        .padding(.leading, 15)
        .padding(.trailing, 18)
        .background(hovered ? RemotePalette.secondaryFill.opacity(0.65) : .clear)
        .onHover { inside in
            if reduceMotion { hovered = inside }
            else { withAnimation(.easeOut(duration: 0.15)) { hovered = inside } }
        }
    }
}
