#if os(macOS) || ONEBOARD_REMOTE_UI_TESTS
import CoreMedia
import CoreVideo
import CryptoKit
import Darwin
import Foundation
import Network

#if ONEBOARD_REMOTE_UI_TESTS
import Combine

/// Counts only events received on the latest synthetic peer, after approval.
@MainActor
final class FixtureMetrics: ObservableObject {
    @Published private(set) var summary = "down=0,up=0,lastX=0.0000,lastY=0.0000,moves=0,scroll=0"
    private weak var current: RemoteLink?
    private var characters = 0, deletes = 0
    private var down = 0, up = 0, moves = 0, scroll = 0, secondary = 0
    private var x = 0.0, y = 0.0

    fileprivate func reset(for link: RemoteLink) {
        current = link
        down = 0
        characters = 0
        deletes = 0
        secondary = 0
        up = 0
        moves = 0
        scroll = 0
        x = 0
        y = 0
        publish()
    }

    fileprivate func receive(_ event: RemoteEvent, from link: RemoteLink) {
        guard current === link else { return }
        switch event.kind {
        case .button where event.code == 0:
            if event.down {
                down += 1
                x = event.x
                y = event.y
            } else { up += 1 }
        case .button where event.code == 1 && !event.down: secondary += 1
        case .text: characters += event.value.count
        case .key where event.code == 51 && event.down: deletes += 1
        case .move: moves += 1
        case .scroll: scroll += 1
        default: return
        }
        publish()
    }

    private func publish() {
        let point = String(format: "lastX=%.4f,lastY=%.4f", locale: Locale(identifier: "en_US_POSIX"), x, y)
        summary = "down=\(down),up=\(up),\(point),moves=\(moves),scroll=\(scroll),secondary=\(secondary),characters=\(characters),deletes=\(deletes)"
    }
}
#endif

/// Local test peer for the Mac CLI or the dedicated iOS UI test build.
/// No real capture, injected input, device vault, file destination or cloud mailbox.
#if os(macOS)
@main
#endif
@MainActor
final class MobileFixture {
    #if ONEBOARD_REMOTE_UI_TESTS
    static let inputMetrics = FixtureMetrics()
    #endif
    #if ONEBOARD_REMOTE_UI_TESTS && os(iOS)
    fileprivate static var choice: String? {
        let env = ProcessInfo.processInfo.environment
        guard env["ONEBOARD_TEST_SESSION"] == "1",
              let choice = env["ONEBOARD_TEST_PAIRING_CHOICE"],
              choice == "once" || choice == "trust" else { return nil }
        return choice
    }
    private let material: PairingMaterial
    private let pin = RemoteShortCode()
    private(set) var pinDevice: RemoteDevice?
    var fixtureName: String {
        Self.choice == nil ? "OneBoard UI Fixture" : material.invitationServiceName
    }
    #endif
    private let identity = RemoteIdentity()
    private let frames: [CVPixelBuffer]
    private let normal: NWListener
    private let stall: NWListener
    private var announced = false
    private var nextID: UInt64 = 0
    private var clients: [UInt64: FixtureClient] = [:]
    private var failed = false
    private var lifetime: Task<Void, Never>?

    private init() throws {
        guard let legacy = PairingMaterial("0123456789abcdef0123456789abcdef") else {
            throw CocoaError(.coderInvalidValue)
        }
        #if ONEBOARD_REMOTE_UI_TESTS && os(iOS)
        // Short-code sessions require a fresh secret, unavailable to the UI runner.
        let pair = Self.choice == nil ? legacy : PairingMaterial()
        material = pair
        #else
        let pair = legacy
        #endif
        func listener() throws -> NWListener {
            let options = pair.parameters()
            options.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
            return try NWListener(using: options)
        }
        normal = try listener()
        stall = try listener()
        frames = try Self.pattern()
    }

    #if os(macOS)
    static func main() async {
        do {
            let server = try MobileFixture()
            await server.serve()
            if server.failed { exit(1) }
        } catch {
            FileHandle.standardError.write(Data("{\"event\":\"startupFailed\"}\n".utf8))
            exit(1)
        }
    }

    private func serve() async {
        let limit = start { port, slow in
            FileHandle.standardOutput.write(Data("PORT \(port)\nSTALL \(slow)\n".utf8))
        }
        let sources = [SIGTERM, SIGINT, SIGHUP].map { number in
            Darwin.signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler { limit.cancel() }
            source.resume()
            return source
        }
        await limit.value
        for source in sources { source.cancel() }
    }
    #else
    static func startForTesting(ready: @escaping (UInt16, UInt16) -> Void) throws -> MobileFixture {
        let server = try MobileFixture()
        if Self.choice == nil {
            _ = server.start(ready: ready)
        } else {
            // Publish only in the dedicated test process. The production handshake
            // performs all three OPAQUE exchanges and seals this listener's TLS PSK.
            try server.pin.publish(server.material) { [weak server] code in
                guard let server else { return }
                guard !code.isEmpty, let port = server.pin.testPort else {
                    server.pinDevice = nil
                    return
                }
                guard server.lifetime == nil else { return }
                server.pinDevice = RemoteDevice(id: "fixture-pin",
                    name: RemoteShortCode.serviceName(for: server.material),
                    endpoint: .hostPort(host: "127.0.0.1", port: port))
                _ = server.start(ready: ready)
            }
        }
        return server
    }
    #endif

    private func start(ready: @escaping (UInt16, UInt16) -> Void) -> Task<Void, Never> {
        let limit = Task<Void, Never> { [weak self] in
            try? await Task.sleep(for: .seconds(1_200))
            self?.stop()
        }
        lifetime = limit
        for listener in [normal, stall] {
            let silent = listener === stall
            listener.newConnectionHandler = { [weak self] connection in
                DispatchQueue.main.async {
                    guard let self, self.lifetime != nil, self.clients.count < 4,
                          case .hostPort(.ipv4(let ip), _) = connection.endpoint, ip.isLoopback else {
                        connection.cancel()
                        return
                    }
                    self.nextID += 1
                    let id = self.nextID
                    let client = FixtureClient(id: id, identity: self.identity, frames: self.frames, stall: silent)
                    self.clients[id] = client
                    client.disposed = { [weak self] in self?.clients[id] = nil }
                    client.start(connection)
                }
            }
            listener.stateUpdateHandler = { [weak self] state in
                DispatchQueue.main.async {
                    guard let self, self.lifetime != nil else { return }
                    switch state {
                    case .ready:
                        guard !self.announced, let port = self.normal.port?.rawValue,
                              let slow = self.stall.port?.rawValue, port != 0, slow != 0, port != slow else { return }
                        self.announced = true
                        #if os(iOS)
                        FixtureEvents.append(Data("{\"event\":\"ready\"}\n".utf8))
                        #endif
                        ready(port, slow)
                    case .waiting, .failed:
                        self.failed = true
                        self.lifetime?.cancel()
                    default: break
                    }
                }
            }
            listener.start(queue: .main)
        }
        return limit
    }

    func stop() {
        #if ONEBOARD_REMOTE_UI_TESTS && os(iOS)
        pin.stop()
        #endif
        guard let limit = lifetime else { return }
        lifetime = nil
        limit.cancel()
        normal.cancel()
        stall.cancel()
        for client in Array(clients.values) { client.stop() }
    }

    // Share eight small NV12 buffers, or only two in the opt-in Full HD test.
    private static func pattern() throws -> [CVPixelBuffer] {
        #if ONEBOARD_REMOTE_UI_TESTS
        let scale = ProcessInfo.processInfo.environment["ONEBOARD_TEST_HD"] == "1" ? 3 : 1
        #else
        let scale = 1
        #endif
        let width = 640 * scale, height = 360 * scale
        let attrs = [kCVPixelBufferIOSurfacePropertiesKey as String: [:]] as CFDictionary
        return try (0..<(scale == 1 ? 8 : 2)).map { index in
            var output: CVPixelBuffer?
            guard CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                                      attrs, &output) == kCVReturnSuccess, let pixel = output,
                  CVPixelBufferGetPlaneCount(pixel) == 2,
                  CVPixelBufferLockBaseAddress(pixel, []) == kCVReturnSuccess else {
                throw CocoaError(.coderInvalidValue)
            }
            defer { CVPixelBufferUnlockBaseAddress(pixel, []) }
            guard let y = CVPixelBufferGetBaseAddressOfPlane(pixel, 0),
                  let uv = CVPixelBufferGetBaseAddressOfPlane(pixel, 1) else {
                throw CocoaError(.coderInvalidValue)
            }
            let pitch = CVPixelBufferGetBytesPerRowOfPlane(pixel, 0)
            let colorPitch = CVPixelBufferGetBytesPerRowOfPlane(pixel, 1)
            memset(y, 38, pitch * height)
            memset(uv, 128, colorPitch * (height / 2))
            for row in (44 * scale)..<(316 * scale) {
                let start = y.advanced(by: row * pitch + 80 * scale)
                memset(start, Int32(72 + index * 15), 480 * scale)
                memset(start.advanced(by: index * 60 * scale), 228, 48 * scale)
            }
            for row in (22 * scale)..<(158 * scale) {
                let start = uv.advanced(by: row * colorPitch + 80 * scale).assumingMemoryBound(to: UInt8.self)
                for column in stride(from: 0, to: 480 * scale, by: 2) {
                    start[column] = UInt8(174 - index * 12)
                    start[column + 1] = UInt8(88 + index * 12)
                }
            }
            return pixel
        }
    }
}

@MainActor
private final class FixtureClient {
    private let link: RemoteLink
    private let identity: RemoteIdentity
    private let frames: [CVPixelBuffer]
    private let stall: Bool
    private let document = RemoteApplication(id: "fixture.document", name: "测试文稿", symbol: "doc.text")
    private var video: Task<Void, Never>?
    private var pendingOffer: Task<Void, Never>?
    private var incoming: SyntheticFile?
    private var rejectedFile = false
    private var rejectedControl = false
    private var authorized = false
    private var command = false
    private var shift = false
    private var closed = false
    private var lastMove: ContinuousClock.Instant?
    #if ONEBOARD_REMOTE_UI_TESTS && os(iOS)
    private var pairing: (viewer: Data, nonce: String)?
    private var receiptAccepted = false
    #endif
    var disposed: () -> Void = {}

    init(id: UInt64, identity: RemoteIdentity, frames: [CVPixelBuffer], stall: Bool) {
        link = RemoteLink(id: id, name: "OneBoard UI Fixture", cloudID: nil)
        self.identity = identity
        self.frames = frames
        self.stall = stall
    }

    deinit {
        video?.cancel()
        pendingOffer?.cancel()
    }

    // Fields are limited to synthetic session events, coordinates and counters.
    // Do not add peer names, text, key codes, credentials, filenames, SDP or ICE.
    private func record(_ type: String, _ fields: [String: Any] = [:]) {
        var info = fields
        info["event"] = type
        info["session"] = link.id
        if var data = try? JSONSerialization.data(withJSONObject: info, options: .sortedKeys) {
            data.append(10)
            #if os(iOS)
            FixtureEvents.append(data)
            #else
            FileHandle.standardError.write(data)
            #endif
        }
    }

    func start(_ connection: NWConnection) {
        link.deadline = Task { [weak self, stall] in
            do { try await Task.sleep(for: .seconds(stall ? 110 : 35)) } catch { return }
            self?.stop()
        }
        link.pipe.failed = { [weak self] kind, _ in
            guard let self, !self.closed, !self.link.connected else { return }
            if kind == .transportClosed, self.link.peer?.canFinishWithoutSignaling == true { return }
            self.stop()
        }
        link.pipe.received = { [weak self] packet in self?.receive(packet) }
        link.pipe.start(connection)
    }

    func stop() {
        guard !closed else { return }
        closed = true
        video?.cancel()
        pendingOffer?.cancel()
        incoming = nil
        link.close()
        record("disconnected", ["stall": stall])
        disposed()
    }

    private func receive(_ packet: SignalPacket) {
        guard !closed else { return }
        if packet.kind == .cancel { stop(); return }
        if link.uuid != nil {
            guard !stall, packet.session == link.uuid, packet.kind == .answer || packet.kind == .candidate else { return }
            link.peer?.receive(packet)
            return
        }
        guard packet.kind == .invite else { stop(); return }
        link.uuid = packet.session
        if stall { record("stalled"); return }
        #if ONEBOARD_REMOTE_UI_TESTS && os(iOS)
        if let choice = MobileFixture.choice {
            guard let key = packet.pairingKey, key.count == 64,
                  (try? identity.pair(with: key)) != nil else { stop(); return }
            if choice == "trust" { pairing = (key, UUID().uuidString) }
        }
        #endif
        let peer = RemotePeer(id: packet.session, host: true, wan: false)
        link.peer = peer
        peer.signal = { [weak link] packet in link?.pipe.send(packet) }
        peer.failed = { [weak self] _ in self?.stop() }
        peer.onEvent = { [weak self] data in self?.handle(data) }
        peer.onFile = { [weak self] data in self?.handleFile(data) }
        let source = RemoteFrames()
        peer.opened = { [weak self] in
            guard let self, !self.closed else { return }
            self.link.deadline?.cancel()
            self.link.approved = true
            self.link.connected = true
            self.link.send(.init(kind: .videoQualityReady))
            self.link.pipe.close()
            #if ONEBOARD_REMOTE_UI_TESTS
            MobileFixture.inputMetrics.reset(for: self.link)
            #endif
            #if ONEBOARD_REMOTE_UI_TESTS && os(iOS)
            self.offerPairing()
            #endif
            self.record("connected", ["sourceWidth": CVPixelBufferGetWidth(self.frames[0]),
                                      "sourceHeight": CVPixelBufferGetHeight(self.frames[0])])
            self.video = Task { [frames = self.frames, weak self] in
                var index = 0
                #if ONEBOARD_REMOTE_UI_TESTS
                var sent = 0
                #endif
                while !Task.isCancelled {
                    source.push(frames[index], time: CMClockGetTime(CMClockGetHostTimeClock()))
                    index = (index + 1) % frames.count
                    #if ONEBOARD_REMOTE_UI_TESTS
                    sent += 1
                    if frames.count == 2, [16, 48, 96].contains(sent), let peer = self?.link.peer {
                        let info = await peer.encoderSummary()
                        self?.record("video", ["summary": String(info.prefix(370))])
                    }
                    #endif
                    do { try await Task.sleep(for: .milliseconds(125)) } catch { return }
                }
            }
        }
        #if ONEBOARD_REMOTE_UI_TESTS && os(iOS)
        let accepted = SignalPacket(session: packet.session, kind: .accept, pairingChoice: MobileFixture.choice)
        #else
        let accepted = SignalPacket(session: packet.session, kind: .accept)
        #endif
        link.pipe.send(accepted)
        peer.start(frames: source)
    }

    #if ONEBOARD_REMOTE_UI_TESTS && os(iOS)
    private func offerPairing() {
        guard let pairing, let invitation = try? identity.invitation else { return }
        link.send(.init(kind: .pairOffer, value: pairing.nonce, identity: invitation))
    }

    private func receiveReceipt(_ event: RemoteEvent) {
        guard !receiptAccepted else { return }
        guard let pairing, let session = link.uuid,
              let material = try? identity.pair(with: pairing.viewer),
              DeviceProof.verify(event.value, publicKey: pairing.viewer.suffix(32),
                  challenge: FirstPairing.receipt(channel: material.channel, session: session,
                                                  nonce: pairing.nonce)) else {
            record("pairReceiptRejected")
            stop()
            return
        }
        receiptAccepted = true
        let value = ProcessInfo.processInfo.environment["ONEBOARD_TEST_PAIRING_GRANTS"]
        let grants: UInt16 = value == "0" ? 0 : value == "1" ? 1 : 3
        guard link.send(.init(kind: .pairResult, code: grants)) else { stop(); return }
        record("pairReceiptVerified", ["grants": grants])
    }
    #endif

    private func handle(_ bytes: Data) {
        guard link.connected, bytes.count <= 4096 else { return }
        let input: RemoteEvent
        if bytes.first == RemoteEvent.motionPacketTag {
            guard let move = RemoteEvent.decodeMotionBinary(bytes) else { return }
            input = move
        } else {
            guard let decoded = try? JSONDecoder().decode(RemoteEvent.self, from: bytes) else { return }
            input = decoded
        }
        switch input.kind {
        case .videoQuality:
            link.setVideoQuality(input)
            #if ONEBOARD_REMOTE_UI_TESTS && os(iOS)
            offerPairing()
            #endif
            return
        #if ONEBOARD_REMOTE_UI_TESTS && os(iOS)
        case .pairReceipt:
            receiveReceipt(input)
            return
        #endif
        case .viewerState:
            link.peer?.setVideoPaused(input.code != 0)
            guard input.code == 0, !authorized, link.epoch == 0 else { return }
            rejectedControl = true
            fallthrough
        case .request:
            guard !authorized else { return }
            guard rejectedControl else {
                rejectedControl = true
                link.send(.init(kind: .denied))
                record("denied")
                return
            }
            link.epoch += 1
            authorized = link.send(.init(kind: .grant, epoch: link.epoch, code: 2))
            guard authorized else { stop(); return }
            link.send(.init(kind: .applicationList, epoch: link.epoch, applications: [document]))
            link.send(.init(kind: .boardKeys, epoch: link.epoch, bindings: [
                RemoteBoardKey(id: "V", title: "剪贴板", legend: "⌥V", icon: RemoteBoardKey.iconID("clipboard")),
                RemoteBoardKey(id: "L", title: "启动台", legend: "⌥L", icon: RemoteBoardKey.iconID("launchpad"))
            ]))
            record("granted")
            return
        case .bind:
            guard let invitation = input.identity, let _ = try? identity.pair(with: invitation),
                  let reply = try? identity.invitation else { return }
            if link.send(.init(kind: .bound, identity: reply)) { record("bound") }
            return
        default: break
        }
        guard authorized, input.epoch == link.epoch, input.sequence > link.sequence else { return }
        link.sequence = input.sequence
        #if ONEBOARD_REMOTE_UI_TESTS
        MobileFixture.inputMetrics.receive(input, from: link)
        #endif
        switch input.kind {
        case .move:
            #if !ONEBOARD_REMOTE_UI_TESTS
            if let lastMove, ContinuousClock.now < lastMove + .milliseconds(200) { return }
            lastMove = .now
            #endif
            record("move", ["x": input.x, "y": input.y])
        case .button:
            record("button", ["down": input.down, "secondary": input.code == 1, "x": input.x, "y": input.y])
        case .boardRun: record("boardRun", ["match": input.value == "V"])
        case .quickSearch:
            link.send(.init(kind: .searchRegion, epoch: link.epoch, region: CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5)))
            record("quickSearch")
        case .scroll: record("scroll")
        case .key:
            if input.code == 55 { command = input.down }
            if input.code == 56 { shift = input.down }
            record("key", ["down": input.down])
            let shortcuts: [UInt16: String] = [0: "A", 6: "Z", 7: "X", 8: "C", 9: "V"]
            if input.down, command, let key = shortcuts[input.code] {
                record("combo", ["combo": (shift ? "Cmd+Shift+" : "Cmd+") + key])
            }
        case .text:
            record("text", ["match": input.value == "OneBoardUI42" || input.value == "远程测试"])
        case .openDocumentApp where input.value == document.id:
            record("openDocumentApp")
            authorized = false
            shift = false
            command = false
            link.send(.init(kind: .revoke, epoch: link.epoch))
            record("revoked")
        case .release:
            shift = false
            command = false
            record("release")
        default: break
        }
    }

    private func handleFile(_ bytes: Data) {
        guard link.connected, let packet = FilePacket(bytes) else { return }
        if packet.kind == .offer {
            guard incoming == nil, let file = SyntheticFile(offer: packet) else {
                reply(.cancel, packet.id)
                record("file", ["match": false])
                return
            }
            incoming = file
            record("offer", ["photo": file.photo])
            pendingOffer = Task { [weak self, weak file] in
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
                guard let self, let file, self.incoming === file, self.link.connected else { return }
                self.pendingOffer = nil
                if !self.rejectedFile {
                    self.rejectedFile = true
                    self.incoming = nil
                    self.reply(.cancel, file.id)
                    self.record("fileDenied")
                } else {
                    file.accepted = true
                    self.reply(.accept, file.id)
                    self.record("fileAccepted")
                }
            }
            return
        }
        guard let file = incoming, file.id == packet.id else { return }
        switch packet.kind {
        case .cancel:
            pendingOffer?.cancel()
            incoming = nil
            record("fileCancelled")
        case .part where file.accepted && file.append(packet):
            reply(.ack, file.id, file.offset)
        case .digest where file.accepted && file.verify(packet):
            incoming = nil
            reply(.complete, file.id, file.offset)
            record("file", ["match": true, "photo": file.photo])
        default:
            pendingOffer?.cancel()
            incoming = nil
            reply(.cancel, file.id)
            record("file", ["match": false, "photo": file.photo])
        }
    }

    private func reply(_ kind: FilePacket.Kind, _ id: Data, _ offset: UInt64 = 0) {
        if link.peer?.send(FilePacket.encode(kind, id, offset), file: true) != true { stop() }
    }
}

/// Stream verification only. No files, URLs, names or image buffers are retained.
private final class SyntheticFile {
    let id: Data
    let photo: Bool
    private let total: UInt64
    private var hash = SHA256()
    private(set) var offset: UInt64 = 0
    var accepted = false

    init?(offer: FilePacket) {
        guard offer.offset > 0, offer.offset <= 2 * 1024 * 1024,
              let name = String(data: offer.body, encoding: .utf8), FilePacket.allowedName(name) else { return nil }
        id = offer.id
        total = offer.offset
        photo = name != "OneBoardFixture.txt"
        if photo {
            let ext = (name as NSString).pathExtension.lowercased()
            guard ["png", "jpg", "jpeg"].contains(ext) || name.contains("OneBoardFixture") ||
                  UUID(uuidString: name) != nil else { return nil }
        } else if total != 40_960 { return nil }
    }

    func append(_ part: FilePacket) -> Bool {
        guard offset < total, part.offset == offset,
              part.body.count == FilePacket.partSize(total, offset) else { return false }
        if photo {
            if offset == 0 {
                guard part.body.starts(with: [0x89,0x50,0x4e,0x47,0x0d,0x0a,0x1a,0x0a]) ||
                      part.body.starts(with: [0xff,0xd8,0xff]) else { return false }
            }
        } else if !part.body.allSatisfy({ $0 == 0x5a }) { return false }
        hash.update(data: part.body)
        offset += UInt64(part.body.count)
        return true
    }

    func verify(_ digest: FilePacket) -> Bool {
        offset == total && digest.offset == total && digest.body == Data(hash.finalize())
    }
}

#if os(iOS)
/// Append only prefiltered event records. Bound both queued writes and disk use.
private enum FixtureEvents {
    private static let queue = DispatchQueue(label: "com.oneboard.remote.fixture-events", qos: .utility)
    private static let slots = DispatchSemaphore(value: 64)
    private static let limit = 512 * 1024

    static func append(_ line: Data) {
        guard line.count <= 512, slots.wait(timeout: .now()) == .success else { return }
        queue.async {
            defer { slots.signal() }
            guard let directory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return }
            let url = directory.appendingPathComponent("OneBoardTestEvents.jsonl")
            let fd = Darwin.open(url.path, O_WRONLY | O_CREAT | O_APPEND | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK, mode_t(0o600))
            guard fd >= 0 else { return }
            defer { Darwin.close(fd) }
            var info = stat()
            guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return }
            if info.st_size > off_t(limit - line.count), ftruncate(fd, 0) != 0 { return }
            let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
            try? handle.write(contentsOf: line)
        }
    }
}
#endif
#endif
