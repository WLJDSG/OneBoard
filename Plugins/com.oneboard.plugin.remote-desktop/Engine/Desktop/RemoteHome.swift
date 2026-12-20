import AppKit
import IOKit
import SwiftUI

@MainActor
struct RemoteHome: View {
    @ObservedObject var session: RemoteSession
    @State private var path: [Page] = []
    @State private var titleInset: CGFloat = 0
    @State private var notice = ""
    @State private var confirmStop = false
    @State private var deferredMac: SavedRemote?
    @State private var restoreStandby = false
    @State private var showingNearby = false

    enum Page: Hashable {
        case home, add, preferences, trusted, history, advanced, service, access(String), away, check(String?)
        var title: String {
            switch self {
            case .home: "远程桌面"
            case .add: "添加设备"
            case .preferences: "设置"
            case .trusted: "可信设备"
            case .history: "连接记录"
            case .advanced: "高级设置"
            case .service: "Cloudflare 邀请"
            case .access: "设备权限"
            case .away: "外出模式"
            case .check: "出门前自检"
            }
        }
    }

    private var page: Page { path.last ?? .home }
    private var pending: RemoteLink? {
        guard session.hosting else { return nil }
        return session.links.first { link in
            guard link.uuid != nil, !link.approved else { return false }
            guard link.cloudID != nil else { return true }
            guard link.verified, let device = session.known(link) else { return false }
            return device.access == nil
        }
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
                panel
            }
        }
        .onAppear { if !session.hosting { session.ensureQuickBrowser() } }
        .onChange(of: pending?.id) { _, id in
            if id != nil {
                notice = ""
                path.removeAll()
                NSApp.windows.first(where: { $0.canBecomeMain })?.makeKeyAndOrderFront(nil)
            }
        }
        .onChange(of: session.connected) { _, connected in
            if connected {
                if !session.hosting || page == .add { path.removeAll() }
                notice = ""
            }
            else { resumeViewerRoleIfNeeded() }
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

    private var panel: some View {
        VStack(spacing: 0) {
            titlebar
            if session.connected && session.hosting { liveBar }
            if let pending {
                // Authorization must never inherit the invitation's transient loading height.
                RemoteApproval(session: session, link: pending)
                    .frame(width: 524, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, session.connected ? 14 : 4)
                    .padding(.bottom, 22)
            } else {
                RemotePageScroll {
                    VStack(alignment: .leading, spacing: 16) {
                        if session.connecting && !session.hosting {
                            connectionProgress
                        } else {
                            if page == .home {
                                ForEach(activeLinks) { link in
                                    RemoteActiveConnection(session: session, link: link)
                                }
                            }
                            if !notice.isEmpty && page != .add {
                                Text(notice).font(.callout).foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .task(id: notice) {
                                        do { try await Task.sleep(for: .seconds(7)) } catch { return }
                                        notice = ""
                                    }
                            }
                            destination
                        }
                    }
                    .frame(width: 524, alignment: .leading)
                    .padding(.horizontal, 22)
                    .padding(.top, session.connected ? 14 : 4)
                    .padding(.bottom, 22)
                }
                .id(page)
            }
        }
        .frame(width: 568)
        .font(.system(size: 14))
        .tint(RemotePalette.accent)
        .background(RemotePalette.canvas.ignoresSafeArea())
        // A hidden title bar still contributes to the window's fitting size on macOS.
        // Reuse its area for the header and subtract that same inset from the panel.
        .padding(.bottom, -titleInset)
        .ignoresSafeArea(.container, edges: .top)
        .onGeometryChange(for: CGFloat.self, of: { $0.safeAreaInsets.top }) { inset in
            // The first layout can report a partial inset. Keep the largest whole-point
            // measurement so shrinking to the approval card cannot feed back into padding.
            guard inset.isFinite else { return }
            let measured = min(46, inset.rounded(.up))
            if measured > titleInset { titleInset = measured }
        }
    }

    private var titlebar: some View {
        HStack {
            if pending == nil && !session.connecting {
                if !path.isEmpty {
                    RemoteArrow(symbol: "chevron.left", title: "返回", action: back)
                        .padding(.leading, 83)
                }
                Spacer()
                if page == .home {
                    RemoteArrow(symbol: "gearshape", title: "设置") { navigate(.preferences) }
                }
            }
        }
        .padding(.trailing, 14)
        .frame(maxWidth: .infinity).frame(height: 46)
        .overlay {
            Text(pending != nil ? "连接请求" : session.connecting ? "连接 Mac" : page.title)
                .font(.system(size: 16, weight: .semibold)).allowsHitTesting(false)
        }
    }

    private var liveBar: some View {
        let connected = session.links.filter(\.connected)
        return HStack(spacing: 10) {
            Image(systemName: "rectangle.on.rectangle.fill").foregroundStyle(RemotePalette.accent)
            Button {
                path.removeAll()
            } label: {
                Text("正在共享屏幕 · " + (connected.count == 1 ? connected[0].name : "\(connected.count) 台设备"))
                    .fontWeight(.medium).lineLimit(1)
            }.buttonStyle(.plain)
            Spacer()
            if page != .home && connected.contains(where: { $0.requesting || $0.binding != nil }) {
                Button("处理请求") {
                    if session.expires != nil { session.endInvitation() }
                    path.removeAll()
                }.buttonStyle(RemotePrimaryButton())
            }
            Button("停止共享") {
                session.sharingInterrupted("共享已停止")
                path.removeAll()
            }
            .buttonStyle(.plain).fontWeight(.semibold).foregroundStyle(.red)
            .padding(.horizontal, 12).frame(height: 30)
            .background(Color.red.opacity(0.10), in: .rect(cornerRadius: 8))
        }
        .padding(.horizontal, 20).frame(height: 48)
        .background(RemotePalette.accent.opacity(0.08))
    }

    private var connectionProgress: some View {
        RemoteCard {
            HStack(spacing: 12) {
                ProgressView().controlSize(.small)
                Text(session.status.isEmpty ? "正在连接…" : session.status)
                Spacer()
                Button("取消连接") { session.stop(); resumeViewerRoleIfNeeded() }
            }.padding(18)
        }
    }

    @ViewBuilder private var destination: some View {
        switch page {
        case .home: dashboard
        case .add:
            RemoteAddDevice(session: session, nearby: $showingNearby, onInvite: invite,
                            onNearby: browseNearby)
        case .trusted:
            if trusted.isEmpty {
                empty("暂无可信设备", action: "添加设备") { navigate(.add) }
            } else { devices(trusted) }
        case .access(let id):
            if let peer = session.savedPeers.first(where: { $0.id == id }) {
                if peer.host { RemoteAccess(session: session, device: peer, onDone: back) }
                RemotePeerOptions(session: session, device: peer, onDone: back)
            } else { Text("设备已移除").foregroundStyle(.secondary) }
        case .away:
            RemoteAway(session: session, onCheck: { navigate(.check($0?.id)) },
                       onManage: manage, onAdd: { navigate(.add) }, onDone: back)
        case .check(let id):
            DepartureCheck(session: session, onManage: manage, onAdd: { navigate(.add) },
                           onAway: { navigate(.away) }, onEnable: enableAccess,
                           onAdvanced: { navigate(.advanced) }, initialPeerID: id)
        case .preferences, .advanced, .service, .history:
            RemotePreferences(session: session, page: page, enabled: access, onNavigate: navigate)
        }
    }

    private var access: Binding<Bool> {
        Binding(get: { accepting }, set: { enabled in
            if enabled { enableAccess() }
            else if session.connected || !session.links.isEmpty { confirmStop = true }
            else { disableAccess() }
        })
    }

    private func manage(_ device: SavedRemote) { navigate(.access(device.id)) }

    private func navigate(_ destination: Page) {
        guard !session.connecting, pending == nil else { return }
        notice = ""
        if let previous = path.firstIndex(of: destination) {
            path = Array(path.prefix(through: previous))
        } else { path.append(destination) }
        prepare(destination)
    }

    private func prepare(_ destination: Page) {
        switch destination {
        case .add:
            showingNearby = false
            invite()
        case .away, .access:
            if !session.hosting && canSwitch {
                session.stopBrowsing()
                session.hosting = true
            }
        case .home:
            session.browseIfIdle()
        default: break
        }
    }

    private func back() {
        if page == .add {
            if session.expires != nil { session.endInvitation() }
            session.pairingCode = ""
        }
        notice = ""
        _ = path.popLast()
        prepare(page)
    }

    private func enableAccess() {
        guard !trusted.isEmpty else { navigate(.add); return }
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

    @ViewBuilder private var dashboard: some View {
        HStack(spacing: 16) {
            RemoteDeviceArt(name: Self.modelName, size: 128).frame(width: 106, height: 84)
            VStack(alignment: .leading, spacing: 7) {
                Text(Self.modelName).font(.system(size: 20, weight: .semibold))
                HStack(spacing: 6) {
                    Circle().fill(!accepting ? Color.secondary : (session.waiting && (!session.capture.canResume ||
                        !RemoteMacSession.usable)) ? .orange : .green).frame(width: 8, height: 8)
                    Text("本机 · " + localStatus).font(.system(size: 13)).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Toggle("远程访问", isOn: access).toggleStyle(.switch).fixedSize()
                .font(.system(size: 13, weight: .medium))
        }.padding(.leading, 7).padding(.trailing, 12)
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("我的设备").font(.system(size: 15, weight: .semibold))
                Spacer()
                if canSwitch || session.mayInvite {
                    Button { navigate(.add) } label: {
                        Label("添加设备", systemImage: "plus.circle.fill")
                            .font(.system(size: 13, weight: .medium)).foregroundStyle(RemotePalette.accent)
                    }.buttonStyle(.plain).frame(height: 26)
                }
            }.padding(.horizontal, 4)
            if session.savedPeers.isEmpty {
                RemoteCard {
                    Label("尚未配对", systemImage: "display.2")
                        .foregroundStyle(.secondary).frame(maxWidth: .infinity).frame(height: 84)
                }
            } else {
                devices(session.savedPeers.filter { !$0.host } + session.savedPeers.filter(\.host))
            }
        }
        HStack(spacing: 12) {
            RemoteAwayShortcut(power: session.power) { navigate(.away) }
            let result = DepartureCheck.summary(session)
            RemoteShortcut(symbol: result.contains("需处理") ? "exclamationmark.triangle.fill" : "checkmark.shield.fill",
                           title: "出门前自检", value: result, warning: result.contains("需处理")) {
                navigate(.check(nil))
            }
        }
        if !session.transferStatus.isEmpty { Text(session.transferStatus).font(.callout) }
    }

    private func devices(_ list: [SavedRemote]) -> some View {
        RemoteCard {
            ForEach(list) { peer in
                if peer.id != list.first?.id { Divider().padding(.leading, 81) }
                HStack(spacing: 12) {
                    Button { manage(peer) } label: {
                        HStack(spacing: 14) {
                            RemoteDeviceArt(name: peer.name, size: peer.host ? 48 : 60).frame(width: 52)
                            VStack(alignment: .leading, spacing: 4) {
                                let name = peer.displayName + (list.filter { $0.name == peer.name }.count > 1
                                    ? " · " + String(peer.id.suffix(4)) : "")
                                Text(name).font(.system(size: 15, weight: .medium)).lineLimit(1)
                                Text(deviceStatus(peer)).font(.system(size: 12)).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 2)
                            if peer.host { RemoteChevron() }
                        }.frame(height: 70).contentShape(Rectangle())
                    }.buttonStyle(.plain).help("设备权限")
                    if !peer.host {
                        Button("连接") { connect(peer) }.buttonStyle(RemotePrimaryButton())
                            .controlSize(.large).disabled(!canSwitch)
                    }
                }.padding(.leading, 15).padding(.trailing, 18)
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

    private func empty(_ title: String, action: String, perform: @escaping () -> Void) -> some View {
        RemoteCard {
            HStack {
                Text(title).foregroundStyle(.secondary)
                Spacer()
                Button(action, action: perform)
            }.padding(18)
        }
    }
}

/// A late measurement from a dismissed invitation must not resize the next page.
/// Keep the height in the view whose identity changes with the navigation route.
private struct RemotePageScroll<Content: View>: View {
    @ViewBuilder let content: Content
    @State private var height: CGFloat = 380

    var body: some View {
        let available = (NSScreen.main?.visibleFrame.height ?? 800) - 170
        ScrollView {
            content
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self, of: { ceil($0.size.height) }) { height = $0 }
        }
        .hideAppKitScrollIndicators()
        .scrollBounceBehavior(.basedOnSize)
        .frame(height: min(height, max(280, min(690, available))))
    }
}

private struct RemoteAwayShortcut: View {
    @ObservedObject var power: RemotePowerLease
    var action: () -> Void
    var body: some View {
        let value = power.awayUntil.map { "待机至 " + $0.formatted(date: .omitted, time: .shortened) }
        RemoteShortcut(symbol: "suitcase.fill", title: "外出模式", value: value ?? "限时待机", action: action)
    }
}

private struct RemoteShortcut: View {
    let symbol: String
    let title: String
    let value: String
    var warning = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            RemoteCard {
                HStack(spacing: 12) {
                    Image(systemName: symbol).font(.system(size: 21, weight: .medium))
                        .foregroundStyle(warning ? .orange : RemotePalette.accent).frame(width: 30)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(title).font(.system(size: 14, weight: .medium))
                        Text(value).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    RemoteChevron()
                }.padding(.horizontal, 17).frame(height: 72).contentShape(Rectangle())
            }
        }.buttonStyle(.plain)
    }
}
