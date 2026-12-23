import AppKit
import SwiftUI

/// A preflight permission never counts as evidence that the screen was unlocked.
/// Keep at most one result per device, network, flow and starting condition.
enum CheckState: String, Codable {
    case granted = "已授权"
    case pending = "未验证"
    case passed = "通过"
    case limited = "受限"
    case failed = "失败"
    var color: Color {
        switch self {
        case .granted: return .blue
        case .passed: return .green
        case .pending: return .secondary
        case .limited: return .orange
        case .failed: return .red
        }
    }
}

struct ManualCheckResult: Codable, Equatable {
    let date: Date
    let state: CheckState
    let summary: String
    var details: LockObservations?
    var issued: UInt64?
    var route: String?
}

struct LockObservations: Codable, Equatable {
    var systemLockObserved = false
    var systemUnlockObserved = false
    var lockSeen = false
    var authenticated = false
    var localApproval = false
    var originalDocument = false
    var newFrame = false
    var input = false
    var remainedUnlocked = false
    var endedLocked = false
    var lossLocked = false
    var stayedLocked = false
    var unlock: CheckState {
        if !lockSeen { return .pending }
        if !authenticated { return .failed }
        if !systemLockObserved || !systemUnlockObserved || localApproval || !originalDocument || !newFrame || !input || !remainedUnlocked { return .limited }
        return .passed
    }
    var summary: String {
        if !lockSeen { return "未确认系统锁屏" }
        if !authenticated { return stayedLocked ? "认证失败，仍保持锁定" : "认证失败，锁定状态未确认" }
        if !systemLockObserved || !systemUnlockObserved { return "未观测到完整的系统锁定和解锁事件" }
        if localApproval { return "需要在 Mac 旁确认" }
        if !originalDocument { return "未回到原文稿" }
        if !newFrame { return "缺少更新的画面" }
        if !input { return "无法控制桌面" }
        if !remainedUnlocked { return "恢复后立即回锁" }
        return "本人核对原桌面、动态画面和文稿操作"
    }
}

@MainActor
struct DepartureCheck: View {
    @ObservedObject var session: RemoteSession
    var onManage: ((SavedRemote) -> Void)? = nil
    var onAdd: (() -> Void)? = nil
    var onAway: (() -> Void)? = nil
    var onEnable: (() -> Void)? = nil
    var onAdvanced: (() -> Void)? = nil
    var initialPeerID: String? = nil

    enum GrantStatus: Equatable {
        case untrusted
        case expired
        case paused
        case active
    }

    enum Issue: String, Equatable {
        case add, trust, enable, display, recording, accessibility, connection
    }

    struct Evaluation: Equatable {
        let grantStatus: GrantStatus
        let issues: [Issue]
        let powerWarning: Bool
        let localResult: ManualCheckResult?
        let remoteResult: ManualCheckResult?

        var summaryText: String {
            if !issues.isEmpty { return "需处理" }
            return localResult?.state == .passed ? "同网已就绪" : "待试连"
        }

        var overviewTitle: String {
            if issues.count == 1 && issues[0] == .enable {
                return "远程访问已关闭，开启后沿用原授权"
            }
            if !issues.isEmpty {
                return "还有 \(issues.count) 项待处理"
            }
            return localResult?.state == .passed ? "同网已就绪" : "已准备就绪，建议先试连"
        }
    }

    private enum TrialNetwork { case nearby, external }

    @State private var peerID = ""
    @State private var expanded: TrialNetwork?
    @State private var showStatusDetails = false
    @State private var showScreenSharing = false
    @State private var checked: Date?
    @State private var records: [String: ManualCheckResult] = [:]
    private static let historyKey = "oneboard.remote.preflight.v1"
    static let historyUpdatedNotification = Notification.Name("com.oneboard.remote.preflightUpdated")
    private static var latest = readHistory()

    static func shouldAutoRecordPass(verified: Bool,
                                     approved: Bool,
                                     connected: Bool,
                                     hasAutomaticGrant: Bool,
                                     hasEncodedFrame: Bool,
                                     route: String) -> Bool {
        verified && approved && connected && hasAutomaticGrant && hasEncodedFrame &&
            !route.isEmpty && route != "正在协商"
    }

    static func recordAutomaticPass(peerID: String, issued: UInt64, external: Bool, route: String) {
        guard Bundle.main.bundleIdentifier != nil,
              !peerID.isEmpty, !route.isEmpty, route != "正在协商" else { return }
        let key = peerID + (external ? ".external" : ".nearby") + ".connection"
        var updated = latest
        updated[key] = ManualCheckResult(date: Date(), state: .passed,
                                         summary: route + " · 已自动验证",
                                         details: nil, issued: issued, route: route)
        let kept = updated.filter { recent($0.value.date) }
            .sorted { $0.value.date > $1.value.date }
            .prefix(128)
        latest = Dictionary(uniqueKeysWithValues: kept.map { ($0.key, $0.value) })
        if let data = try? JSONEncoder().encode(latest) {
            UserDefaults.standard.set(data, forKey: historyKey)
        }
        NotificationCenter.default.post(name: historyUpdatedNotification, object: nil)
    }

    private var devices: [SavedRemote] { session.savedPeers.filter(\.host) }
    private var peer: SavedRemote? { devices.first { $0.id == peerID } }
    private var wide: Bool { RemoteSession.hasCrossNetworkSignaling || peer?.worker != nil }
    private var wideAllowed: Bool { wide && RemoteSession.allowsCrossNetwork(peer?.access) }

    private func liveLink(external: Bool) -> RemoteLink? {
        guard let access = peer?.access, access.live, session.hosting, session.waiting,
              !external || RemoteSession.allowsCrossNetwork(access) else { return nil }
        return session.links.first {
            $0.cloudID == peerID && $0.verified && $0.approved && $0.connected &&
            $0.automatic == access && $0.wan == external && $0.route != "正在协商" && !$0.route.isEmpty
        }
    }

    private static func preferred(_ session: RemoteSession) -> SavedRemote? {
        let devices = session.savedPeers.filter(\.host)
        return devices.first { $0.id == session.powerOwner && $0.access?.live == true }
            ?? devices.first { $0.access?.awayDeadline != nil }
            ?? devices.first { $0.access?.live == true } ?? devices.first
    }

    static func grantStatus(peer: SavedRemote?, waiting: Bool) -> GrantStatus {
        guard let access = peer?.access else { return .untrusted }
        guard access.live else { return .expired }
        return waiting ? .active : .paused
    }

    // Network evidence belongs to one grant on one device. Neither QR approval
    // nor a permissions refresh proves a previously saved device can reconnect.
    static func connection(_ records: [String: ManualCheckResult], peer: SavedRemote?,
                           external: Bool, now: Date = Date()) -> ManualCheckResult? {
        guard let peer, let access = peer.access, access.live, !external || RemoteSession.allowsCrossNetwork(access),
              let result = records[peer.id + (external ? ".external" : ".nearby") + ".connection"],
              result.issued == access.issued, recent(result.date, now: now) else { return nil }
        return result
    }

    static func evaluate(peer: SavedRemote?,
                         waiting: Bool,
                         recording: Bool,
                         accessibility: Bool,
                         displayAvailable: Bool,
                         powerActive: Bool,
                         pluggedIn: Bool,
                         records: [String: ManualCheckResult],
                         now: Date = Date()) -> Evaluation {
        let grant = grantStatus(peer: peer, waiting: waiting)
        let local = connection(records, peer: peer, external: false, now: now)
        let remote = connection(records, peer: peer, external: true, now: now)
        var problems: [Issue] = []
        if let peer {
            switch grant {
            case .untrusted, .expired:
                problems.append(.trust)
            case .paused:
                problems.append(.enable)
            case .active:
                if !displayAvailable { problems.append(.display) }
                if (peer.access?.grants ?? 0) & 2 != 0 && !accessibility { problems.append(.accessibility) }
            }
        } else {
            problems.append(.add)
        }
        if !recording { problems.append(.recording) }
        if local?.state == .failed { problems.append(.connection) }
        let powerWarning = !powerActive || !pluggedIn
        return Evaluation(grantStatus: grant,
                          issues: problems,
                          powerWarning: powerWarning,
                          localResult: local,
                          remoteResult: remote)
    }

    static func summary(_ session: RemoteSession) -> String {
        summary(session, device: nil)
    }

    static func summary(_ session: RemoteSession, device: SavedRemote?) -> String {
        let current = device.map { selected in
            session.savedPeers.first { $0.host && $0.id == selected.id }
        } ?? preferred(session)
        let displayOK = current?.access.map { RemoteMacSession.display(for: $0.display) != nil } ?? false
        let eval = evaluate(peer: current,
                            waiting: session.waiting,
                            recording: CGPreflightScreenCaptureAccess(),
                            accessibility: RemoteMacInput.hasAccess,
                            displayAvailable: displayOK,
                            powerActive: session.power.active,
                            pluggedIn: RemotePowerLease.pluggedIn,
                            records: latest)
        return eval.summaryText
    }

    private func currentEvaluation() -> Evaluation {
        let displayOK = peer?.access.map { RemoteMacSession.display(for: $0.display) != nil } ?? false
        return Self.evaluate(peer: peer,
                             waiting: session.waiting,
                             recording: CGPreflightScreenCaptureAccess(),
                             accessibility: RemoteMacInput.hasAccess,
                             displayAvailable: displayOK,
                             powerActive: session.power.active,
                             pluggedIn: RemotePowerLease.pluggedIn,
                             records: records)
    }

    var body: some View {
        let eval = currentEvaluation()
        VStack(alignment: .leading, spacing: 16) {
            overview(eval, checked: checked)
            if !eval.issues.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    RemoteSectionHeader("待处理项")
                    RemoteCard {
                        ForEach(eval.issues, id: \.rawValue) { issue in
                            if issue != eval.issues.first { Divider().padding(.leading, 18) }
                            action(for: issue, grantStatus: eval.grantStatus)
                        }
                    }
                }
            }
            if eval.powerWarning {
                powerTipRow
            }
            trialSection(local: eval.localResult, remote: eval.remoteResult)
            DisclosureGroup("查看各项状态", isExpanded: $showStatusDetails) {
                statusDetails(eval).padding(.top, 8)
            }
            .font(.system(size: 13)).foregroundStyle(.secondary)
        }
        .onAppear {
            records = Self.latest
            if let id = initialPeerID, devices.contains(where: { $0.id == id }) { peerID = id }
            refresh()
        }
        .onChange(of: peerID) { _, _ in expanded = nil }
        .onChange(of: peer?.access) { _, _ in expanded = nil }
        .onChange(of: devices.map(\.id)) { _, _ in refresh() }
        .task(id: peer?.access?.expires) {
            let now = DeviceAccess.now
            guard let access = peer?.access, access.mode == .timed, access.expires > now else { return }
            do { try await Task.sleep(for: .milliseconds(access.expires - now)) } catch { return }
            expanded = nil
            refresh()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in refresh() }
        .onReceive(NotificationCenter.default.publisher(for: .init("com.oneboard.remote.powerSourceChanged"))) { _ in refresh() }
        .onReceive(NotificationCenter.default.publisher(for: Self.historyUpdatedNotification)) { _ in
            records = Self.latest
        }
    }

    private func overview(_ eval: Evaluation, checked: Date?) -> some View {
        let count = eval.issues.count
        let passed = eval.localResult?.state == .passed
        let symbol = count > 0 ? "exclamationmark.circle.fill" : passed ? "checkmark.circle.fill" : "clock.fill"
        let color: Color = count > 0 ? .orange : passed ? .green : RemotePalette.accent
        let timestamp = count > 0 ? checked : eval.localResult?.date
        let detail = timestamp?.formatted(date: .abbreviated, time: .shortened) ?? "尚未试连"
        return RemoteCard {
            HStack(spacing: 14) {
                Image(systemName: symbol)
                    .font(.system(size: 36, weight: .medium))
                    .foregroundStyle(color)
                VStack(alignment: .leading, spacing: 5) {
                    Text(eval.overviewTitle).font(.system(size: 16, weight: .semibold))
                    HStack(spacing: 5) {
                        if devices.count > 1 {
                            Menu {
                                Picker("主控设备", selection: $peerID) {
                                    ForEach(devices) { item in
                                        Text(item.name + " · " + item.id.suffix(4)).tag(item.id)
                                    }
                                }
                            } label: { Text(peer?.name ?? "选择设备").lineLimit(1) }
                            .menuStyle(.borderlessButton)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: 140)
                        } else if let peer {
                            Text(peer.name).lineLimit(1)
                        }
                        if peer != nil { Text("·") }
                        Text(detail).fixedSize()
                    }.font(.system(size: 12.5)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Button("重新检测") { refresh() }
                    .buttonStyle(RemoteSecondaryButton())
            }.padding(.horizontal, 20).padding(.vertical, 18)
        }
    }

    private var powerTipRow: some View {
        RemoteCard {
            HStack(spacing: 12) {
                Image(systemName: "moon.zzz")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 28, height: 28)
                    .background(Color.primary.opacity(0.06), in: .rect(cornerRadius: 8))
                VStack(alignment: .leading, spacing: 3) {
                    Text("防休眠提醒（可选）").font(.system(size: 13.5, weight: .medium))
                    Text(RemotePowerLease.pluggedIn
                         ? (onAway == nil ? "Mac 闲置后可能会休眠，可在上方开启外出待机" : "Mac 闲置后可能会休眠，外出长连建议开启外出待机")
                         : "不影响当前连接；接通电源后可开启防休眠待机")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                if let onAway {
                    Button("去设置", action: onAway)
                        .buttonStyle(RemoteSecondaryButton())
                }
            }.padding(.horizontal, 18).padding(.vertical, 12)
        }
    }

    private func action(for issue: Issue, grantStatus: GrantStatus) -> some View {
        switch issue {
        case .add:
            return issueRow("还没添加设备", "先配对手机、平板或另一台 Mac", "添加设备", onAdd)
        case .trust:
            return issueRow(grantStatus == .expired ? "设备授权已过期" : "未开启免确认连接",
                            grantStatus == .expired ? "请重新设置授权有效期" : "信任后出门时无需在 Mac 上点同意",
                            "去设置", manage)
        case .enable:
            return issueRow("远程访问已关闭", "开启后将沿用这台设备原有的授权期限", "开启", onEnable)
        case .display:
            return issueRow("找不到已授权的显示器", "请唤醒屏幕或重新选择显示器", "去选择", manage)
        case .recording:
            return issueRow("缺少屏幕录制权限",
                            sharingScreen ? "请先停止共享，再授予权限" : "允许 OneBoard 捕获屏幕画面",
                            "去授权", sharingScreen ? nil : { requestRecording() })
        case .accessibility:
            return issueRow("缺少操作权限",
                            sharingScreen ? "请先停止共享，再授予权限" : "如需远程控制桌面，请开启辅助功能",
                            "去授权", sharingScreen ? nil : { requestInput() })
        case .connection:
            return issueRow("上次同网试连未成功",
                            "确认两端处于同一 Wi-Fi 且未开启局域网隔离后重试",
                            "去试连") {
                expanded = .nearby
            }
        }
    }

    private var sharingScreen: Bool { session.links.contains { $0.approved || $0.connected } }
    private var manage: (() -> Void)? {
        guard let peer, let onManage else { return nil }
        return { onManage(peer) }
    }

    private func requestInput() {
        guard !sharingScreen else { return }
        RemoteMacInput.requestAccess()
        refresh()
    }

    private func requestRecording() {
        guard !sharingScreen else { return }
        if !CGRequestScreenCaptureAccess(),
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
        refresh()
    }

    private func issueRow(_ title: String, _ hint: String, _ button: String, _ action: (() -> Void)?) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 14, weight: .medium))
                Text(hint).font(.system(size: 12)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if let action {
                Button(action: action) { Text(button).frame(minWidth: 52) }
                    .buttonStyle(RemoteSecondaryButton())
            }
        }.padding(.horizontal, 18).frame(minHeight: 62)
    }

    private func trialStatusText(_ result: ManualCheckResult?, fallback: String) -> (String, Color) {
        guard let result else { return (fallback, .secondary) }
        let stamp = result.date.formatted(date: .omitted, time: .shortened)
        switch result.state {
        case .passed: return ("已通过 · \(stamp)", .green)
        case .failed: return ("未通过 · \(stamp)", .red)
        default: return (fallback, .secondary)
        }
    }

    private func trialSection(local: ManualCheckResult?, remote: ManualCheckResult?) -> some View {
        let nearbyStatus = trialStatusText(local, fallback: "去试连")
        let wideStatus: (String, Color) = {
            if !wide { return ("未开启", .secondary) }
            if !wideAllowed { return ("未允许", .secondary) }
            return trialStatusText(remote, fallback: "用流量测试")
        }()
        return VStack(alignment: .leading, spacing: 8) {
            RemoteSectionHeader("试连与说明")
            RemoteCard {
                trialRow("wifi", "同网试连", nearbyStatus.0, valueColor: nearbyStatus.1,
                         isExpanded: expanded == .nearby) {
                    toggle(.nearby)
                }
                if expanded == .nearby {
                    Divider().padding(.leading, 18)
                    trialGuide(external: false, lastResult: local)
                }
                Divider().padding(.leading, expanded == .nearby ? 18 : 65)
                trialRow("globe", "跨网连接", wideStatus.0, valueColor: wideStatus.1,
                         isExpanded: expanded == .external) {
                    toggle(.external)
                }
                if expanded == .external {
                    Divider().padding(.leading, 18)
                    trialGuide(external: true, lastResult: remote)
                }
                Divider().padding(.leading, expanded == .external ? 18 : 65)
                HStack(spacing: 13) {
                    RemoteIcon("lock")
                    Text("锁屏与休眠").font(.system(size: 14))
                    Spacer(minLength: 8)
                    Text("锁屏后需在 Mac 上解锁")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                }.padding(.horizontal, 18).frame(minHeight: 50)
            }
        }
    }

    private func toggle(_ network: TrialNetwork) {
        expanded = expanded == network ? nil : network
    }

    private func trialRow(_ symbol: String, _ title: String, _ value: String, valueColor: Color,
                          isExpanded: Bool, action: @escaping () -> Void) -> some View {
        TrialRowButton(symbol: symbol, title: title, value: value, valueColor: valueColor,
                       isExpanded: isExpanded, action: action)
    }

    @ViewBuilder
    private func trialGuide(external: Bool, lastResult: ManualCheckResult?) -> some View {
        let link = liveLink(external: external)
        VStack(alignment: .leading, spacing: 12) {
            if let lastResult {
                let label = lastResult.date.formatted(date: .abbreviated, time: .shortened)
                HStack(spacing: 6) {
                    Text(lastResult.state == .passed ? "上次通过：" : "上次失败：")
                        .fontWeight(.medium)
                        .foregroundStyle(lastResult.state == .passed ? Color.green : Color.red)
                    Text("\(label) · \(lastResult.summary)")
                        .foregroundStyle(.secondary)
                }
                .font(.system(size: 12))
                if lastResult.state == .failed {
                    Text(external
                         ? "下一步：切换手机蜂窝网络，或检查跨网邀请服务和设备权限。"
                         : "下一步：确认两端处于同一 Wi-Fi 且未开启局域网隔离后重连。")
                        .font(.system(size: 12))
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if peer == nil {
                Text("请先添加并信任一台主控设备，再进行试连。")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                if let onAdd {
                    HStack {
                        Spacer()
                        Button("添加设备", action: onAdd).buttonStyle(RemoteSecondaryButton())
                    }
                }
            } else if external && !wide {
                Text("如需在外面用手机流量连接，请先前往「跨网服务」配置邀请服务。")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("收起") { expanded = nil }.buttonStyle(RemoteSecondaryButton())
                    Spacer()
                    if let onAdvanced {
                        Button("前往跨网服务", action: onAdvanced).buttonStyle(RemoteSecondaryButton())
                    }
                }
            } else if external && !wideAllowed {
                Text("请先在这台设备的权限中开启「允许跨网直连」。")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("收起") { expanded = nil }.buttonStyle(RemoteSecondaryButton())
                    Spacer()
                    if let manage {
                        Button("设备权限", action: manage).buttonStyle(RemoteSecondaryButton())
                    }
                }
            } else {
                Text(external
                     ? "关闭手机 Wi-Fi，用蜂窝网络免确认重连本机，确认路径与画面后会自动通过验证。"
                     : "用已配对设备在同一 Wi-Fi 下免确认重连本机，收到画面后会自动通过验证（也可在此手动确认）。")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Circle()
                        .fill(link != nil ? Color.green : Color.secondary.opacity(0.5))
                        .frame(width: 7, height: 7)
                    Text(link != nil
                         ? "已连接（媒体路径：\(link?.route ?? "")），请确认画面持续更新"
                         : "等待设备连接…")
                        .font(.system(size: 12.5))
                        .foregroundStyle(link != nil ? Color.primary : Color.secondary)
                }
                HStack(spacing: 10) {
                    Button("无法连接") {
                        recordResult(external: external, passed: false, route: nil)
                    }.buttonStyle(RemoteSecondaryButton())
                    .disabled(peer?.access?.live != true)
                    Button("收起") { expanded = nil }
                        .buttonStyle(RemoteSecondaryButton())
                    Spacer()
                    Button("画面正常，完成验证") {
                        if let link {
                            recordResult(external: external, passed: true, route: link.route)
                        }
                    }
                    .buttonStyle(RemotePrimaryButton())
                    .disabled(link == nil || peer?.access?.live != true)
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .background(Color.primary.opacity(0.02))
    }

    private func recordResult(external: Bool, passed: Bool, route: String?) {
        guard peer?.access?.live == true, !external || wideAllowed else { return }
        let key = peerID + (external ? ".external" : ".nearby") + ".connection"
        if passed, let route, !route.isEmpty, route != "正在协商" {
            save(key, state: .passed, summary: route + "，已确认画面正常", route: route)
        } else {
            save(key, state: .failed, summary: external ? "跨网未能建立连接或未看到画面" : "同网未能建立连接或未看到画面")
        }
        expanded = nil
    }

    private func statusDetails(_ eval: Evaluation) -> some View {
        let screen = CGPreflightScreenCaptureAccess()
        let input = RemoteMacInput.hasAccess
        let ac = RemotePowerLease.pluggedIn
        let awake = ac && session.power.active
        let (grantText, grantOK, grantTip): (String, Bool, String?) = {
            switch eval.grantStatus {
            case .active:
                return ("已启用", true, accessSummary(peer?.access))
            case .paused:
                return ("已关闭", false, "远程访问已关闭；开启后将沿用原授权期限")
            case .expired:
                return ("已过期", false, "请在设备权限中重新设置有效期")
            case .untrusted:
                return ("未设置", false, "请在设备权限中开启免确认信任")
            }
        }()
        return VStack(alignment: .leading, spacing: 12) {
            RemoteCard {
                statusRow("屏幕录制",
                          ok: screen,
                          stateText: screen ? "已授权" : "未授权",
                          tip: screen ? nil : "请在「系统设置 → 隐私与安全性」中开启")
                Divider().padding(.leading, 18)
                statusRow("辅助功能",
                          ok: input,
                          stateText: input ? "已授权" : "未授权",
                          tip: input ? nil : "如需远程控制桌面，请开启辅助功能")
                Divider().padding(.leading, 18)
                statusRow("设备授权", ok: grantOK, stateText: grantText, tip: grantTip)
                Divider().padding(.leading, 18)
                statusRow("防休眠待机（可选）",
                          ok: awake,
                          stateText: awake ? "已开启" : "未开启",
                          tip: !ac ? "不影响当前连接，接电后可开启" : (awake ? nil : "外出长连建议开启外出待机"))
                Divider().padding(.leading, 18)
                trialHistoryRow("同网最近试连", result: eval.localResult)
                Divider().padding(.leading, 18)
                trialHistoryRow("跨网最近试连", result: eval.remoteResult)
            }
            DisclosureGroup("Mac 间备用连接（系统屏幕共享）", isExpanded: $showScreenSharing) {
                ScreenSharingGuide().padding(.top, 8)
            }
            .font(.system(size: 12.5))
            .foregroundStyle(.secondary)
        }
        .foregroundStyle(.primary)
    }

    private func statusRow(_ title: String, ok: Bool, stateText: String, tip: String?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                Text(title).font(.system(size: 13.5, weight: .medium))
                Spacer()
                Text(stateText)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(ok ? Color.green : Color.orange)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background((ok ? Color.green : Color.orange).opacity(0.11), in: Capsule())
            }
            if let tip, !tip.isEmpty {
                Text(tip).font(.system(size: 12)).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 11)
    }

    private func trialHistoryRow(_ title: String, result: ManualCheckResult?) -> some View {
        let color: Color = result?.state == .passed ? .green : result?.state == .failed ? .red : .secondary
        let badge = result?.state == .passed ? "通过" : result?.state == .failed ? "失败" : "未测"
        let tip = result.map { "\($0.date.formatted(date: .abbreviated, time: .shortened)) · \($0.summary)" } ?? "刷新静态权限不会更新此时间"
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                Text(title).font(.system(size: 13.5, weight: .medium))
                Spacer()
                Text(badge)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(color)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(color.opacity(0.11), in: Capsule())
            }
            Text(tip).font(.system(size: 12)).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 11)
    }

    private func accessSummary(_ access: DeviceAccess?) -> String? {
        guard let access, access.live else { return nil }
        return access.mode == .trusted ? "长期有效，可随时撤销" :
            "有效期至 " + Date(timeIntervalSince1970: Double(access.expires) / 1000).formatted(date: .abbreviated, time: .shortened)
    }

    private func refresh() {
        if peer == nil {
            peerID = devices.first { $0.id == initialPeerID }?.id ?? Self.preferred(session)?.id ?? ""
        }
        // Only updates static permission check time; never modifies trial record timestamps.
        checked = Date()
    }

    private static func recent(_ date: Date, now: Date = Date()) -> Bool {
        let age = now.timeIntervalSince(date)
        return age >= 0 && age < 30 * 86400
    }

    private static func readHistory() -> [String: ManualCheckResult] {
        guard let bytes = UserDefaults.standard.data(forKey: historyKey), bytes.count < 131072,
              let stored = try? JSONDecoder().decode([String: ManualCheckResult].self, from: bytes) else { return [:] }
        return stored.filter { recent($0.value.date) }
    }

    private func save(_ key: String, state: CheckState, summary: String, details: LockObservations? = nil, route: String? = nil) {
        guard let peer else { return }
        records[key] = ManualCheckResult(date: Date(), state: state, summary: summary,
                                         details: details, issued: peer.access?.issued, route: route)
        let kept = records.filter { Self.recent($0.value.date) }.sorted { $0.value.date > $1.value.date }.prefix(128)
        records = Dictionary(uniqueKeysWithValues: kept.map { ($0.key, $0.value) })
        Self.latest = records
        if let data = try? JSONEncoder().encode(records) { UserDefaults.standard.set(data, forKey: Self.historyKey) }
    }
}

private struct TrialRowButton: View {
    let symbol: String
    let title: String
    let value: String
    let valueColor: Color
    let isExpanded: Bool
    let action: () -> Void
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            HStack(spacing: 13) {
                RemoteIcon(symbol)
                Text(title).font(.system(size: 14))
                Spacer(minLength: 8)
                Text(value)
                    .font(.system(size: 12.5, weight: valueColor == .secondary ? .regular : .medium))
                    .foregroundStyle(valueColor)
                Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.tertiary)
                    .frame(width: 12)
            }
            .padding(.horizontal, 18)
            .frame(minHeight: 48)
            .background(hovered ? RemotePalette.secondaryFill.opacity(0.65) : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if reduceMotion { hovered = inside }
            else { withAnimation(.easeOut(duration: 0.15)) { hovered = inside } }
        }
    }
}
