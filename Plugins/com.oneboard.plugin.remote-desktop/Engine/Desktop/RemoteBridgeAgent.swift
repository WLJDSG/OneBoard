import AppKit
import Combine
import Foundation
import IOKit
import ServiceManagement

/// Engine-side IPC client that connects back to the OneBoard plugin host over
/// a private `0600` Unix Domain Socket when running in `--embedded-ui` mode.
///
/// The engine remains the single source of truth for WebRTC, capture, Keychain
/// pairings, power leases, and history. It pushes throttled read-only snapshots
/// and executes typed commands forwarded from the OneBoard Settings UI.
@MainActor
final class RemoteBridgeAgent: ObservableObject {
    static let shared = RemoteBridgeAgent()

    private weak var session: RemoteSession?
    private let serviceModel = PersonalServiceModel()
    private var cancellables: Set<AnyCancellable> = []
    private var notifications: [NSObjectProtocol] = []

    private var fd: Int32 = -1
    private var readTask: Task<Void, Never>?
    private var pushTask: Task<Void, Never>?
    private let writeQueue = DispatchQueue(label: "com.oneboard.remote.bridge.write")

    private(set) var hostUIVisible = false
    private var selectedDeparturePeerID = ""
    private var lastPendingApprovalID: UInt64?
    private var transientNotice = ""
    private var noticeTask: Task<Void, Never>?
    private var departureCheckedAt: Date?

    private static let modelName: String = {
        let product = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/product")
        guard product != 0 else { return "Mac" }
        defer { IOObjectRelease(product) }
        guard let data = IORegistryEntryCreateCFProperty(product, "product-name" as CFString, nil, 0)?
            .takeRetainedValue() as? Data,
              let name = String(data: data, encoding: .utf8) else { return "Mac" }
        return ["MacBook Air", "MacBook Pro", "MacBook", "Mac mini", "iMac", "Mac Studio", "Mac Pro"]
            .first(where: { name.hasPrefix($0) }) ?? "Mac"
    }()

    private init() {}

    var isConnected: Bool { fd >= 0 }

    func start(session: RemoteSession) {
        self.session = session
        guard let socketPath = ProcessInfo.processInfo.environment[RemoteBridgeLimits.socketEnvKey],
              let token = ProcessInfo.processInfo.environment[RemoteBridgeLimits.tokenEnvKey],
              !socketPath.isEmpty, token.count == 64 else {
            return
        }
        observe(session: session)
        serviceModel.load()
        connectSocket(path: socketPath, token: token)
    }

    func stop() {
        pushTask?.cancel()
        pushTask = nil
        readTask?.cancel()
        readTask = nil
        noticeTask?.cancel()
        noticeTask = nil
        cancellables.removeAll()
        for obs in notifications { NotificationCenter.default.removeObserver(obs) }
        notifications.removeAll()
        serviceModel.disconnect()
        closeSocket()
    }

    func sendOpenSettingsEvent() {
        if fd >= 0 {
            sendEnvelope(.uiEvent(.openSettings))
        }
        if let token = ProcessInfo.processInfo.environment[RemoteBridgeLimits.tokenEnvKey], token.count == 64 {
            DistributedNotificationCenter.default().postNotificationName(
                RemoteBridgeLimits.openSettingsNotification,
                object: nil,
                userInfo: ["token": token, "pid": Int(getpid())],
                deliverImmediately: true
            )
        }
    }

    private func connectSocket(path: String, token: String) {
        closeSocket()
        let sock = socket(AF_UNIX, SOCK_STREAM, 0)
        guard sock >= 0 else { return }
        var nosigpipe: Int32 = 1
        setsockopt(sock, SOL_SOCKET, SO_NOSIGPIPE, &nosigpipe, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let utf8 = Array(path.utf8)
        let maxLen = MemoryLayout.size(ofValue: addr.sun_path) - 1
        guard utf8.count <= maxLen else {
            close(sock)
            return
        }
        withUnsafeMutableBytes(of: &addr.sun_path) { raw in
            raw.baseAddress?.copyMemory(from: utf8, byteCount: utf8.count)
            raw[utf8.count] = 0
        }

        let result = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(sock, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard result == 0 else {
            close(sock)
            return
        }

        fd = sock
        sendEnvelope(.hello(token: token, pid: getpid()))
        schedulePush(immediate: true)

        readTask = Task.detached(priority: .userInitiated) { [weak self] in
            var buffer = Data()
            var chunk = [UInt8](repeating: 0, count: 4096)
            while !Task.isCancelled {
                let count = recv(sock, &chunk, chunk.count, 0)
                if count <= 0 { break }
                buffer.append(contentsOf: chunk[0..<count])
                if buffer.count > RemoteBridgeLimits.maxFrameBytes * 2 {
                    break
                }
                while let newline = buffer.firstIndex(of: 0x0A) {
                    let line = Data(buffer[..<newline])
                    buffer.removeSubrange(...newline)
                    guard let envelope = RemoteBridgeCodec.decode(line) else { continue }
                    await MainActor.run { [weak self] in
                        self?.handle(envelope)
                    }
                }
            }
            await MainActor.run { [weak self] in
                self?.closeSocket()
            }
        }
    }

    private func closeSocket() {
        let current = fd
        fd = -1
        if current >= 0 {
            Darwin.close(current)
        }
    }

    private func sendEnvelope(_ envelope: RemoteBridgeEnvelope) {
        let current = fd
        guard current >= 0, let data = RemoteBridgeCodec.encode(envelope) else { return }
        writeQueue.async {
            data.withUnsafeBytes { raw in
                guard let base = raw.baseAddress else { return }
                var offset = 0
                while offset < data.count {
                    let written = send(current, base.advanced(by: offset), data.count - offset, 0)
                    if written <= 0 { break }
                    offset += written
                }
            }
        }
    }

    private func observe(session: RemoteSession) {
        cancellables.removeAll()
        session.objectWillChange
            .sink { [weak self] _ in
                Task { @MainActor in self?.schedulePush() }
            }
            .store(in: &cancellables)
        session.power.objectWillChange
            .sink { [weak self] _ in
                Task { @MainActor in self?.schedulePush() }
            }
            .store(in: &cancellables)
        serviceModel.objectWillChange
            .sink { [weak self] _ in
                Task { @MainActor in self?.schedulePush() }
            }
            .store(in: &cancellables)
        session.$expires
            .dropFirst()
            .sink { [weak self] _ in
                Task { @MainActor in self?.schedulePush(immediate: true) }
            }
            .store(in: &cancellables)
        session.$invitation
            .dropFirst()
            .sink { [weak self] _ in
                Task { @MainActor in self?.schedulePush(immediate: true) }
            }
            .store(in: &cancellables)
        session.$shortPIN
            .dropFirst()
            .sink { [weak self] _ in
                Task { @MainActor in self?.schedulePush(immediate: true) }
            }
            .store(in: &cancellables)
        session.$savedPeers
            .dropFirst()
            .sink { [weak self] _ in
                Task { @MainActor in self?.schedulePush(immediate: true) }
            }
            .store(in: &cancellables)
        session.$status
            .dropFirst()
            .sink { [weak self, weak session] status in
                guard let self, let session else { return }
                guard !status.isEmpty, session.expires == nil, !session.connecting,
                      self.pendingLink(in: session) == nil,
                      status != "邀请已到期", status != "邀请已关闭",
                      !status.hasPrefix("共享中，"), status != "有设备申请观看" else {
                    self.transientNotice = ""
                    self.schedulePush()
                    return
                }
                self.setNotice(status)
            }
            .store(in: &cancellables)

        for name in [
            DepartureCheck.historyUpdatedNotification,
            NSApplication.didBecomeActiveNotification,
            NSApplication.didChangeScreenParametersNotification,
            Notification.Name("com.oneboard.remote.powerSourceChanged")
        ] {
            notifications.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.schedulePush() }
            })
        }
    }

    private func setNotice(_ text: String) {
        transientNotice = text
        noticeTask?.cancel()
        noticeTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(6)) } catch { return }
            self?.transientNotice = ""
            self?.schedulePush()
        }
        schedulePush()
    }

    private func schedulePush(immediate: Bool = false) {
        guard fd >= 0 else { return }
        if immediate {
            pushTask?.cancel()
            pushTask = nil
            pushNow()
            return
        }
        guard pushTask == nil else { return }
        pushTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(50)) } catch { return }
            self?.pushTask = nil
            self?.pushNow()
        }
    }

    private func pushNow() {
        guard fd >= 0, let session else { return }
        let snap = buildSnapshot(session: session)
        let approvalID = snap.pendingApproval?.id
        if let approvalID, approvalID != lastPendingApprovalID {
            lastPendingApprovalID = approvalID
            sendEnvelope(.uiEvent(.pendingApprovalArrived))
        } else if approvalID == nil {
            lastPendingApprovalID = nil
        }
        sendEnvelope(.snapshot(snap))
    }

    private func handle(_ envelope: RemoteBridgeEnvelope) {
        switch envelope {
        case .hostUIState(let visible):
            hostUIVisible = visible
            if visible { schedulePush(immediate: true) }
        case .command(let command):
            execute(command)
        default:
            break
        }
    }

    // MARK: - Command Execution

    private func canSwitch(_ session: RemoteSession) -> Bool {
        session.accessWork == nil && !session.connecting && !session.connected &&
            session.links.allSatisfy { session.isIdleMailbox($0) }
    }

    private func trustedPeers(_ session: RemoteSession) -> [SavedRemote] {
        session.savedPeers.filter { $0.host && $0.access?.live == true }
    }

    private func accepting(_ session: RemoteSession) -> Bool {
        session.hosting && (session.waiting || session.expires != nil || !session.links.isEmpty)
    }

    private func pendingLink(in session: RemoteSession) -> RemoteLink? {
        guard session.hosting else { return nil }
        return session.links.first { link in
            guard link.uuid != nil, !link.approved else { return false }
            guard link.cloudID != nil else { return true }
            guard link.verified, let device = session.known(link) else { return false }
            return device.access == nil
        }
    }

    private func enableAccess(_ session: RemoteSession) {
        if trustedPeers(session).isEmpty {
            startInvite(session)
            return
        }
        guard canSwitch(session) else { return }
        session.stopBrowsing()
        session.hosting = true
        session.resumeStandby()
    }

    private func disableAccess(_ session: RemoteSession) {
        session.pauseStandby(userInitiated: true)
        session.stop()
        session.browse()
        transientNotice = ""
    }

    private func startInvite(_ session: RemoteSession) {
        guard !session.connecting else { return }
        transientNotice = ""
        noticeTask?.cancel()
        session.stopBrowsing()
        session.hosting = true
        session.pairingCode = ""
        session.invite()
    }

    private func execute(_ command: RemoteBridgeCommand) {
        guard let session else { return }
        switch command {
        case .refresh:
            serviceModel.load()
            schedulePush(immediate: true)

        case .enableAccess:
            enableAccess(session)

        case .disableAccess:
            disableAccess(session)

        case .stopSharing:
            session.sharingInterrupted("共享已停止")

        case .startInvite:
            startInvite(session)

        case .endInvite:
            if session.expires != nil { session.endInvitation() }
            session.pairingCode = ""
            session.browseIfIdle()

        case .browseNearby:
            if session.expires != nil { session.endInvitation() }
            guard canSwitch(session), !accepting(session) else { break }
            session.hosting = false
            session.ensureQuickBrowser()

        case .pauseStandbyAndBrowse:
            session.pauseStandby(userInitiated: true)
            guard canSwitch(session) else { break }
            session.hosting = false
            session.ensureQuickBrowser()

        case .quickConnect(let code, let targetID):
            session.pairingCode = code
            if let targetID, let target = session.pinTargets.first(where: { $0.id == targetID }) {
                session.quickConnect(target)
            } else {
                session.quickConnect()
            }

        case .connectMac(let peerID, let confirmPauseStandby):
            guard let peer = session.savedPeers.first(where: { $0.id == peerID && !$0.host }),
                  canSwitch(session) else { break }
            if session.power.awayUntil != nil || session.power.active {
                setNotice("请先结束外出待机或防睡眠，再连接其他 Mac。")
                break
            }
            if session.waiting && !confirmPauseStandby {
                sendEnvelope(.uiEvent(.deferredConnectConfirm(peerID: peer.id, peerName: peer.name)))
                break
            }
            if session.waiting {
                session.pauseStandby()
            }
            session.hosting = false
            session.connectCloud(peer)

        case .cancelConnect:
            session.stop()
            if !session.hosting { session.ensureQuickBrowser() }

        case .approveLink(let linkID, let trust):
            guard let link = session.links.first(where: { $0.id == linkID }) else { break }
            if session.receiving != nil { break }
            if session.display == nil && session.links.contains(where: { $0.approved && !$0.connected }) { break }
            session.approve(link, trust: trust)

        case .declineLink(let linkID):
            guard let link = session.links.first(where: { $0.id == linkID }) else { break }
            session.declineInvitation(link)

        case .grantControl(let linkID):
            guard let link = session.links.first(where: { $0.id == linkID }) else { break }
            session.grant(link)

        case .denyControl(let linkID):
            guard let link = session.links.first(where: { $0.id == linkID }) else { break }
            session.denyControl(link)

        case .cancelGrant:
            session.cancelGrant()

        case .revokeControl:
            session.revoke()

        case .disconnectLink(let linkID):
            guard let link = session.links.first(where: { $0.id == linkID }) else { break }
            session.remove(link, "已断开")

        case .acceptLegacyBinding(let linkID):
            guard let link = session.links.first(where: { $0.id == linkID }),
                  let key = link.binding else { break }
            session.storeBinding(link, key)

        case .rejectLegacyBinding(let linkID):
            guard let link = session.links.first(where: { $0.id == linkID }) else { break }
            link.binding = nil
            link.send(.init(kind: .denied))
            session.objectWillChange.send()

        case .prepareAccessSheet:
            if !session.hosting && canSwitch(session) {
                session.stopBrowsing()
                session.hosting = true
            }

        case .savePeerAccess(let peerID, let displayID, let autoReceiveFiles, let wideArea, let hours):
            guard session.hosting,
                  let peer = session.savedPeers.first(where: { $0.host && $0.id == peerID }) else { break }
            let original = peer.access.flatMap { $0.live ? $0 : nil }
            let now = DeviceAccess.now
            let end = hours == -1 ? (original?.expires ?? 0) : hours == 0 ? 0 : now + UInt64(hours) * 3_600_000
            let grants: UInt32 = 11 | (autoReceiveFiles ? 4 : 0)
            let policy = DeviceAccess(
                mode: hours == 0 ? .trusted : .timed,
                grants: grants,
                display: displayID,
                issued: now,
                expires: end,
                wideArea: wideArea || WorkerTransport.defaultEndpoint != nil,
                resumeOnLaunch: hours == 0 && (original?.resumeOnLaunch ?? (original == nil))
            )
            session.setAccess(peer, policy: policy)

        case .revokeTrust(let peerID):
            guard let peer = session.savedPeers.first(where: { $0.host && $0.id == peerID }) else { break }
            session.setAccess(peer, policy: nil)

        case .configureWake(let peerID, let enabled):
            guard let peer = session.savedPeers.first(where: { $0.id == peerID }) else { break }
            session.configureWake(peer, enabled: enabled)

        case .forgetPeer(let peerID):
            guard let peer = session.savedPeers.first(where: { $0.id == peerID }) else { break }
            session.forget(peer)

        case .listenCloud10Min(let peerID):
            guard let peer = session.savedPeers.first(where: { $0.id == peerID }) else { break }
            session.listenCloud(peer)

        case .prepareAwayTab:
            if !session.hosting && canSwitch(session) {
                session.stopBrowsing()
                session.hosting = true
            }
            departureCheckedAt = Date()

        case .startAway(let peerID, let hours, let preventIdle, let preventDisplaySleep):
            guard session.hosting, session.waiting,
                  let peer = trustedPeers(session).first(where: { $0.id == peerID }),
                  let policy = peer.access, policy.live,
                  session.capture.canResume, RemoteMacSession.usable,
                  RemoteMacSession.display(for: policy.display) != nil else {
                setNotice("请先在出门前检查中确认授权和显示器。")
                break
            }
            let end = policy.mode == .timed
                ? Date(timeIntervalSince1970: Double(policy.expires) / 1000)
                : Date().addingTimeInterval(Double(hours) * 3600)
            guard session.power.startAway(
                hours: hours,
                until: end,
                preventIdle: preventIdle,
                preventDisplaySleep: preventIdle && preventDisplaySleep,
                expired: { [weak session] in
                    session?.powerOwner = nil
                    session?.status = "外出待机已结束"
                }
            ) else {
                setNotice("待机未开启，请检查电源和授权有效期。")
                break
            }
            session.powerOwner = peer.id
            session.status = preventIdle && !session.power.active
                ? "已开启待机，接通电源后防止闲置睡眠。"
                : "已开启外出待机"

        case .stopAway:
            session.stopPowerLease()
            session.status = "外出待机已结束"

        case .stopPowerLease:
            session.stopPowerLease()

        case .selectDeparturePeer(let peerID):
            selectedDeparturePeerID = peerID

        case .refreshDeparture:
            departureCheckedAt = Date()

        case .recordTrial(let peerID, let external, let passed):
            guard let peer = session.savedPeers.first(where: { $0.host && $0.id == peerID }),
                  let access = peer.access, access.live else { break }
            let wideAllowed = (RemoteSession.hasCrossNetworkSignaling || peer.worker != nil) &&
                RemoteSession.allowsCrossNetwork(access)
            guard !external || wideAllowed else { break }
            let key = peerID + (external ? ".external" : ".nearby") + ".connection"
            var records = DepartureCheck.latest
            if passed {
                let live = session.links.first {
                    $0.cloudID == peerID && $0.verified && $0.approved && $0.connected &&
                    $0.automatic == access && $0.wan == external && !$0.route.isEmpty && $0.route != "正在协商"
                }
                guard let route = live?.route else { break }
                records[key] = ManualCheckResult(date: Date(), state: .passed,
                                                 summary: route + "，已确认画面正常",
                                                 details: nil, issued: access.issued, route: route)
            } else {
                records[key] = ManualCheckResult(date: Date(), state: .failed,
                                                 summary: external ? "跨网未能建立连接或未看到画面" : "同网未能建立连接或未看到画面",
                                                 details: nil, issued: access.issued, route: nil)
            }
            let kept = records.filter { Date().timeIntervalSince($0.value.date) < 30 * 86400 }
                .sorted { $0.value.date > $1.value.date }
                .prefix(128)
            DepartureCheck.latest = Dictionary(uniqueKeysWithValues: kept.map { ($0.key, $0.value) })
            if let data = try? JSONEncoder().encode(DepartureCheck.latest) {
                UserDefaults.standard.set(data, forKey: DepartureCheck.historyKey)
            }
            NotificationCenter.default.post(name: DepartureCheck.historyUpdatedNotification, object: nil)

        case .requestRecordingPermission:
            guard !session.links.contains(where: { $0.approved || $0.connected }) else { break }
            if !CGRequestScreenCaptureAccess(),
               let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                NSWorkspace.shared.open(url)
            }

        case .requestAccessibilityPermission:
            guard !session.links.contains(where: { $0.approved || $0.connected }) else { break }
            RemoteMacInput.requestAccess()

        case .setAutoResume(let enabled):
            let hasLive = session.savedPeers.contains { $0.host && $0.access?.live == true }
            let paused = UserDefaults.standard.bool(forKey: "remote.standbyPaused")
            StandbyRestoreMarker.update { marker in
                marker.autoResume = enabled
                marker.hasLiveStandby = hasLive
                marker.standbyPaused = paused
            }

        case .setPrivacyCurtain(let enabled):
            RemotePrivacyCurtain.isEnabled = enabled
            session.syncPrivacyCurtain()

        case .setLockOnDisconnect(let enabled):
            RemoteAutoLock.isEnabled = enabled

        case .bindManualWorker(let rawURL):
            serviceModel.bindManual(rawURL: rawURL)

        case .unbindPersonalWorker:
            serviceModel.unbind(session: session)

        case .registerPeerOnWorker(let peerID):
            guard let peer = session.savedPeers.first(where: { $0.id == peerID && $0.host }) else { break }
            serviceModel.register(peer, session: session)

        case .resendWorkerOffer(let peerID):
            guard let peer = session.savedPeers.first(where: { $0.id == peerID && $0.host }),
                  let address = peer.worker else { break }
            session.offerWorker(address, to: peer)

        case .clearHistory:
            session.clearHistory()
        }
        schedulePush(immediate: true)
    }

    // MARK: - Snapshot Builder

    private func buildSnapshot(session: RemoteSession) -> RemoteEngineSnapshot {
        let trusted = trustedPeers(session)
        let isAccepting = accepting(session)
        let switchAllowed = canSwitch(session)
        let connectedLinks = session.links.filter(\.connected)

        let (statusText, statusTone): (String, String) = {
            if session.connected { return ("共享中", "blue") }
            if session.expires != nil { return ("可配对", "green") }
            if session.waiting {
                if !session.capture.canResume { return ("需录屏权限", "orange") }
                if !RemoteMacSession.usable { return ("暂不可用", "orange") }
                return ("待命中", "green")
            }
            if !session.links.isEmpty { return ("等待连接", "orange") }
            return ("已关闭", "secondary")
        }()

        let connectedLabel = connectedLinks.count == 1 ? connectedLinks[0].name : "\(connectedLinks.count) 台设备"
        let hasPendingControl = connectedLinks.contains(where: { $0.requesting || $0.binding != nil })

        // Displays
        var displays: [RemoteDisplayDTO] = []
        for screen in NSScreen.screens {
            if let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32,
               let uuid = RemoteMacSession.identifier(id), RemoteMacSession.display(for: uuid) == id {
                displays.append(RemoteDisplayDTO(id: uuid, name: screen.localizedName))
            }
        }
        displays.sort { $0.id < $1.id }

        // Peers
        let orderedPeers = session.savedPeers.filter { !$0.host } + session.savedPeers.filter(\.host)
        let peerDTOs: [RemotePeerDTO] = orderedPeers.map { peer in
            let dup = orderedPeers.filter { $0.name == peer.name }.count > 1
            let isConnected = session.links.contains(where: { ($0.cloudID == peer.id || $0.pairing.matches(peer)) && $0.connected })
            let status: String = {
                if isConnected { return "已连接" }
                if !peer.host { return session.nearby.contains { $0.name == peer.serviceName } ? "同一网络" : "已配对" }
                guard let access = peer.access else { return "每次确认" }
                guard access.live else { return "授权已到期" }
                return access.mode == .timed ? "限时授权" : "已信任"
            }()
            let expiresAt = peer.access.flatMap { $0.mode == .timed ? Date(timeIntervalSince1970: Double($0.expires) / 1000) : nil }
            return RemotePeerDTO(
                id: peer.id,
                name: peer.name,
                displayName: peer.displayName,
                disambiguator: dup ? String(peer.id.suffix(4)) : nil,
                host: peer.host,
                statusText: status,
                hasAccess: peer.access != nil,
                accessLive: peer.access?.live == true,
                accessTimed: peer.access?.mode == .timed,
                accessExpiresAt: expiresAt,
                accessDisplayID: peer.access?.display,
                autoReceiveFiles: (peer.access?.grants ?? 0) & 4 != 0,
                wideArea: peer.access?.wideArea == true || WorkerTransport.defaultEndpoint != nil,
                canControlDesktop: peer.access.map { $0.grants & 8 != 0 } ?? true,
                hasWorker: peer.worker != nil,
                workerHost: peer.worker?.host,
                wakeOnDemand: peer.wakeOnDemand,
                canListenCloud10Min: peer.host && peer.access == nil && (RemoteSession.hasCrossNetworkSignaling || peer.worker != nil),
                isConnected: isConnected
            )
        }

        // Active links
        let activeList: [RemoteLink] = session.hosting ? session.links.filter { link in
            if !link.approved { return link.cloudID != nil && !session.isIdleMailbox(link) }
            return !link.connected || link.requesting || link.binding != nil || session.controller == link.id ||
                session.links.filter(\.connected).count > 1 ||
                (link.pairing.choice == .trust && link.pairing.result != .desktop && link.pairing.result != .document && link.pairing.result != .view)
        } : []

        let activeDTOs: [RemoteActiveLinkDTO] = activeList.map { link in
            let controls = session.controller == link.id
            let state: String = {
                guard link.connected else {
                    if link.uuid == nil { return "等待连接" }
                    if !link.approved { return "正在验证身份" }
                    if session.display == nil && link.automatic == nil { return "请在系统窗口选择共享屏幕" }
                    return "正在连接"
                }
                return link.route + (controls ? " · 正在控制桌面" : " · 正在观看")
            }()
            let dup = session.links.filter { $0.name == link.name }.count > 1
            var receiptTitle: String?
            var receiptDetails: [String] = []
            if link.connected && link.pairing.choice == .trust, let result = link.pairing.result {
                switch result {
                case .view: receiptTitle = "已授权无人值守观看"
                case .document: receiptTitle = "已保留原设备授权"
                case .desktop: receiptTitle = "已允许免确认控制桌面"
                case .saved: receiptTitle = "已保存设备"
                case .failed, .unconfirmed: receiptTitle = result.title
                }
                let peer = session.savedPeers.first { $0.host && link.pairing.matches($0) }
                let wideArea = RemoteSession.allowsCrossNetwork(peer?.access) &&
                    (RemoteSession.hasCrossNetworkSignaling || peer?.worker != nil)
                if result == .view || result == .document || result == .desktop {
                    receiptDetails.append(wideArea ? "同网与蜂窝网络均支持自动直连。" : "当前仅限同网连接。")
                    receiptDetails.append(link.name == "Mac" ? "锁屏可尝试系统屏幕共享。" : "锁屏后需在 Mac 上解锁。")
                } else if result == .saved {
                    receiptDetails.append("请在设备权限中检查待命条件。")
                } else {
                    receiptDetails.append(result.detail)
                }
            }
            return RemoteActiveLinkDTO(
                id: link.id,
                name: link.name,
                displayName: link.name + (dup ? " · " + String(link.id) : ""),
                connected: link.connected,
                controls: controls,
                stateText: state,
                requestingControl: link.connected && link.requesting,
                controlRequestIsUpgrade: link.automatic.map { $0.grants & 8 == 0 } == true,
                hasOtherController: session.controller != nil && !controls,
                isGranting: session.granting == link.id,
                canGrantControl: session.granting == nil && session.receiving == nil && session.invitation.isEmpty,
                hasLegacyBinding: link.connected && link.binding != nil,
                pairingWaitingSave: link.connected && link.pairing.choice == .trust && link.pairing.result == nil,
                receiptTitle: receiptTitle,
                receiptDetails: receiptDetails
            )
        }

        // Pending approval
        let pendingDTO: RemotePendingApprovalDTO? = pendingLink(in: session).map { link in
            let canSave = link.cloudID == nil && link.pairing.key != nil
            let saved = session.savedPeers.first { $0.host && link.pairing.matches($0) }
            let busy: String? = {
                if session.receiving != nil { return "文件接收完成后可允许连接。" }
                if session.display == nil && session.links.contains(where: { $0.approved && !$0.connected }) {
                    return "请先完成当前的屏幕选择。"
                }
                return nil
            }()
            let fingerprint = link.pairing.identifier
            let identityText: String = {
                if !fingerprint.isEmpty {
                    return "校验码 " + String(fingerprint.prefix(4)) + " " + String(fingerprint.suffix(4))
                }
                if let peer = session.known(link) { return "已配对设备" + (session.savedPeers.filter { $0.name == peer.name }.count > 1 ? " · " + String(peer.id.suffix(4)) : "") }
                return "连接请求"
            }()
            let (saveTitle, saveDetail): (String, String) = {
                if let existing = saved?.access {
                    return existing.live
                        ? ("沿用授权", "本次控制整个桌面，保留原期限")
                        : ("保留设备", "授权已到期，稍后可重新授权")
                }
                if !session.capture.canResume {
                    return ("保存并信任", "允许屏幕录制后可开启待命")
                }
                if session.savedPeers.filter({ $0.access?.live == true }).count >= 3 {
                    return ("保存并信任", "已满三台待命设备，本次仅保存")
                }
                return ("保存并信任", RemoteMacInput.hasAccess ? "以后免确认控制桌面，随时可撤销" : "仅可观看，控制需辅助功能权限")
            }()
            let footnote: String? = canSave ? (
                WorkerTransport.defaultEndpoint != nil
                    ? "信任后支持同网与蜂窝直连，接收文件需确认。"
                    : "信任后可自动待命，接收文件需确认。"
            ) : nil
            return RemotePendingApprovalDTO(
                id: link.id,
                name: link.name,
                identityText: identityText,
                canSave: canSave,
                busyText: busy,
                saveTitle: saveTitle,
                saveDetail: saveDetail,
                footnote: footnote,
                displaysEmpty: session.display == nil
            )
        }

        // Invitation
        let serviceName = PairingMaterial(session.invitation)?.invitationServiceName ?? ""
        let nearbyDTOs = session.pinTargets.map { target in
            RemoteNearbyTargetDTO(id: target.id, name: "OneBoard · " + target.name.suffix(6), suffix: String(target.name.suffix(6)))
        }

        // Away
        let power = session.power
        let awayDTO = RemoteAwayDTO(
            running: power.awayUntil != nil,
            awayUntil: power.awayUntil,
            awayHours: power.awayHours,
            preventIdle: power.preventsIdle,
            preventDisplaySleep: power.preventsDisplaySleep,
            powerActive: power.active,
            pluggedIn: RemotePowerLease.pluggedIn,
            ownerPeerID: session.powerOwner,
            privacyCurtain: RemotePrivacyCurtain.isEnabled
        )

        // Departure
        let departureDTO = buildDepartureDTO(session: session)

        // Preferences
        let autoResume = StandbyRestoreMarker.load().autoResume
        let preferencesDTO = RemotePreferencesDTO(
            autoResume: autoResume,
            autoResumeDisabled: !autoResume && !session.waiting,
            privacyCurtain: RemotePrivacyCurtain.isEnabled,
            lockOnDisconnect: RemoteAutoLock.isEnabled
        )

        // Cross-network
        let onlinePeerIDs = session.savedPeers.filter { peer in
            session.hosting && peer.host && session.matchedConnectedLink(for: peer) != nil
        }.map(\.id)
        let fallbackReady = WorkerTransport.defaultEndpoint != nil
        let relayDesc = fallbackReady
            ? "优先局域网、IPv6 与 Cloudflare STUN 直连，直连失败时自动切换加密中继"
            : serviceModel.relayDescription
        let crossDTO = RemoteCrossNetworkDTO(
            builtInReady: fallbackReady,
            iCloudConfigured: CloudMailbox.isConfigured,
            loaded: serviceModel.loaded,
            boundHost: serviceModel.binding?.endpoint.host,
            boundIsManual: serviceModel.binding?.manual == true,
            relayDescription: relayDesc,
            progress: serviceModel.progress,
            message: serviceModel.message,
            ownerDeviceID: serviceModel.ownerDeviceID,
            ownerPublicKey: serviceModel.ownerPublicKey,
            manualAccountID: serviceModel.manualAccountID,
            deployCommand: serviceModel.manualDeployCommand(),
            canManualBind: !serviceModel.ownerDeviceID.isEmpty && !serviceModel.ownerPublicKey.isEmpty,
            onlinePeerIDs: onlinePeerIDs,
            fallbackRelayReady: fallbackReady
        )

        // History
        let now = Date()
        let activeHistoryIDs = Set(session.links.compactMap(\.historyID))
        let historyDTOs = session.history.map { record in
            let isActive = record.recordKind == "session" && record.endedAt == nil && activeHistoryIDs.contains(record.id)
            return RemoteHistoryItemDTO(
                id: record.id,
                name: record.name,
                disambiguator: AccessRecord.disambiguator(for: record, savedPeers: session.savedPeers),
                summary: AccessRecord.displaySummary(for: record, isActive: isActive),
                timeText: AccessRecord.displayTime(record.timestamp, now: now),
                isActive: isActive,
                timestamp: record.timestamp,
                durationSeconds: AccessRecord.durationSeconds(for: record, isActive: isActive, now: now),
                controlled: record.controlled == true
            )
        }

        return RemoteEngineSnapshot(
            modelName: Self.modelName,
            statusText: statusText,
            statusTone: statusTone,
            accepting: isAccepting,
            hosting: session.hosting,
            waiting: session.waiting,
            connecting: session.connecting,
            connected: session.connected,
            canSwitch: switchAllowed,
            mayInvite: session.mayInvite,
            statusNotice: transientNotice,
            transferStatus: session.transferStatus,
            trustedCount: trusted.count,
            connectedCount: connectedLinks.count,
            connectedLabel: connectedLabel,
            hasPendingControlOrBinding: hasPendingControl,
            needsConfirmStop: session.connected || !session.links.isEmpty,
            canResumeRecording: session.capture.canResume,
            hasAccessibility: RemoteMacInput.hasAccess,
            invitationCode: session.invitation,
            shortPIN: session.shortPIN,
            invitationExpiresAt: session.expires,
            invitationServiceName: serviceName,
            nearbyTargets: nearbyDTOs,
            savedPeers: peerDTOs,
            displays: displays,
            activeLinks: activeDTOs,
            pendingApproval: pendingDTO,
            away: awayDTO,
            departure: departureDTO,
            preferences: preferencesDTO,
            crossNetwork: crossDTO,
            history: historyDTOs
        )
    }

    private func buildDepartureDTO(session: RemoteSession) -> RemoteDepartureDTO {
        let hostPeers = session.savedPeers.filter(\.host)
        let preferred = hostPeers.first { $0.id == session.powerOwner && $0.access?.live == true }
            ?? hostPeers.first { $0.access?.awayDeadline != nil }
            ?? hostPeers.first { $0.access?.live == true }
            ?? hostPeers.first
        let peer = hostPeers.first { $0.id == selectedDeparturePeerID } ?? preferred
        let peerID = peer?.id ?? ""
        if selectedDeparturePeerID != peerID { selectedDeparturePeerID = peerID }

        let recording = CGPreflightScreenCaptureAccess()
        let accessibility = RemoteMacInput.hasAccess
        let displayOK = peer?.access.map { RemoteMacSession.display(for: $0.display) != nil } ?? false
        let pluggedIn = RemotePowerLease.pluggedIn
        let eval = DepartureCheck.evaluate(
            peer: peer,
            waiting: session.waiting,
            recording: recording,
            accessibility: accessibility,
            displayAvailable: displayOK,
            powerActive: session.power.active,
            pluggedIn: pluggedIn,
            records: DepartureCheck.latest
        )

        let sharingScreen = session.links.contains { $0.approved || $0.connected }
        let issues: [RemoteDepartureIssueDTO] = eval.issues.map { issue in
            switch issue {
            case .add:
                return .init(id: issue.rawValue, title: "还没添加设备", hint: "先配对手机、平板或另一台 Mac", buttonTitle: "添加设备", actionKind: "add")
            case .trust:
                return .init(id: issue.rawValue,
                             title: eval.grantStatus == .expired ? "设备授权已过期" : "未开启免确认连接",
                             hint: eval.grantStatus == .expired ? "请重新设置授权有效期" : "信任后出门无需在 Mac 上确认",
                             buttonTitle: "去设置", actionKind: "manage")
            case .enable:
                return .init(id: issue.rawValue, title: "远程访问已关闭", hint: "开启后沿用原授权期限", buttonTitle: "开启", actionKind: "enable")
            case .display:
                return .init(id: issue.rawValue, title: "找不到已授权显示器", hint: "请唤醒屏幕或重新选择", buttonTitle: "去选择", actionKind: "manage")
            case .recording:
                return .init(id: issue.rawValue, title: "缺少屏幕录制权限", hint: sharingScreen ? "先停止共享再授权" : "允许捕获屏幕画面", buttonTitle: sharingScreen ? nil : "去授权", actionKind: "recording")
            case .accessibility:
                return .init(id: issue.rawValue, title: "缺少辅助功能权限", hint: sharingScreen ? "先停止共享再授权" : "允许远程控制桌面", buttonTitle: sharingScreen ? nil : "去授权", actionKind: "accessibility")
            case .connection:
                return .init(id: issue.rawValue, title: "上次同网试连未成功", hint: "确认两端在同一 Wi-Fi 后重试", buttonTitle: "去试连", actionKind: "trialNearby")
            }
        }

        let wideAvailable = RemoteSession.hasCrossNetworkSignaling || peer?.worker != nil
        let wideAllowed = wideAvailable && RemoteSession.allowsCrossNetwork(peer?.access)

        func trialBadge(_ result: ManualCheckResult?, fallback: String) -> (String, String) {
            guard let result else { return (fallback, "secondary") }
            let stamp = result.date.formatted(date: .omitted, time: .shortened)
            switch result.state {
            case .passed: return ("已通过 · \(stamp)", "green")
            case .failed: return ("未通过 · \(stamp)", "red")
            default: return (fallback, "secondary")
            }
        }

        let nearbyBadge = trialBadge(eval.localResult, fallback: "去试连")
        let remoteBadge: (String, String) = {
            if !wideAvailable { return ("未开启", "secondary") }
            if !wideAllowed { return ("未允许", "secondary") }
            return trialBadge(eval.remoteResult, fallback: "用流量测试")
        }()

        func trialDTO(_ result: ManualCheckResult?, external: Bool) -> RemoteTrialResultDTO? {
            guard let result else { return nil }
            let nextStep: String? = result.state == .failed
                ? (external ? "请切换蜂窝网络或检查安全与网络设置。" : "请确认两端在同一 Wi-Fi 后重连。")
                : nil
            return RemoteTrialResultDTO(
                passed: result.state == .passed,
                dateText: result.date.formatted(date: .abbreviated, time: .shortened),
                summary: result.summary,
                nextStep: nextStep
            )
        }

        func liveRoute(external: Bool) -> String? {
            guard let access = peer?.access, access.live, session.hosting, session.waiting,
                  !external || RemoteSession.allowsCrossNetwork(access) else { return nil }
            return session.links.first {
                $0.cloudID == peerID && $0.verified && $0.approved && $0.connected &&
                $0.automatic == access && $0.wan == external && $0.route != "正在协商" && !$0.route.isEmpty
            }?.route
        }

        let (grantText, grantTone, grantTip): (String, String, String?) = {
            switch eval.grantStatus {
            case .active:
                let tip: String? = peer?.access.flatMap { access in
                    access.mode == .trusted ? "长期有效，可随时撤销" :
                        "有效期至 " + Date(timeIntervalSince1970: Double(access.expires) / 1000).formatted(date: .abbreviated, time: .shortened)
                }
                return ("已启用", "green", tip)
            case .paused: return ("已关闭", "orange", "远程访问已关闭；开启后沿用原授权")
            case .expired: return ("已过期", "orange", "请在设备权限中重新设置")
            case .untrusted: return ("未设置", "orange", "请在设备权限中开启信任")
            }
        }()

        let awake = pluggedIn && session.power.active
        let statusRows: [RemoteDepartureStatusRowDTO] = [
            .init(id: "recording", title: "屏幕录制", stateText: recording ? "已授权" : "未授权", tone: recording ? "green" : "orange", tip: recording ? nil : "请在系统设置 → 隐私与安全性中开启"),
            .init(id: "accessibility", title: "辅助功能", stateText: accessibility ? "已授权" : "未授权", tone: accessibility ? "green" : "orange", tip: accessibility ? nil : "控制桌面需要此权限"),
            .init(id: "grant", title: "设备授权", stateText: grantText, tone: grantTone, tip: grantTip),
            .init(id: "power", title: "防休眠待机", stateText: awake ? "已开启" : "未开启", tone: awake ? "green" : "secondary", tip: !pluggedIn ? "接电后可开启" : nil),
            .init(id: "localTrial", title: "同网最近试连", stateText: eval.localResult?.state == .passed ? "通过" : eval.localResult?.state == .failed ? "失败" : "未测", tone: eval.localResult?.state == .passed ? "green" : eval.localResult?.state == .failed ? "red" : "secondary", tip: eval.localResult.map { "\($0.date.formatted(date: .abbreviated, time: .shortened)) · \($0.summary)" } ?? "尚未试连"),
            .init(id: "remoteTrial", title: "跨网最近试连", stateText: eval.remoteResult?.state == .passed ? "通过" : eval.remoteResult?.state == .failed ? "失败" : "未测", tone: eval.remoteResult?.state == .passed ? "green" : eval.remoteResult?.state == .failed ? "red" : "secondary", tip: eval.remoteResult.map { "\($0.date.formatted(date: .abbreviated, time: .shortened)) · \($0.summary)" } ?? "尚未试连")
        ]

        let detailTime = (eval.issues.isEmpty ? eval.localResult?.date : departureCheckedAt)?.formatted(date: .abbreviated, time: .shortened) ?? "尚未试连"
        return RemoteDepartureDTO(
            selectedPeerID: peerID,
            overviewTitle: eval.overviewTitle,
            summaryText: eval.summaryText,
            detailTimestampText: detailTime,
            needsAttention: !eval.issues.isEmpty,
            issues: issues,
            powerWarning: eval.powerWarning,
            powerTipText: pluggedIn ? "Mac 闲置后可能会休眠，外出长连建议开启待机" : "不影响当前连接，接通电源后可开启防休眠",
            localStatusText: nearbyBadge.0,
            localStatusTone: nearbyBadge.1,
            localResult: trialDTO(eval.localResult, external: false),
            localLiveRoute: liveRoute(external: false),
            remoteStatusText: remoteBadge.0,
            remoteStatusTone: remoteBadge.1,
            remoteResult: trialDTO(eval.remoteResult, external: true),
            remoteLiveRoute: liveRoute(external: true),
            wideAvailable: wideAvailable,
            wideAllowed: wideAllowed,
            statusRows: statusRows
        )
    }
}
