import Foundation
import LocalAuthentication
import Network
import Combine
import CryptoKit
@preconcurrency import WebRTC
#if os(macOS)
import AppKit
import SystemConfiguration
#else
import UIKit
#endif

struct RemoteEvent: Codable {
    enum Kind: String, Codable {
        case viewerState, request, grant, revoke, release, heartbeat, move, button, scroll, key, text, bind, bound, denied, worker
        case boardKeys, boardRefresh, boardRun, quickSearch, searchRegion
        case applicationList, openDocumentApp, presentationAction, desktopAction, openLaunchpad
        case pairOffer, pairReceipt, pairResult
        case videoQualityReady, videoQuality, videoQualityApplied
    }
    let kind: Kind
    var epoch: UInt64 = 0
    var sequence: UInt64 = 0
    var x = 0.0
    var y = 0.0
    var code: UInt16 = 0
    var down = false
    var value = ""
    var identity: Data?
    var applications: [RemoteApplication]?
    var bindings: [RemoteBoardKey]?
    var region: CGRect?

    static let motionPacketTag: UInt8 = 0xFD
    static let motionPacketBytes = 25

    func encodeMotionBinary() -> Data? {
        guard kind == .move, x.isFinite, y.isFinite else { return nil }
        var data = Data(capacity: Self.motionPacketBytes)
        data.append(Self.motionPacketTag)
        withUnsafeBytes(of: epoch.bigEndian) { data.append(contentsOf: $0) }
        withUnsafeBytes(of: sequence.bigEndian) { data.append(contentsOf: $0) }
        let fx = Float(x), fy = Float(y)
        withUnsafeBytes(of: fx.bitPattern.bigEndian) { data.append(contentsOf: $0) }
        withUnsafeBytes(of: fy.bitPattern.bigEndian) { data.append(contentsOf: $0) }
        return data
    }

    static func decodeMotionBinary(_ data: Data) -> RemoteEvent? {
        guard data.count == motionPacketBytes, data.first == motionPacketTag else { return nil }
        let base = data.startIndex
        func readUInt64(_ offset: Int) -> UInt64 {
            var value: UInt64 = 0
            for i in 0..<8 { value = (value << 8) | UInt64(data[base + offset + i]) }
            return value
        }
        func readFloat(_ offset: Int) -> Float {
            var bits: UInt32 = 0
            for i in 0..<4 { bits = (bits << 8) | UInt32(data[base + offset + i]) }
            return Float(bitPattern: bits)
        }
        let epoch = readUInt64(1)
        let sequence = readUInt64(9)
        let x = readFloat(17)
        let y = readFloat(21)
        guard x.isFinite, y.isFinite else { return nil }
        return RemoteEvent(kind: .move, epoch: epoch, sequence: sequence, x: Double(x), y: Double(y))
    }
}

@MainActor
final class RemoteLink: Identifiable {
    let id: UInt64
    var uuid: UUID?
    var attemptID: UInt64 = 0
    var timing = RemoteFrameTiming()
    var challenge: Data?
    var authentication: LAContext?
    var verified = false
    var wan = false
    var automatic: DeviceAccess?
    var usingWorker = false
    var triedCloud = false
    var triedWorker = false
    var triedEndpointHosts: Set<String> = []
    var refreshedEndpoints = false
    var fallbackDevice: SavedRemote?
    let pipe = SignalPipe()
    let transfer = RemoteTransfer()
    var peer: RemotePeer?
    var name: String
    var receivedName = false
    var route = "正在协商"
    var routeDetail = ""
    var recordedTrial = false
    let cloudID: String?
    var approved = false
    var connected = false
    var historyID: UUID?
    var requesting = false
    var localDesktopConsent = false
    var beganControl = false
    var suspended = false
    var videoPaused = false
    var iconTask: Task<Void, Never>?
    var panelDeadline: ContinuousClock.Instant?
    var applicationTask: Task<Void,Never>?
    var advertisedKeys: [RemoteBoardKey] = []
    var allowedApplications = Set<String>()
    let pairing = FirstPairing()
    var binding: Data?
    var saving = false
    var epoch: UInt64 = 0
    var sequence: UInt64 = 0
    var pending: [SignalPacket] = []
    var deadline: Task<Void,Never>?
    var accessDeadline: Task<Void,Never>?
    var savingTask: Task<Void,Never>?
    var discovery: AnyCancellable?
    #if os(macOS)
    var motion = RemoteMotionBuffer()
    var motionScheduled = false
    #endif
    private var qualityWork: Task<Void, Never>?
    init(id: UInt64, name: String, cloudID: String?) {
        self.id = id
        self.name = name
        self.cloudID = cloudID
    }
    func close() {
        pairing.cancel()
        #if os(macOS)
        motion = RemoteMotionBuffer()
        #endif
        qualityWork?.cancel()
        qualityWork = nil
        discovery?.cancel()
        discovery = nil
        deadline?.cancel()
        accessDeadline?.cancel()
        savingTask?.cancel()
        authentication?.invalidate()
        applicationTask?.cancel()
        iconTask?.cancel()
        transfer.cancel()
        if let peer, peer.keepsSignaling {
            Task { [pipe] in
                await peer.releaseRelay()
                peer.close()
                pipe.close()
            }
        } else {
            pipe.close()
            peer?.close()
        }
        peer = nil
        connected = false
    }
    @discardableResult func send(_ value: RemoteEvent) -> Bool {
        guard let bytes = try? JSONEncoder().encode(value), bytes.count <= 4096 else { return false }
        return peer?.send(bytes) == true
    }

    // Coalesce rapid changes into one encoder update. This uses no input epoch
    // and acknowledges the request only after the sender accepted its bitrate.
    func setVideoQuality(_ request: RemoteEvent, applied: @escaping @MainActor () -> Void = {}) {
        guard approved, connected, let peer, request.kind == .videoQuality,
              let base = RemoteVideoQuality(rawValue: Int(request.code)), base != .detail else { return }
        let quality: RemoteVideoQuality = request.down && base == .p1080 ? .detail : base
        let reqFPS = Int32(request.value).map { max(Int32(30), min(Int32(120), $0)) } ?? 60
        qualityWork?.cancel()
        qualityWork = Task { [weak self, weak peer] in
            do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
            guard let self, let peer, self.peer === peer, self.connected, self.approved,
                  peer.applyVideoQuality(quality, frameRate: reqFPS) else { return }
            applied()
            let reportedCode: UInt16 = peer.quality == .detail ? 1080 : UInt16(peer.quality.rawValue)
            self.send(.init(kind: .videoQualityApplied, sequence: request.sequence,
                            code: reportedCode, value: String(peer.appliedFrameRate)))
        }
    }
}

@MainActor
final class RemoteSession: ObservableObject {
    @Published var nearby: [RemoteDevice] = []
    @Published var status = ""
    @Published var videoTrack: RTCVideoTrack?
    @Published private(set) var confirmedVideoQuality: RemoteVideoQuality?
    @Published private(set) var confirmedVideoFPS: Int?
    @Published var videoQuality: RemoteVideoQuality {
        didSet {
            guard oldValue != videoQuality else { return }
            videoPreferences?.set(videoQuality.rawValue, forKey: RemoteVideoQuality.preferenceKey)
            confirmedVideoQuality = nil
            requestVideoQuality()
        }
    }
    @Published var videoFrameRate: RemoteVideoFrameRate {
        didSet {
            guard oldValue != videoFrameRate else { return }
            videoPreferences?.set(videoFrameRate.rawValue, forKey: RemoteVideoFrameRate.preferenceKey)
            confirmedVideoFPS = nil
            requestVideoQuality()
        }
    }
    private let videoPreferences: UserDefaults?
    private var qualityRevision: UInt64 = 0
    @Published var connected = false
    @Published var searchRegion: CGRect?
    #if os(iOS)
    @Published var boardIcons = [String: UIImage]()
    #endif
    @Published var boardKeys: [RemoteBoardKey] = [] {
        didSet {
            #if os(iOS)
            boardIcons.removeAll()
            #endif
        }
    }
    @Published var applications: [RemoteApplication] = []
    @Published var connecting = false
    @Published var controlling = false
    @Published var desktopControl = false
    @Published var padOnly = false { didSet { if oldValue != padOnly { publishViewerState() } } }
    private(set) var suspended = false
    private var resumeDevice: String?

    static func cleanName(_ raw: String) -> String? {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.utf8.count <= 128, !value.unicodeScalars.contains(where: {
            CharacterSet.controlCharacters.contains($0) || $0.properties.isBidiControl ||
            $0.properties.generalCategory == .lineSeparator || $0.properties.generalCategory == .paragraphSeparator
        }) else { return nil }
        return String(value.prefix(32))
    }

    static var localDeviceName: String {
        #if os(macOS)
        return cleanName(SCDynamicStoreCopyComputerName(nil, nil) as String? ?? "") ?? "Mac"
        #else
        let device = UIDevice.current
        if let custom = cleanName(UserDefaults.standard.string(forKey: "remote.deviceName") ?? "") { return custom }
        if let name = cleanName(device.name), name != device.model { return name }
        var info = utsname()
        uname(&info)
        let model = withUnsafeBytes(of: info.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        if model == "iPhone19,7" { return "iPhone 18 Pro Max" }
        return device.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
        #endif
    }

    // A display label never identifies a peer or participates in permission decisions.
    func receiveDeviceName(_ raw: String, from link: RemoteLink) {
        guard active(link), link.connected, link.approved, !link.receivedName,
              let name = Self.cleanName(raw) else { return }
        link.receivedName = true
        link.name = name
        objectWillChange.send()
        guard link.verified, let peer = known(link), peer.name != name else { return }
        Task { [weak self, pairingVault] in
            guard (try? await pairingVault.updateName(of: peer, to: name)) == true, let self,
                  let index = self.savedPeers.firstIndex(where: { $0.id == peer.id && $0.host == peer.host &&
                      $0.signingPublic == peer.signingPublic && $0.remotePublic == peer.remotePublic }) else { return }
            self.savedPeers[index].name = name
        }
    }

    func publishViewerState() {
        guard let link = viewer, link.connected else { return }
        link.send(.init(kind: .viewerState, code: suspended ? 2 : padOnly ? 1 : 0, value: Self.localDeviceName))
    }

    func suspendViewer() {
        guard !hosting, !suspended, let link = viewer, link.connected else { return }
        releaseAll()
        suspended = true
        resumeDevice = link.cloudID ?? link.pairing.channel
        recovery.cancel()
        publishViewerState()
    }

    func resumeViewer() {
        guard suspended else { return }
        suspended = false
        defer { resumeDevice = nil }
        if let link = viewer, link.connected {
            publishViewerState()
            requestVideoQuality()
            if let peer = known(link) { recovery.watch(session: self, link: link, device: peer) }
        } else if links.isEmpty, let id = resumeDevice,
                  let peer = savedPeers.first(where: { !$0.host && $0.id == id && $0.pendingReceipt == nil }) {
            connectCloud(peer, userInitiated: false)
        }
    }
    @Published var route = ""
    let shortCode = RemoteShortCode()
    var quickWork: Task<Void, Never>?
    @Published var shortPIN = ""
    @Published var pairingResult: PairingResult?
    @Published var pairingCode = ""
    @Published var transferStatus = ""
    @Published var savedPeers: [SavedRemote] = []
    @Published var links: [RemoteLink] = []
    @Published var hosting = false
    var viewer: RemoteLink? { hosting ? nil : links.first }
    var authority = ob_remote_create()
    private var nextID: UInt64 = 0
    private var browser: NWBrowser?
    #if !REMOTE_POLICY_TESTS && !REMOTE_EPHEMERAL_VAULT && !ONEBOARD_REMOTE_UI_TESTS
    private nonisolated(unsafe) var pathMonitor: NWPathMonitor?
    private var currentPath: NWPath?
    #endif
    private var poll: Task<Void,Never>?
    #if REMOTE_POLICY_TESTS || REMOTE_EPHEMERAL_VAULT
    let pairingVault = RemoteVault()
    #else
    let pairingVault = RemoteVault.shared
    #endif
    var vaultTask: Task<Void,Never>?
    let recovery = RemoteRecovery()
    let wake = RemoteWake()
    var frames: RemoteFrames?
    var relayAuthorization: RelayCoordinator.Authorization?
    #if os(macOS)
    @Published var waiting = false
    @Published var history = [AccessRecord]()
    var standby = [String:NWListener]()
    var waitingTask: Task<Void,Never>?
    var standbyWork = [String:Task<Void,Never>]()
    @Published var accessWork: Task<Void,Never>?
    var revokeRegistration: ((SavedRemote) async throws -> Bool)?
    private var revocations = [String:Task<Void,Never>]()
    let power = RemotePowerLease()
    var powerOwner: String?
    let capture = RemoteMacCapture()
    let privacyCurtain = RemotePrivacyCurtain()
    let input = RemoteMacInput()
    var display: CGDirectDisplayID?
    var listener: NWListener?
    var inviteExpiry: Task<Void,Never>?
    var grantTask: Task<Void,Never>?
    var receiving: UInt64?
    @Published var controller: UInt64?
    @Published var invitation = ""
    @Published var expires: Date?
    @Published var granting: UInt64?
    #endif

    init(videoPreferences: UserDefaults? = RemoteVideoQuality.preferences) {
        self.videoPreferences = videoPreferences
        let quality = videoPreferences?.integer(forKey: RemoteVideoQuality.preferenceKey) ?? 0
        videoQuality = RemoteVideoQuality(rawValue: quality) ?? .p1080
        let frameRate = videoPreferences?.integer(forKey: RemoteVideoFrameRate.preferenceKey) ?? 0
        videoFrameRate = RemoteVideoFrameRate(rawValue: frameRate) ?? .fps60
        #if os(macOS)
        history = AccessRecord.load()
        capture.onExclusionUpdated = { [weak self] in
            self?.syncPrivacyCurtain()
        }
        privacyCurtain.onLocalDismiss = {
            NSApp?.activate(ignoringOtherApps: true)
            NSApp?.windows.first(where: { $0.canBecomeMain })?.makeKeyAndOrderFront(nil)
        }
        #endif
        if Bundle.main.bundleIdentifier != nil {
            reloadPeers()
            #if !REMOTE_POLICY_TESTS && !REMOTE_EPHEMERAL_VAULT && !ONEBOARD_REMOTE_UI_TESTS
            let monitor = NWPathMonitor()
            monitor.pathUpdateHandler = { [weak self] path in
                DispatchQueue.main.async {
                    self?.currentPath = path
                }
            }
            pathMonitor = monitor
            monitor.start(queue: .main)
            #endif
        }
    }
    deinit {
        #if !REMOTE_POLICY_TESTS && !REMOTE_EPHEMERAL_VAULT && !ONEBOARD_REMOTE_UI_TESTS
        pathMonitor?.cancel()
        #endif
        ob_remote_destroy(authority)
    }

    private var zoomDetail = false
    private var requestedQuality: RemoteVideoQuality {
        if zoomDetail && videoQuality.rank < RemoteVideoQuality.p1080.rank { return .p1080 }
        return videoQuality
    }
    func setZoomDetail(_ active: Bool) {
        guard active != zoomDetail else { return }
        zoomDetail = active
        requestVideoQuality()
    }

    private func requestVideoQuality() {
        guard let link = viewer, link.approved, link.connected else { return }
        qualityRevision &+= 1
        link.send(.init(kind: .videoQuality, sequence: qualityRevision,
                        code: UInt16(requestedQuality.rawValue), down: zoomDetail,
                        value: String(videoFrameRate.rawValue)))
    }

    func refreshDetail() {
        #if os(macOS)
        let viewers = links.filter { $0.approved && $0.connected && !$0.videoPaused }
        let quality = viewers.compactMap { $0.peer?.quality }.max(by: { $0.rank < $1.rank }) ?? .p1080
        let maxFPS = viewers.compactMap { $0.peer?.appliedFrameRate }.max() ?? 60
        capture.setCaptureProfile(quality: quality, maxFPS: maxFPS)
        #endif
    }

    private func handleVideoQuality(_ event: RemoteEvent, _ link: RemoteLink) {
        guard active(link), link.approved, link.connected else { return }
        if hosting {
            #if os(macOS)
            guard link.automatic == nil || permitted(link, 1) else { return }
            #endif
            if event.kind == .videoQuality { offerPairing(link) }
            link.setVideoQuality(event) { [weak self] in
                self?.refreshDetail()
            }
        } else if event.kind == .videoQualityReady {
            receiveDeviceName(event.value, from: link)
            publishViewerState()
            requestVideoQuality()
        } else if event.kind == .videoQualityApplied, event.sequence == qualityRevision,
                  let applied = RemoteVideoQuality(rawValue: Int(event.code)), applied.rank <= requestedQuality.rank {
            confirmedVideoQuality = applied
            if let fps = Int(event.value), (15...120).contains(fps) {
                confirmedVideoFPS = fps
            }
        }
    }

    func reloadPeers() {
        vaultTask?.cancel()
        vaultTask = Task { [weak self,pairingVault] in
            guard let list = try? await pairingVault.list(), !Task.isCancelled else { return }
            self?.savedPeers = list
        }
    }
    func forget(_ peer: SavedRemote) {
        #if os(macOS)
        cancelStandby(peer.id)
        if powerOwner == peer.id { stopPowerLease() }
        #endif
        savedPeers.removeAll { $0.id == peer.id }
        for link in links where link.cloudID == peer.id || link.pairing.matches(peer) { remove(link, "已断开配对设备") }
        vaultTask?.cancel()
        #if os(macOS)
        if peer.host {
            guard revocations[peer.id] == nil else { return }
            revocations[peer.id] = Task { [weak self,pairingVault] in
                defer { self?.revocations[peer.id] = nil }
                do {
                    _ = try await pairingVault.update(peer.id,access:nil)
                    if peer.worker != nil {
                        guard let revoke = self?.revokeRegistration, try await revoke(peer) else {
                            throw MailboxFailure.authRequired
                        }
                    }
                    _ = try await pairingVault.forget(peer)
                    self?.status = "已撤销设备"
                } catch {
                    self?.status = "本机连接已停止，撤销未完成，请重试。"
                    self?.pauseStandby()
                    self?.reloadPeers()
                }
            }
            return
        }
        #endif
        vaultTask = Task { [weak self,pairingVault] in
            do { self?.savedPeers = try await pairingVault.forget(peer) }
            catch { self?.status = "无法更新钥匙串"; self?.reloadPeers() }
        }
    }
    func ensureQuickBrowser() { if browser == nil { browse() } }
    func browse() {
        guard !hosting, !connecting, !connected else { return }
        browser?.cancel()
        nearby = []
        #if ONEBOARD_REMOTE_UI_TESTS && os(iOS)
        MobileTestEndpoints.discover(self)
        #else
        let browser = NWBrowser(for: .bonjour(type: "_ob-remote._tcp", domain: nil), using: .tcp)
        self.browser = browser
        browser.stateUpdateHandler = { [weak self, weak browser] state in
            DispatchQueue.main.async {
                guard let self, let browser, self.browser === browser else { return }
                switch state {
                case .failed, .waiting: self.status = "无法查找设备，请检查本地网络权限和 Wi-Fi。"
                default: break
                }
            }
        }
        browser.browseResultsChangedHandler = { [weak self, weak browser] results,_ in
            DispatchQueue.main.async {
                guard let self, let browser, self.browser === browser else { return }
                self.nearby = results.prefix(32).compactMap { result -> RemoteDevice? in
                    guard case .service(let name,_,_,_) = result.endpoint else { return nil }
                    return RemoteDevice(id: String(describing: result.endpoint), name: name, endpoint: result.endpoint)
                }.sorted { $0.name < $1.name }
            }
        }
        browser.start(queue: .main)
        #endif
    }
    func stopBrowsing() {
        browser?.cancel()
        browser = nil
        nearby = []
    }
    func connect(_ device: RemoteDevice) {
        guard let material = PairingMaterial(pairingCode) else { status = "请输入 Mac 上的配对码"; return }
        guard let link = newViewer(name: device.name, cloudID: nil) else { return }
        stopBrowsing()
        link.pipe.start(NWConnection(to: device.endpoint, using: material.parameters()))
    }
    static var hasCrossNetworkSignaling: Bool {
        CloudMailbox.isConfigured || WorkerTransport.defaultEndpoint != nil
    }

    static func allowsCrossNetwork(_ access: DeviceAccess?,
                                   builtInAvailable: Bool = WorkerTransport.defaultEndpoint != nil) -> Bool {
        guard let access, access.live else { return false }
        return access.wideArea || builtInAvailable
    }

    static func shouldPreferDirectWAN(usesWifi: Bool,
                                      usesWired: Bool,
                                      usesCellular: Bool,
                                      hasCrossNetwork: Bool) -> Bool {
        hasCrossNetwork && usesCellular && !usesWifi && !usesWired
    }

    func resolvedWorkerURL(for device: SavedRemote) -> URL? {
        device.worker ?? WorkerTransport.defaultEndpoint
    }

    func nextBuiltInWorkerURL(excluding tried: Set<String>) -> URL? {
        #if REMOTE_POLICY_TESTS || REMOTE_EPHEMERAL_VAULT || ONEBOARD_REMOTE_UI_TESTS
        return nil
        #else
        for host in SignalingEndpointResolver.shared.activeHosts where !tried.contains(host) {
            if let url = URL(string: "https://" + host) {
                return url
            }
        }
        return nil
        #endif
    }

    func connectCloud(_ device: SavedRemote, userInitiated: Bool = true) {
        guard !device.host, !hosting, links.isEmpty else { return }
        let canUseWAN = CloudMailbox.isConfigured || resolvedWorkerURL(for: device) != nil
        #if !REMOTE_POLICY_TESTS && !REMOTE_EPHEMERAL_VAULT && !ONEBOARD_REMOTE_UI_TESTS
        if let path = currentPath,
           Self.shouldPreferDirectWAN(usesWifi: path.usesInterfaceType(.wifi),
                                      usesWired: path.usesInterfaceType(.wiredEthernet),
                                      usesCellular: path.usesInterfaceType(.cellular),
                                      hasCrossNetwork: canUseWAN) {
            stopBrowsing()
            guard let link = newViewer(name: device.name, cloudID: device.id) else { return }
            startCloud(link, device: device)
            return
        }
        #endif
        if browser == nil { browse() }
        let waking = userInitiated && savedPeers.contains(where: {
            $0.id == device.id && $0.wakeOnDemand == true && !$0.host
        }) && wake.attempt(device)
        locateSaved(device, timeout: waking ? .seconds(6) : .seconds(3)) { [weak self] link, endpoint in
            guard let self else { return }
            self.wake.cancel()
            if let endpoint {
                self.startCloud(link,device:device,local:endpoint)
            } else if canUseWAN {
                self.startCloud(link,device:device)
            } else {
                self.remove(link, "没有找到已配对的 Mac，请确认它正在同网待命。")
                self.browse()
            }
        }
    }

    // Bonjour can deliver its first batch after a cold launch or a return from
    // background. A name match only selects transport; the peer still proves its identity.
    func locateSaved(_ device: SavedRemote, timeout: DispatchQueue.SchedulerTimeType.Stride = .seconds(3),
                     resolved: @escaping (RemoteLink, NWEndpoint?) -> Void) {
        guard !device.host, let link = newViewer(name: device.name, cloudID: device.id) else { return }
        link.discovery = $nearby
            .compactMap { devices in devices.first { $0.name == device.serviceName }?.endpoint }
            .first()
            .timeout(timeout, scheduler: DispatchQueue.main)
            .map { Optional($0) }
            .replaceEmpty(with: nil)
            // @Published emits in willSet. Finish on the next turn before clearing nearby.
            .receive(on: DispatchQueue.main)
            .sink { [weak self, weak link] endpoint in
                guard let self, let link, self.viewer === link, link.discovery != nil else { return }
                link.discovery = nil
                self.stopBrowsing()
                resolved(link, endpoint)
            }
    }
    func startCloud(_ link: RemoteLink, device: SavedRemote, local: NWEndpoint? = nil) {
        link.savingTask = Task { [weak self,weak link,pairingVault] in
            do {
                let material = try await pairingVault.material(for: device)
                guard let self, let link, self.active(link), !Task.isCancelled else { return }
                if let local {
                    link.fallbackDevice = device
                    link.pipe.start(NWConnection(to:local,using:material.parameters()))
                    return
                }
                link.wan = true
                link.fallbackDevice = device
                let workerURL = self.resolvedWorkerURL(for: device)
                let route = Self.nextCrossNetworkTransport(
                    cloudConfigured: CloudMailbox.isConfigured,
                    hasWorker: workerURL != nil,
                    triedCloud: link.triedCloud,
                    triedWorker: link.triedWorker,
                    declinedOrRevoked: false
                )
                if route == .cloud {
                    link.triedCloud = true
                    link.usingWorker = false
                    link.pipe.startCloud(material, host: self.hosting)
                } else if route == .worker, let url = workerURL {
                    let targetURL: URL
                    if device.worker == nil {
                        Task { _ = await SignalingEndpointResolver.shared.refreshIfNeeded(force: false) }
                        targetURL = self.nextBuiltInWorkerURL(excluding: link.triedEndpointHosts) ?? url
                    } else {
                        targetURL = url
                    }
                    let key = try await pairingVault.identity().signer
                    guard self.active(link), !Task.isCancelled else { return }
                    link.triedWorker = true
                    link.usingWorker = true
                    if device.worker == nil, let host = targetURL.host?.lowercased() {
                        link.triedEndpointHosts.insert(host)
                    }
                    link.pipe.startCloud(material, host: self.hosting, worker: (targetURL, key, device.signingPublic))
                } else {
                    self.remove(link, Self.classifyTransportFailure(wan: true, usingWorker: link.usingWorker,
                                                                   approved: false, message: ""))
                }
            } catch {
                if let link { self?.remove(link, "设备身份不可用，请重新同网配对。") }
            }
        }
    }
    private func newViewer(name: String, cloudID: String?) -> RemoteLink? {
        guard !hosting, links.isEmpty else { return nil }
        connecting = true
        pairingCode = ""
        status = "正在验证设备"
        let link = add(name: name, cloudID: cloudID)
        let id = UUID()
        link.uuid = id
        link.pipe.opened = { [weak self,weak link] in
            guard let self, let link, self.active(link) else { return }
            #if os(macOS)
            let name = "Mac"
            #else
            let name = Self.localDeviceName
            #endif
            self.status = "等待 Mac 确认共享"
            self.sendInvitation(link, session: id, name: name)
        }
        return link
    }

    func add(name: String, cloudID: String?) -> RemoteLink {
        if !hosting { recovery.cancel(); pairingResult = nil }
        nextID += 1
        let link = RemoteLink(id: nextID, name: name, cloudID: cloudID)
        link.attemptID = nextID
        link.timing.begin(attemptID: link.attemptID, hosting: hosting)
        links.append(link)
        link.pipe.received = { [weak self,weak link] packet in
            if let link, self?.active(link) == true { self?.receive(packet, link) }
        }
        link.pipe.failed = { [weak self,weak link] kind, message in
            guard let self, let link, !link.connected else { return }
            // The other side can open both channels and close TLS before our
            // video track or channel callbacks arrive. Keep waiting for WebRTC.
            if kind == .transportClosed, link.approved, !link.wan,
               link.peer?.canFinishWithoutSignaling == true { return }
            if !link.wan, !link.approved, let device = link.fallbackDevice,
               Self.nextCrossNetworkTransport(
                   cloudConfigured: CloudMailbox.isConfigured,
                   hasWorker: self.resolvedWorkerURL(for: device) != nil,
                   triedCloud: link.triedCloud,
                   triedWorker: link.triedWorker,
                   declinedOrRevoked: false
               ) != nil {
                self.status = "同网未连通，正在切换跨网直连…"
                self.deadline(link, seconds: 90)
                self.startCloud(link, device: device)
                return
            }
            if link.wan, !link.approved, link.usingWorker,
               let device = link.fallbackDevice, device.worker == nil,
               message != MailboxFailure.revoked.rawValue {
                if self.nextBuiltInWorkerURL(excluding: link.triedEndpointHosts) != nil {
                    self.status = "主信令入口不可用，正在切换备用入口…"
                    link.triedWorker = false
                    self.startCloud(link, device: device)
                    return
                }
                if !link.refreshedEndpoints {
                    link.refreshedEndpoints = true
                    self.status = "正在刷新远程信令入口…"
                    Task { [weak self, weak link] in
                        _ = await SignalingEndpointResolver.shared.refreshIfNeeded(force: true)
                        guard let self, let link, self.active(link), !link.connected, !link.approved else { return }
                        if self.nextBuiltInWorkerURL(excluding: link.triedEndpointHosts) != nil {
                            self.status = "已更新信令入口，正在重连…"
                            link.triedWorker = false
                            self.startCloud(link, device: device)
                        } else {
                            let reason = Self.classifyTransportFailure(
                                wan: link.wan,
                                usingWorker: link.usingWorker,
                                approved: link.approved,
                                message: message
                            )
                            self.remove(link, reason)
                        }
                    }
                    return
                }
            }
            if link.wan, !link.approved, let device = link.fallbackDevice,
               let backup = Self.nextCrossNetworkTransport(
                   cloudConfigured: CloudMailbox.isConfigured,
                   hasWorker: self.resolvedWorkerURL(for: device) != nil,
                   triedCloud: link.triedCloud,
                   triedWorker: link.triedWorker,
                   declinedOrRevoked: false
               ) {
                self.status = backup == .worker ? "主邀请不可用，正在切换备用服务…" : "正在切换跨网邀请服务…"
                self.startCloud(link, device: device)
                return
            }
            let reason = Self.classifyTransportFailure(
                wan: link.wan,
                usingWorker: link.usingWorker,
                approved: link.approved,
                message: message
            )
            self.remove(link, reason)
        }
        deadline(link, seconds: hosting && cloudID != nil ? 600 : 90)
        return link
    }
    func active(_ link: RemoteLink) -> Bool { links.contains { $0 === link } }
    func deadline(_ link: RemoteLink, seconds: Int) {
        link.deadline?.cancel()
        link.deadline = Task { [weak self,weak link] in
            try? await Task.sleep(for: .seconds(seconds))
            if !Task.isCancelled, let link { self?.remove(link,"邀请已到期，请重新连接。") }
        }
    }
    @discardableResult func event(_ op: Int, _ link: RemoteLink? = nil, _ message: RemoteEvent? = nil) -> Int64 {
        let time = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) / 1_000_000
        let result = ob_remote_event(authority, UInt32(op), link?.id ?? 0, message?.epoch ?? 0,
                                     message?.sequence ?? 0, message?.kind == .move ? 1 : (message?.kind == .openDocumentApp ? 2 : 0), time)
        #if os(macOS)
        // Only a heartbeat timeout during an explicit background pause can resume.
        // Manual revocation, lock and access changes must never re-arm control.
        if result == 2, op == OB_REMOTE_POLL,
           let paused = links.first(where: { $0.id == controller && $0.suspended }) {
            paused.beganControl = false
        }
        if result == -2 || (result == 2 && op != OB_REMOTE_GRANT_CONTROL) { releaseControl() }
        #endif
        return result
    }
    private func receive(_ packet: SignalPacket, _ link: RemoteLink) {
        let now = UInt64(Date().timeIntervalSince1970 * 1000)
        let halves = packet.halves
        let bytes = UInt32((try? JSONEncoder().encode(packet).count) ?? 0)
        if packet.kind == .binding { proveIdentity(packet,link); return }
        #if os(macOS)
        if hosting, packet.kind == .receipt { validateAccess(packet,link); return }
        #endif
        if hosting, packet.kind == .invite, link.uuid == nil {
            guard ob_remote_invitation_v1(authority, halves.0, halves.1, bytes, packet.expires, now) == 1 else { return }
            link.uuid = packet.session
            if link.cloudID == nil {
                link.name = Self.cleanName(packet.value) ?? "移动设备"
                link.pairing.identify(packet.pairingKey)
                link.pairing.supportsCloud = packet.supportsCloud == true
            }
            deadline(link, seconds: 75)
            #if os(macOS)
            if link.cloudID != nil {
                challenge(packet,link)
                return
            }
            endInvitation()
            NSApp?.requestUserAttention(.informationalRequest)
            #endif
            status = "有设备请求连接"
            objectWillChange.send()
            return
        }
        guard packet.session == link.uuid else { return }
        if packet.kind == .cancel {
            let declined = !hosting && !link.approved && packet.value == "declined"
            let unauthorized = !hosting && !link.approved && (packet.value == "revoked" || packet.value == "unauthorized")
            let message = Self.classifyCancelReason(declined: declined, unauthorized: unauthorized, wan: link.wan)
            remove(link, message)
            return
        }
        if !hosting, !link.approved, packet.kind == .accept {
            guard (link.cloudID == nil || link.verified), authorize(link) else { remove(link,"无法建立观看会话"); return }
            link.timing.mark(.approved, attemptID: link.attemptID)
            if let name = Self.cleanName(packet.value) { link.name = name }
            if link.cloudID == nil { link.pairing.decide(packet.pairingChoice) }
            startMedia(link)
            return
        }
        guard [.offer,.answer,.candidate,.relay].contains(packet.kind) else { return }
        if !link.approved {
            if !hosting, link.pending.count < 32 { link.pending.append(packet) }
            return
        }
        guard ob_remote_signal_v1(authority,link.id,packet.generation,halves.0,halves.1,bytes,
                                  packet.kind == .candidate ? 1 : 0,packet.expires,now) == 1 else { return }
        link.peer?.receive(packet)
    }
    enum CrossNetworkRoute: Equatable {
        case cloud, worker
    }

    static func nextCrossNetworkTransport(cloudConfigured: Bool,
                                          hasWorker: Bool,
                                          triedCloud: Bool,
                                          triedWorker: Bool,
                                          declinedOrRevoked: Bool) -> CrossNetworkRoute? {
        if declinedOrRevoked { return nil }
        // A CloudKit invitation must never switch providers after an account or service failure.
        if cloudConfigured || triedCloud { return triedCloud ? nil : .cloud }
        if hasWorker && !triedWorker { return .worker }
        return nil
    }

    static func classifyTransportFailure(wan: Bool, usingWorker: Bool, approved: Bool, message: String) -> String {
        if !wan {
            return message.isEmpty ? "同网连接失败，请确认两端在同一 Wi-Fi 并允许本地网络。" : "同网连接失败：\(message)"
        }
        if approved {
            return "跨网直连失败，当前网络可能限制点对点连接，请更换网络后重试。"
        }
        return usingWorker ? "个人邀请服务不可用，请核对服务与设备授权。" : "跨网邀请不可用，请检查 iCloud 和设备配对。"
    }

    static func classifyCancelReason(declined: Bool, unauthorized: Bool, wan: Bool) -> String {
        if unauthorized {
            return wan ? "设备未获准跨网连接或授权已撤销" : "设备授权已撤销，请重新配对"
        }
        if declined {
            return "Mac 已拒绝连接"
        }
        return "对方已取消连接"
    }

    #if os(macOS)
    func syncPrivacyCurtain() {
        let hasApproved = links.contains { $0.approved }
        if RemotePrivacyCurtain.isEnabled && hosting && hasApproved && !capture.excludesEngineWindows {
            capture.ensureEngineExclusionIfNeeded()
        }
        privacyCurtain.update(hosting: hosting,
                              hasApprovedViewer: hasApproved,
                              displayID: display,
                              excludesEngineWindows: capture.excludesEngineWindows)
    }

    func attachFrameTimingCallbacks(_ source: RemoteFrames, for link: RemoteLink) {
        let attempt = link.attemptID
        source.setFirstFrameCallbacks(onCaptured: { [weak self, weak link] in
            Task { @MainActor in
                guard let self, let link, self.active(link) else { return }
                link.timing.mark(.firstCapturedFrame, attemptID: attempt)
            }
        }, onEncoded: { [weak self, weak link] in
            Task { @MainActor in
                guard let self, let link, self.active(link) else { return }
                link.timing.mark(.firstEncodedFrame, attemptID: attempt)
                self.recordVerifiedTrialIfReady(link)
            }
        })
    }

    func recordVerifiedTrialIfReady(_ link: RemoteLink) {
        #if !REMOTE_EPHEMERAL_VAULT
        guard hosting, waiting, !link.recordedTrial, active(link),
              let peer = known(link), let access = peer.access, access.live,
              link.automatic == access, !link.wan || Self.allowsCrossNetwork(access),
              DepartureCheck.shouldAutoRecordPass(
                  verified: link.verified,
                  approved: link.approved,
                  connected: link.connected,
                  hasAutomaticGrant: link.automatic != nil,
                  hasEncodedFrame: link.timing.instant(for: .firstEncodedFrame) != nil,
                  route: link.route
              ) else { return }
        link.recordedTrial = true
        DepartureCheck.recordAutomaticPass(peerID: peer.id,
                                           issued: access.issued,
                                           external: link.wan,
                                           route: link.route)
        #endif
    }
    #endif

    func authorize(_ link: RemoteLink) -> Bool {
        guard active(link), !link.approved, link.uuid != nil, event(OB_REMOTE_ALLOW_VIEW,link) == 1,
              ob_remote_begin_ice_v1(authority,link.id,1) == 1 else { return false }
        link.approved = true
        #if os(macOS)
        RemoteAutoLock.cancelPendingLock()
        if hosting {
            capture.refreshHostVisibility()
            syncPrivacyCurtain()
        }
        #endif
        return true
    }
    func startMedia(_ link: RemoteLink) {
        guard let uuid = link.uuid, active(link), link.approved, link.peer == nil else { return }
        let peer = RemotePeer(id: uuid, host: hosting, wan: link.wan, usingWorker: link.usingWorker)
        link.peer = peer
        status = "正在建立加密直连"
        peer.signal = { [weak link] in link?.pipe.send($0) }
        peer.track = { [weak self] in self?.videoTrack = $0 }
        peer.failed = { [weak self,weak link] reason in if let link { self?.remove(link,reason) } }
        peer.onRoute = { [weak self,weak link] route in
            link?.route = route
            self?.route = route
            #if os(macOS)
            if let link { self?.recordVerifiedTrialIfReady(link) }
            #endif
        }
        peer.onRouteDetail = { [weak link] detail in
            link?.routeDetail = detail
        }
        peer.opened = { [weak self,weak link] in
            guard let self, let link, self.active(link) else { return }
            #if os(macOS)
            if link.automatic != nil && !self.permitted(link,1) { self.remove(link,"授权已失效"); return }
            #endif
            link.timing.mark(.connected, attemptID: link.attemptID)
            link.deadline?.cancel()
            link.connected = true
            self.connecting = false
            self.connected = true
            #if os(macOS)
            self.recordVerifiedTrialIfReady(link)
            #endif
            self.status = self.hosting ? "共享中，切换到其他应用即可显示画面。" : "已连接 · 仅观看"
            // Either side may open its channels first. The later callback will
            // trigger a request even if an early event was ignored by its peer.
            if self.hosting {
                self.refreshDetail()
                link.send(.init(kind: .videoQualityReady, value: Self.localDeviceName))
                self.offerPairing(link)
            } else {
                self.confirmedVideoQuality = nil
                self.confirmedVideoFPS = nil
                self.publishViewerState()
                self.requestVideoQuality()
            }
            self.startPairingTimeout(link)
            self.beginPolling()
            if !self.hosting, let device = self.known(link) {
                self.recovery.watch(session:self, link:link, device:device)
            }
            if link.peer?.keepsSignaling != true { link.pipe.close() }
            #if os(macOS)
            if self.hosting { self.recordSessionStart(link) }
            #endif
        }
        peer.onEvent = { [weak self,weak link] data in
            guard let self, let link, link.connected, data.count <= 4096 else { return }
            #if os(iOS)
            if data.first == 0xFE {
                guard self.viewer === link, self.controlling, self.desktopControl,
                      data.count == 10 + RemoteBoardKey.iconBytes,
                      data.dropFirst().prefix(8).reduce(UInt64(0), { ($0 << 8) | UInt64($1) }) == link.epoch,
                      self.boardKeys.indices.contains(Int(data[9])) else { return }
                let item = self.boardKeys[Int(data[9])]
                let side = RemoteBoardKey.iconSide
                guard item.visual.kind == "app", self.boardIcons[item.id] == nil,
                      let provider = CGDataProvider(data: Data(data.dropFirst(10)) as CFData),
                      let image = CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32,
                                          bytesPerRow: 4 * side, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                          provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
                else { return }
                self.boardIcons[item.id] = UIImage(cgImage: image)
                return
            }
            #endif
            if data.first == RemoteEvent.motionPacketTag {
                guard let move = RemoteEvent.decodeMotionBinary(data) else { return }
                self.handle(move, link)
                return
            }
            guard let message = try? JSONDecoder().decode(RemoteEvent.self, from: data) else { return }
            switch message.kind {
            case .pairOffer, .pairReceipt, .pairResult:
                self.receivePairing(message, link)
            case .videoQualityReady, .videoQuality, .videoQualityApplied:
                self.handleVideoQuality(message, link)
            default: self.handle(message, link)
            }
        }
        peer.onFile = { [weak link] data in
            if let link, link.connected { link.transfer.receive(data) }
        }
        link.transfer.send = { [weak peer] data in peer?.send(data, file: true) ?? false }
        link.transfer.buffered = { [weak peer] in peer?.buffered ?? .max }
        link.transfer.report = { [weak self] in self?.transferStatus = $0 }
        #if os(macOS)
        configureReceiver(link)
        #endif
        if hosting {
            link.pipe.send(SignalPacket(session: uuid, kind: .accept, value: Self.localDeviceName, pairingChoice: link.pairing.choice?.rawValue))
        }
        if let worker = link.pipe.worker {
            if let relayAuthorization {
                peer.configureRelay(mailbox: worker, authorization: relayAuthorization, beginICE: { [weak self, weak link] generation in
                    guard let self, let link, self.active(link) else { return false }
                    return ob_remote_begin_ice_v1(self.authority, link.id, generation) == 1
                }, willSwitch: { [weak self, weak link] in
                    guard let self, let link, self.active(link) else { return }
                    link.transfer.cancel()
                    self.releaseAll()
                    self.controlling = false
                    self.confirmedVideoQuality = nil
                    self.confirmedVideoFPS = nil
                    #if os(macOS)
                    if self.controller == link.id { self.revoke() }
                    #endif
                    self.status = "正在重新建立连接"
                })
            } else if link.wan {
                peer.configureSelfHostedRelay(mailbox: hosting ? worker : nil, config: nil, beginICE: { [weak self, weak link] generation in
                    guard let self, let link, self.active(link) else { return false }
                    return ob_remote_begin_ice_v1(self.authority, link.id, generation) == 1
                }, willSwitch: { [weak self, weak link] in
                    guard let self, let link, self.active(link) else { return }
                    link.transfer.cancel()
                    self.releaseAll()
                    self.controlling = false
                    self.confirmedVideoQuality = nil
                    self.confirmedVideoFPS = nil
                    #if os(macOS)
                    if self.controller == link.id { self.revoke() }
                    #endif
                    self.status = "正在切换备用中继"
                })
            }
        }
        peer.start(frames: frames)
        let pending = link.pending
        link.pending.removeAll()
        for packet in pending { receive(packet, link) }
    }

    func beginPolling() {
        guard poll == nil else { return }
        poll = Task { [weak self] in
            var tick = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                guard !Task.isCancelled, let self else { return }
                self.event(OB_REMOTE_POLL)
                #if os(macOS)
                self.enforceAccess()
                #endif
                tick += 1
                if tick.isMultiple(of: 3) { self.submit(RemoteEvent(kind: .heartbeat)) }
                if tick.isMultiple(of: 10) { self.links.forEach { $0.peer?.readRoute() } }
            }
        }
    }
    func remove(_ link: RemoteLink, _ reason: String) {
        guard active(link) else { return }
        link.timing.disconnect(attemptID: link.attemptID)
        if !hosting { wake.cancel(); recovery.disconnected(link) }
        if link.discovery != nil { stopBrowsing() }
        links.removeAll { $0 === link }
        refreshDetail()
        event(OB_REMOTE_REMOVE_PEER,link)
        #if os(macOS)
        if hosting { capture.refreshHostVisibility() }
        if hosting && link.connected { recordSessionEnd(link) }
        if granting == link.id { cancelGrant() }
        if receiving == link.id { receiving = nil; capture.setLocallyPaused(false) }
        if hosting && !links.contains(where: { $0.approved }) {
            privacyCurtain.hide()
            privacyCurtain.resetDismissal()
            capture.stop()
            display = nil
            frames = nil
        }
        if hosting && link.approved {
            let remaining = links.filter(\.approved).count
            RemoteAutoLock.triggerIfNeeded(
                wasApprovedHost: true,
                remainingApprovedLinks: remaining,
                lastRemoteInputAge: input.lastRemoteInputAge,
                hasActiveViewers: { [weak self] in
                    self?.links.contains(where: \.approved) == true
                }
            )
        }
        #endif
        link.close()
        connected = links.contains { $0.connected }
        if !connected {
            poll?.cancel()
            poll = nil
            controlling = false
            desktopControl = false
            connecting = false
            searchRegion = nil
            boardKeys = []
            applications = []
            videoTrack = nil
            confirmedVideoQuality = nil
            confirmedVideoFPS = nil
            route = ""
            transferStatus = ""
        }
        status = reason
    }
    func stop() {
        suspended = false
        resumeDevice = nil
        padOnly = false
        zoomDetail = false
        recovery.cancel()
        wake.cancel()
        cancelQuickConnect()
        pairingResult = nil
        stopBrowsing()
        #if os(macOS)
        pauseStandby()
        endInvitation()
        cancelGrant()
        privacyCurtain.hide()
        privacyCurtain.resetDismissal()
        capture.stop()
        input.revoke()
        display = nil
        receiving = nil
        #endif
        for link in links { remove(link,"") }
        event(OB_REMOTE_STOP)
        frames = nil
        relayAuthorization = nil
        hosting = false
        pairingCode = ""
        status = ""
    }
}
