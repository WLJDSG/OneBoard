import Foundation
import os
@preconcurrency import WebRTC

private final class PacketSlots: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    func reserve() -> Bool {
        lock.withLock {
            guard count < 128 else { return false }
            count += 1
            return true
        }
    }
    func release() { lock.withLock { count -= 1 } }
}

@MainActor
final class RemotePeer: NSObject {
    private static let log = Logger(subsystem: "com.oneboard.remote", category: "peer")

    static let factory: RTCPeerConnectionFactory = {
        RTCInitializeSSL()
        return RTCPeerConnectionFactory(encoderFactory: RemoteH264EncoderFactory(),
                                        decoderFactory: RemoteH264DecoderFactory())
    }()
    private let constraints = RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
    private let id: UUID
    private let host: Bool
    private let wan: Bool
    private let usingWorker: Bool
    var directICEServers: [String] {
        // Free public STUN enables IPv4 srflx hole punching on WAN (CloudKit and Worker)
        // while keeping LAN strictly local with no external lookup.
        wan ? ["stun:stun.cloudflare.com:3478"] : []
    }

    /// Anonymized ICE candidate pair summary containing only candidate types and address family.
    /// Never includes raw IP addresses, ports or hostnames.
    nonisolated static func candidateRouteSummary(localType: String?, remoteType: String?, localAddress: String?) -> String {
        let allowedTypes: Set<String> = ["host", "srflx", "prflx", "relay"]
        let local = localType.flatMap { allowedTypes.contains($0.lowercased()) ? $0.lowercased() : nil } ?? "unknown"
        let remote = remoteType.flatMap { allowedTypes.contains($0.lowercased()) ? $0.lowercased() : nil } ?? "unknown"
        let family: String
        if let localAddress, !localAddress.isEmpty {
            family = localAddress.contains(":") ? "IPv6" : "IPv4"
        } else {
            family = "未知地址族"
        }
        if local == "relay" || remote == "relay" {
            return "relay · \(family)"
        }
        return "\(local)/\(remote) · \(family)"
    }
    private nonisolated let slots = PacketSlots()
    private var connection: RTCPeerConnection?
    private var events: RTCDataChannel?
    private var files: RTCDataChannel?
    private var motion: RTCDataChannel?
    var hasMotionChannel: Bool { motion?.readyState == .open }
    private var early: [RTCIceCandidate] = []
    private var remoteSet = false
    private var setting = false
    private var ready = false
    private var sawTrack = false
    private var timeout: Task<Void,Never>?
    private var coordinator: RelayCoordinator?
    private var selfHostedCoordinator: SelfHostedRelayCoordinator?
    private var generation: UInt64 = 1
    private var source: RemoteFrames?
    private var output: RemoteFrames.Output?
    private var sender: RTCRtpSender?
    private(set) var smoothVideo = false
    private(set) var targetFrameRate: Int32 = 60
    private(set) var appliedFrameRate: Int32 = 60
    private(set) var quality = RemoteVideoQuality.p1080
    private(set) var videoBitrateLimit: Int?
    private var seededBWE = false
    var videoTransport: RemoteVideoTransport {
        usingGrant ? (usingSelfHostedRelay ? .selfHostedRelay : .managedRelay) : (wan ? .wanDirect : .lan)
    }
    private var usingGrant = false
    private var usingSelfHostedRelay = false
    private var transportLimit: Task<Void, Never>?
    private var disconnected: Task<Void, Never>?
    private var budgetStart = ContinuousClock.now
    private var eventBytes = 0
    var keepsSignaling: Bool {
        coordinator?.signalingNeeded == true || selfHostedCoordinator?.signalingNeeded == true
    }
    // After exchanging both session descriptions, LAN ICE can finish with
    // the candidates it already has. The original media deadline stays armed.
    var canFinishWithoutSignaling: Bool {
        guard !wan, !keepsSignaling, remoteSet, let connection else { return false }
        return connection.localDescription != nil && connection.remoteDescription != nil
    }
    var signal: (SignalPacket) -> Void = { _ in }
    var track: (RTCVideoTrack) -> Void = { _ in }
    var opened: () -> Void = {}
    var onEvent: (Data) -> Void = { _ in }
    var onFile: (Data) -> Void = { _ in }
    var onRoute: (String) -> Void = { _ in }
    var onRouteDetail: (String) -> Void = { _ in }
    var failed: (String) -> Void = { _ in }
    var buffered: UInt64 { files?.bufferedAmount ?? .max }

    init(id: UUID, host: Bool, wan: Bool, usingWorker: Bool = false) {
        self.id = id
        self.host = host
        self.wan = wan
        self.usingWorker = usingWorker
    }

    func configureRelay(mailbox: WorkerMailbox, authorization: RelayCoordinator.Authorization?,
                        beginICE: @escaping (UInt64) -> Bool, willSwitch: @escaping () -> Void) {
        guard wan, usingWorker, connection == nil, coordinator == nil, selfHostedCoordinator == nil,
              let authorization else { return }
        coordinator = RelayCoordinator(mailbox: mailbox, authorization: authorization, peer: self,
                                       session: id, host: host, beginICE: beginICE, willSwitch: willSwitch)
    }

    func configureSelfHostedRelay(mailbox: WorkerMailbox?,
                                  config: SelfHostedTurnConfig? = nil,
                                  beginICE: @escaping (UInt64) -> Bool,
                                  willSwitch: @escaping () -> Void) {
        guard wan, connection == nil, coordinator == nil, selfHostedCoordinator == nil else { return }
        selfHostedCoordinator = SelfHostedRelayCoordinator(
            mailbox: mailbox,
            config: config,
            peer: self,
            session: id,
            host: host,
            beginICE: beginICE,
            willSwitch: willSwitch
        )
    }

    func retryDirect() { coordinator?.retryDirect() }

    func releaseRelay() async {
        tearDownTransport()
        await coordinator?.release()
    }

    func relayStopped() { fail("无法确认中继授权或账户用量，连接已停止。") }
    func fallbackRelayFailed() { fail("跨网直连及备用中继均未连通，请检查两端网络后重试。") }

    // Detach this sender only. The shared source and other viewers remain live.
    func setVideoPaused(_ paused: Bool) {
        guard host, ready, let sender, let frames = source else { return }
        if paused, let output {
            sender.track = nil
            frames.detach(output)
            self.output = nil
        } else if !paused, output == nil, let feed = attachOutput(frames) {
            output = feed
            sender.track = Self.factory.videoTrack(with: feed.source, trackId: "display-" + UUID().uuidString)
            videoBitrateLimit = nil
            applyVideoQuality(quality)
        }
    }

    func start(frames: RemoteFrames?) {
        guard connection == nil, host == (frames != nil) else { return }
        source = frames
        startTransport(urls: nil, username: nil, credential: nil, expiresAt: nil, selfHosted: false)
    }

    func replaceTransport(generation: UInt64, grant: RelayLease.Grant?) {
        guard connection != nil, keepsSignaling || grant == nil, generation == self.generation + 1 else {
            relayStopped()
            return
        }
        tearDownTransport()
        self.generation = generation
        startTransport(urls: grant?.urls, username: grant?.username, credential: grant?.credential,
                       expiresAt: grant?.expiresAt, selfHosted: false)
    }

    func replaceTransport(generation: UInt64, selfHostedGrant: SelfHostedTurnGrant?) {
        guard connection != nil, generation == self.generation + 1 else {
            fallbackRelayFailed()
            return
        }
        tearDownTransport()
        self.generation = generation
        startTransport(urls: selfHostedGrant?.urls, username: selfHostedGrant?.username,
                       credential: selfHostedGrant?.credential, expiresAt: selfHostedGrant?.expiresAt,
                       selfHosted: selfHostedGrant != nil)
    }

    private func startTransport(urls: [String]?, username: String?, credential: String?,
                                expiresAt: Date?, selfHosted: Bool) {
        let config = RTCConfiguration()
        config.sdpSemantics = .unifiedPlan
        config.bundlePolicy = .maxBundle
        config.rtcpMuxPolicy = .require
        config.iceServers = directICEServers.map { RTCIceServer(urlStrings: [$0]) }
        let hasRelay = urls != nil && username != nil && credential != nil
        usingGrant = hasRelay
        usingSelfHostedRelay = hasRelay && selfHosted
        if let urls, let username, let credential {
            // Keep direct candidates available on each fresh gathering round.
            config.iceServers += [RTCIceServer(urlStrings: urls, username: username, credential: credential)]
            config.iceTransportPolicy = .all
        }
        guard let pc = Self.factory.peerConnection(with: config, constraints: constraints, delegate: self) else {
            close(); failed("无法建立视频通道"); return
        }
        connection = pc
        if hasRelay, let expiresAt {
            let validFor = expiresAt.timeIntervalSinceNow - 2
            let initialCap = selfHosted ? 10_000_000 : 4_000_000
            guard validFor > 0,
                  pc.setBweMinBitrateBps(nil, currentBitrateBps: nil, maxBitrateBps: NSNumber(value: initialCap)) else {
                relayStopped()
                return
            }
            if !selfHosted {
                // Managed relay leases rotate before expiry; enforce the lease deadline locally.
                transportLimit = Task { [weak self, weak pc = pc] in
                    do { try await Task.sleep(for: .seconds(validFor)) } catch { return }
                    guard let self, let pc, self.connection === pc, !Task.isCancelled else { return }
                    self.relayStopped()
                }
            }
        }
        let wait = keepsSignaling ? 20 : (wan ? 55 : 20)
        timeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            if !Task.isCancelled { self?.iceFailure("连接超时，请检查两端网络。") }
        }
        guard let frames = source else { return }
        guard let feed = attachOutput(frames) else { fail("无法添加显示器"); return }
        output = feed
        let video = Self.factory.videoTrack(with: feed.source, trackId: "display")
        guard let sender = pc.add(video, streamIds: ["oneboard"]) else { fail("无法添加显示器"); return }
        self.sender = sender
        let options = RTCDataChannelConfiguration()
        options.isOrdered = true
        for label in ["events", "files"] {
            guard let channel = pc.dataChannel(forLabel: label, configuration: options) else {
                fail("无法创建数据通道"); return
            }
            register(channel)
        }
        let motionOptions = RTCDataChannelConfiguration()
        motionOptions.isOrdered = false
        motionOptions.maxRetransmits = 0
        if let channel = pc.dataChannel(forLabel: "motion", configuration: motionOptions) {
            register(channel)
        }
        describe(offer: true)
    }

    // Keep a stable input format for each encoder. Only replace the local
    // source of this sender when the actual pixel dimensions have changed.
    private func attachOutput(_ frames: RemoteFrames) -> RemoteFrames.Output? {
        frames.attach(quality: quality) { [weak self] previous in
            guard let self, self.output === previous, let frames = self.source, let sender = self.sender else { return }
            frames.detach(previous)
            guard let feed = self.attachOutput(frames) else { self.fail("无法添加显示器"); return }
            self.output = feed
            sender.track = nil
            sender.track = Self.factory.videoTrack(with: feed.source, trackId: "display-" + UUID().uuidString)
            self.videoBitrateLimit = nil
            self.applyVideoQuality(self.quality)
        }
    }

    static func resolveVideoProfile(requested: RemoteVideoQuality,
                                    requestedFPS: Int32,
                                    h264Level: UInt8,
                                    transport: RemoteVideoTransport) -> (quality: RemoteVideoQuality, fps: Int32, bitrate: Int, balancedDegradation: Bool) {
        let quality: RemoteVideoQuality
        if h264Level < 40 {
            quality = .p720
        } else if h264Level < 51 {
            quality = requested.rank <= RemoteVideoQuality.p1080.rank ? requested : .p1080
        } else if transport == .managedRelay {
            quality = requested.rank <= RemoteVideoQuality.p1080.rank ? requested : .p1080
        } else if transport == .selfHostedRelay {
            if requested == .detail {
                quality = .p1080
            } else if requested.rank > RemoteVideoQuality.p1440.rank {
                quality = .p1440
            } else {
                quality = requested
            }
        } else if requested == .detail && transport != .lan {
            quality = .p1080
        } else {
            quality = requested
        }
        let clampedTarget = max(Int32(30), min(Int32(120), requestedFPS))
        let transportFPSCap: Int32
        switch transport {
        case .managedRelay, .selfHostedRelay:
            transportFPSCap = 60
        case .wanDirect:
            transportFPSCap = quality == .p2160 ? 30 : (quality == .p1440 ? 60 : 120)
        case .lan:
            transportFPSCap = 120
        }
        let ref = quality.referenceSize
        let fps = RemoteVideoQuality.rate(width: ref.width, height: ref.height, level: h264Level, maxFPS: min(clampedTarget, transportFPSCap))
        let bitrate = quality.bitrate(transport: transport, fps: fps)
        let balanced = (transport != .lan)
        return (quality, fps, bitrate, balanced)
    }

    /// The frame cap and encoder parameters belong to this transport only.
    /// A quality change never renegotiates ICE, restarts capture or touches the control lease.
    @discardableResult
    func applyVideoQuality(_ requested: RemoteVideoQuality, frameRate: Int32? = nil) -> Bool {
        guard host, ready, let pc = connection, let sender, let source, let output else { return false }
        let reqFPS = frameRate ?? targetFrameRate
        let params = sender.parameters
        let profile = params.codecs.first { $0.name.lowercased() == "h264" }?.parameters["profile-level-id"] as? String
        let level = profile.flatMap { UInt8($0.suffix(2), radix: 16) } ?? 0
        let transport = videoTransport
        let resolved = Self.resolveVideoProfile(requested: requested, requestedFPS: reqFPS, h264Level: level, transport: transport)
        if quality == resolved.quality && appliedFrameRate == resolved.fps && videoBitrateLimit == resolved.bitrate {
            targetFrameRate = reqFPS
            return true
        }
        guard !params.encodings.isEmpty else { return false }
        for encoding in params.encodings {
            encoding.maxBitrateBps = NSNumber(value: resolved.bitrate)
            encoding.maxFramerate = NSNumber(value: resolved.fps)
        }
        params.degradationPreference = NSNumber(value: (resolved.balancedDegradation ? RTCDegradationPreference.balanced : RTCDegradationPreference.maintainResolution).rawValue)
        sender.parameters = params
        let actual = sender.parameters.encodings
        guard !actual.isEmpty, actual.allSatisfy({ $0.maxBitrateBps?.intValue == resolved.bitrate }) else {
            videoBitrateLimit = nil
            return false
        }
        let seedNow = !seededBWE || (transport == .lan && (videoBitrateLimit == nil || resolved.quality.rank > quality.rank || resolved.fps > appliedFrameRate))
        switch transport {
        case .lan:
            guard pc.setBweMinBitrateBps(nil, currentBitrateBps: seedNow ? NSNumber(value: resolved.bitrate * 2 / 3) : nil,
                                         maxBitrateBps: NSNumber(value: resolved.bitrate)) else {
                videoBitrateLimit = nil
                return false
            }
            seededBWE = true
        case .wanDirect:
            guard pc.setBweMinBitrateBps(nil, currentBitrateBps: seedNow ? NSNumber(value: min(2_500_000, resolved.bitrate / 2)) : nil,
                                         maxBitrateBps: NSNumber(value: resolved.bitrate)) else {
                videoBitrateLimit = nil
                return false
            }
            seededBWE = true
        case .selfHostedRelay:
            let relayCap = max(resolved.bitrate + 1_500_000, 10_000_000)
            guard pc.setBweMinBitrateBps(nil, currentBitrateBps: seedNow ? NSNumber(value: min(2_500_000, resolved.bitrate / 2)) : nil,
                                         maxBitrateBps: NSNumber(value: relayCap)) else {
                videoBitrateLimit = nil
                return false
            }
            seededBWE = true
        case .managedRelay:
            break
        }
        source.select(resolved.quality, maxFPS: resolved.fps, for: output)
        targetFrameRate = reqFPS
        appliedFrameRate = resolved.fps
        smoothVideo = resolved.fps >= 60
        quality = resolved.quality
        videoBitrateLimit = resolved.bitrate
        Self.log.info("applied profile \(resolved.quality.label, privacy: .public)@\(resolved.fps, privacy: .public) bitrate=\(resolved.bitrate, privacy: .public) transport=\(String(describing: transport), privacy: .public)")
        return true
    }

    private func describe(offer: Bool) {
        guard let pc = connection else { return }
        let done: @Sendable (RTCSessionDescription?,Error?) -> Void = { [weak self, weak pc] sdp, error in
            DispatchQueue.main.async {
                guard let self, let pc, self.connection === pc else { return }
                guard error == nil, let sdp else { self.fail("视频协商失败"); return }
                pc.setLocalDescription(sdp) { [weak self] err in
                    DispatchQueue.main.async {
                        guard let self, self.connection === pc else { return }
                        guard err == nil else { self.fail("无法确认本机视频参数"); return }
                        self.signal(SignalPacket(session: self.id, kind: offer ? .offer : .answer,
                                                 value: sdp.sdp, generation: self.generation))
                    }
                }
            }
        }
        if offer { pc.offer(for: constraints, completionHandler: done) }
        else { pc.answer(for: constraints, completionHandler: done) }
    }

    func receive(_ packet: SignalPacket) {
        guard packet.session == id, packet.generation == generation, let pc = connection else { return }
        if packet.kind == .relay {
            guard remoteSet else { return }
            if let coordinator {
                coordinator.receive(packet)
            } else {
                selfHostedCoordinator?.receive(packet)
            }
            return
        }
        let fields = packet.value.lowercased().split(whereSeparator: \.isWhitespace)
        guard usingGrant || !fields.contains("relay") else { fail("此会话未启用中继"); return }
        if packet.kind == .candidate {
            guard packet.value.hasPrefix("candidate:"), packet.value.utf8.count < 4096,
                  (0...3).contains(packet.line), (packet.mid?.utf8.count ?? 0) <= 32 else { return }
            let ice = RTCIceCandidate(sdp: packet.value, sdpMLineIndex: packet.line, sdpMid: packet.mid)
            if remoteSet { pc.add(ice) { _ in } }
            else if early.count < 64 { early.append(ice) }
            return
        }
        guard !setting, !remoteSet, packet.kind == (host ? .answer : .offer),
              !packet.value.contains("m=audio"), packet.value.contains("a=fingerprint:"),
              packet.value.contains("H264/90000") else { return }
        setting = true
        let sdp = RTCSessionDescription(type: host ? .answer : .offer, sdp: packet.value)
        pc.setRemoteDescription(sdp) { [weak self, weak pc] err in
            DispatchQueue.main.async {
                guard let self, let pc, self.connection === pc else { return }
                guard err == nil else { self.fail("对方的视频参数不兼容"); return }
                self.remoteSet = true
                for candidate in self.early { pc.add(candidate) { _ in } }
                self.early.removeAll()
                self.selfHostedCoordinator?.onRemoteDescriptionSet()
                if !self.host { self.describe(offer: false) }
            }
        }
    }

    private func register(_ channel: RTCDataChannel) {
        if channel.label == "motion" {
            guard !channel.isOrdered, motion == nil else { channel.close(); return }
            motion = channel
            channel.delegate = self
            return
        }
        guard channel.isOrdered else { channel.close(); return }
        switch channel.label {
        case "events" where events == nil: events = channel
        case "files" where files == nil: files = channel
        default: channel.close(); return
        }
        channel.delegate = self
        update()
    }
    private var switchingRelay: Bool {
        coordinator?.switching == true || selfHostedCoordinator?.switching == true
    }
    private func update() {
        guard connection != nil, !switchingRelay else { return }
        if events?.readyState == .closed || files?.readyState == .closed { fail("数据通道已断开"); return }
        guard !ready, events?.readyState == .open, files?.readyState == .open, host || sawTrack else { return }
        ready = true
        timeout?.cancel()
        if !usingGrant { selfHostedCoordinator?.markDirectConnected() }
        if host { applyVideoQuality(quality) }
        opened()
        readRoute()
    }
    func readRoute() {
        guard let pc = connection else { return }
        pc.statistics { [weak self, weak pc] report in
            let stats = report.statistics
            guard let pairID = stats.values.first(where: { $0.type == "transport" })?.values["selectedCandidatePairId"] as? String,
                  let pair = stats[pairID],
                  let a = pair.values["localCandidateId"] as? String, let b = pair.values["remoteCandidateId"] as? String,
                  let local = stats[a], let remote = stats[b] else { return }
            let relay = [local,remote].contains { ($0.values["candidateType"] as? String) == "relay" }
            let localType = local.values["candidateType"] as? String
            let remoteType = remote.values["candidateType"] as? String
            let address = local.values["address"] as? String
            let detail = Self.candidateRouteSummary(localType: localType, remoteType: remoteType, localAddress: address)
            DispatchQueue.main.async {
                guard let self, let pc, self.connection === pc else { return }
                if relay {
                    if self.usingSelfHostedRelay {
                        self.onRouteDetail(detail)
                        self.onRoute("加密中继兜底")
                        return
                    }
                    guard self.usingGrant, self.keepsSignaling else { self.fail("未允许的中继路径"); return }
                    self.onRouteDetail(detail)
                    self.onRoute("Cloudflare 加密中继")
                    return
                }
                if self.usingGrant, !self.usingSelfHostedRelay, self.ready { self.retryDirect() }
                let flags: UInt32 = self.wan ? 6 | (address?.contains(":") == true ? 8 : 16) : 5
                switch ob_remote_route_v1(flags) {
                case 1:
                    self.onRouteDetail(detail)
                    self.onRoute("局域网直连")
                case 2:
                    self.onRouteDetail(detail)
                    self.onRoute("IPv6 直连")
                case 3:
                    self.onRouteDetail(detail)
                    self.onRoute(address == nil ? "直连" : "IPv4 直连")
                default: self.fail("连接路径不可用")
                }
            }
        }
    }

    #if REMOTE_POLICY_TESTS || ONEBOARD_REMOTE_UI_TESTS
    // Synthetic peers only. No network, track identity or payload fields.
    func encoderSummary() async -> String {
        guard let pc = connection else { return "closed" }
        let profiles = sender?.parameters.codecs.compactMap { $0.parameters["profile-level-id"] as? String } ?? []
        return await withCheckedContinuation { completion in
            pc.statistics { report in
                let fields = ["width", "height", "frames", "frameWidth", "frameHeight", "framesEncoded",
                              "keyFramesEncoded", "framesSent", "qualityLimitationReason", "encoderImplementation"]
                let rows = report.statistics.values.compactMap { stat -> String? in
                    guard ["media-source", "outbound-rtp", "inbound-rtp"].contains(stat.type) else { return nil }
                    let values = fields.compactMap { name in stat.values[name].map { name + "=" + $0.description } }
                    return stat.type + " " + values.joined(separator: " ")
                }
                completion.resume(returning: "profiles=\(profiles), " + rows.joined(separator: ", "))
            }
        }
    }
    #endif

    @discardableResult func sendMotion(_ bytes: Data) -> Bool {
        guard !switchingRelay, let ch = motion, ch.readyState == .open,
              bytes.count <= 64, ch.bufferedAmount < 4096 else { return false }
        if usingGrant && !usingSelfHostedRelay {
            let now = ContinuousClock.now
            if now >= budgetStart.advanced(by: .seconds(1)) { budgetStart = now; eventBytes = 0 }
            guard eventBytes + bytes.count <= 32_768 else { return false }
            eventBytes += bytes.count
        }
        return ch.sendData(RTCDataBuffer(data: bytes, isBinary: true))
    }

    @discardableResult func send(_ bytes: Data, file: Bool = false) -> Bool {
        guard !switchingRelay,
              let ch = file ? files : events, ch.readyState == .open, bytes.count <= 16384,
              ch.bufferedAmount < (file ? 262144 : 65536) else { return false }
        if usingGrant && !usingSelfHostedRelay {
            // Leave room for feedback, retransmissions and the remote event
            // stream. File transfer resumes on a subsequent direct transport.
            guard !file else { return false }
            let now = ContinuousClock.now
            if now >= budgetStart.advanced(by: .seconds(1)) { budgetStart = now; eventBytes = 0 }
            guard eventBytes + bytes.count <= 32_768 else { return false }
            eventBytes += bytes.count
        } else if usingSelfHostedRelay {
            guard !file else { return false }
            let now = ContinuousClock.now
            if now >= budgetStart.advanced(by: .seconds(1)) { budgetStart = now; eventBytes = 0 }
            guard eventBytes + bytes.count <= 65_536 else { return false }
            eventBytes += bytes.count
        }
        return ch.sendData(RTCDataBuffer(data: bytes, isBinary: true))
    }
    func close() {
        tearDownTransport()
        coordinator?.stop()
        coordinator = nil
        selfHostedCoordinator?.stop()
        selfHostedCoordinator = nil
        source = nil
    }
    private func tearDownTransport() {
        if let output { source?.detach(output) }
        output = nil
        sender = nil
        videoBitrateLimit = nil
        seededBWE = false
        timeout?.cancel()
        transportLimit?.cancel()
        disconnected?.cancel()
        disconnected = nil
        connection?.delegate = nil
        events?.delegate = nil
        files?.delegate = nil
        motion?.delegate = nil
        events?.close()
        files?.close()
        motion?.close()
        connection?.close()
        connection = nil
        events = nil
        files = nil
        motion = nil
        early.removeAll()
        remoteSet = false
        setting = false
        ready = false
        sawTrack = false
        usingGrant = false
        usingSelfHostedRelay = false
        eventBytes = 0
    }
    private func iceFailure(_ reason: String) {
        if remoteSet, coordinator?.iceFailed() == true || selfHostedCoordinator?.iceFailed() == true { return }
        fail(reason)
    }
    private func fail(_ reason: String) {
        guard connection != nil else { return }
        Self.log.error("peer fail reason=\(reason, privacy: .public) transport=\(String(describing: self.videoTransport), privacy: .public)")
        if keepsSignaling {
            // Stop all media synchronously. Let the owner drain revocation
            // before closing the authenticated signalling channel.
            tearDownTransport()
            failed(reason)
            coordinator?.stop()
            selfHostedCoordinator?.stop()
            return
        }
        close()
        failed(reason)
    }
    private func video(_ video: RTCVideoTrack?) {
        guard !host, !sawTrack, connection != nil, let video else { return }
        sawTrack = true
        track(video)
        update()
    }
}

extension RemotePeer: RTCPeerConnectionDelegate, RTCDataChannelDelegate {
    nonisolated func peerConnection(_ pc: RTCPeerConnection, didChange state: RTCSignalingState) {}
    nonisolated func peerConnection(_ pc: RTCPeerConnection, didRemove stream: RTCMediaStream) {}
    nonisolated func peerConnectionShouldNegotiate(_ pc: RTCPeerConnection) {}
    nonisolated func peerConnection(_ pc: RTCPeerConnection, didChange state: RTCIceGatheringState) {}
    nonisolated func peerConnection(_ pc: RTCPeerConnection, didRemove candidates: [RTCIceCandidate]) {}
    nonisolated func peerConnection(_ pc: RTCPeerConnection, didGenerate candidate: RTCIceCandidate) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.connection === pc else { return }
            self.signal(SignalPacket(session: self.id, kind: .candidate, value: candidate.sdp,
                                     mid: candidate.sdpMid, line: candidate.sdpMLineIndex,
                                     generation: self.generation))
        }
    }
    nonisolated func peerConnection(_ pc: RTCPeerConnection, didChange state: RTCIceConnectionState) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.connection === pc else { return }
            if state == .disconnected && (self.ready || self.keepsSignaling) {
                guard self.disconnected == nil else { return }
                Self.log.warning("ICE disconnected; throttling video and waiting for recovery")
                if self.host {
                    _ = pc.setBweMinBitrateBps(nil, currentBitrateBps: NSNumber(value: 1_000_000),
                                              maxBitrateBps: NSNumber(value: 2_000_000))
                }
                self.disconnected = Task { [weak self, weak pc = pc] in
                    do { try await Task.sleep(for: .seconds(8)) } catch { return }
                    guard let self, let pc, self.connection === pc, !Task.isCancelled else { return }
                    self.disconnected = nil
                    if pc.iceConnectionState == .disconnected { self.iceFailure("连接已断开") }
                }
                return
            }
            let recovered = self.disconnected != nil
            self.disconnected?.cancel()
            self.disconnected = nil
            if state == .disconnected || state == .failed { self.iceFailure("连接已断开") }
            if state == .closed { self.fail("连接已断开") }
            if state == .connected || state == .completed {
                if recovered && self.host && self.ready {
                    Self.log.info("ICE recovered; restoring video profile")
                    self.videoBitrateLimit = nil
                    self.applyVideoQuality(self.quality)
                }
                self.readRoute()
            }
        }
    }
    nonisolated func peerConnection(_ pc: RTCPeerConnection, didAdd stream: RTCMediaStream) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.connection === pc else { return }
            self.video(stream.videoTracks.first)
        }
    }
    nonisolated func peerConnection(_ pc: RTCPeerConnection, didAdd receiver: RTCRtpReceiver, streams: [RTCMediaStream]) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.connection === pc else { return }
            self.video(receiver.track as? RTCVideoTrack)
        }
    }
    nonisolated func peerConnection(_ pc: RTCPeerConnection, didOpen channel: RTCDataChannel) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.connection === pc, !self.host else { channel.close(); return }
            self.register(channel)
        }
    }
    nonisolated func dataChannelDidChangeState(_ dataChannel: RTCDataChannel) {
        DispatchQueue.main.async { [weak self] in
            guard let self, dataChannel === self.events || dataChannel === self.files else { return }
            self.update()
        }
    }
    nonisolated func dataChannel(_ channel: RTCDataChannel, didReceiveMessageWith buffer: RTCDataBuffer) {
        guard buffer.isBinary, buffer.data.count <= 16384, slots.reserve() else {
            channel.close()
            return
        }
        DispatchQueue.main.async { [weak self, slots] in
            defer { slots.release() }
            guard let self, self.connection != nil, !self.switchingRelay else { return }
            if channel === self.motion, buffer.data.count <= 64 { self.onEvent(buffer.data) }
            if channel === self.events { self.onEvent(buffer.data) }
            if channel === self.files, !self.usingGrant { self.onFile(buffer.data) }
        }
    }
}
