import Foundation
import Network
import Security
import CryptoKit

struct RemoteDevice: Identifiable, Equatable {
    let id: String
    let name: String
    let endpoint: NWEndpoint
}

// The QR carries an unguessable single-use secret, never a password or a TLS exception.
struct PairingMaterial {
    let code: String
    let secret: SymmetricKey
    var channel: String {
        secret.withUnsafeBytes { SHA256.hash(data: Data($0)).prefix(16).map { String(format: "%02x", $0) }.joined() }
    }
    init(secret key: SymmetricKey = SymmetricKey(size: .bits128)) {
        self.secret = key
        self.code = key.withUnsafeBytes { $0.map { String(format: "%02x", $0) }.joined() }
    }
    init?(_ raw: String) {
        let code = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard code.utf8.count == 32, code.allSatisfy({ $0.isASCII && $0.isHexDigit }) else { return nil }
        var bytes = Data()
        for offset in stride(from: 0, to: 32, by: 2) {
            guard let b = UInt8(code.dropFirst(offset).prefix(2), radix: 16) else { return nil }
            bytes.append(b)
        }
        self.code = code
        secret = SymmetricKey(data: bytes)
    }

    func parameters() -> NWParameters {
        let tls = NWProtocolTLS.Options()
        let opts = tls.securityProtocolOptions
        let psk = secret.withUnsafeBytes { DispatchData(bytes: $0) }
        let identity = Data("oneboard-remote-v1".utf8).withUnsafeBytes { DispatchData(bytes: $0) }
        sec_protocol_options_add_pre_shared_key(opts, psk as __DispatchData, identity as __DispatchData)
        sec_protocol_options_set_min_tls_protocol_version(opts, .TLSv12)
        sec_protocol_options_set_max_tls_protocol_version(opts, .TLSv12)
        if let suite = tls_ciphersuite_t(rawValue: 0x00a8) {
            sec_protocol_options_append_tls_ciphersuite(opts, suite)
        }
        let tcp = NWProtocolTCP.Options()
        tcp.connectionTimeout = 8
        tcp.noDelay = true
        return NWParameters(tls: tls, tcp: tcp)
    }
}

struct SignalPacket: Codable {
    enum Kind: String, Codable { case invite, accept, offer, answer, candidate, cancel, approved, binding, receipt, relay }
    var version = 1
    var id = UUID()
    let session: UUID
    let kind: Kind
    var value = ""
    var pairingKey: Data?
    var pairingChoice: String?
    var supportsCloud: Bool?
    var mid: String?
    var line: Int32 = 0
    var generation: UInt64 = 1
    var expires = UInt64(Date().timeIntervalSince1970 * 1000) + 80_000
    var halves: (UInt64, UInt64) {
        withUnsafeBytes(of: id.uuid) { ($0.loadUnaligned(as: UInt64.self), $0.loadUnaligned(fromByteOffset: 8, as: UInt64.self)) }
    }
}

@MainActor
final class SignalPipe {
    enum FailureKind { case transportClosed, invalidSession }
    private var connection: NWConnection?
    private var mailbox: (any RemoteMailbox)?
    private var pair: PairingMaterial?
    private var outstanding = 0
    private var deadline: Task<Void,Never>?
    private var sender = false
    var opened: () -> Void = {}
    var received: (SignalPacket) -> Void = { _ in }
    var failed: (FailureKind, String) -> Void = { _, _ in }

    func start(_ link: NWConnection) {
        connection = link
        deadline = Task { [weak self] in
            try? await Task.sleep(for: .seconds(10))
            if !Task.isCancelled { self?.fail("无法完成安全连接，请核对配对码。") }
        }
        link.stateUpdateHandler = { [weak self,weak link] state in
            Task { @MainActor in
                guard let self, let link, self.connection === link else { return }
                switch state {
                case .ready:
                    self.deadline?.cancel()
                    self.opened()
                    self.read(4, header: true)
                case .failed, .cancelled: self.fail("安全连接已断开", kind: .transportClosed)
                default: break
                }
            }
        }
        link.start(queue: .main)
    }

    func startCloud(_ material: PairingMaterial, host: Bool, worker: (URL, Curve25519.Signing.PrivateKey, Data)? = nil) {
        self.sender = host
        self.pair = material
        let local = (host ? "host_" : "peer_") + material.channel
        let remote = (!host ? "host_" : "peer_") + material.channel
        let onData: (Data)->Void = { [weak self] bytes in self?.openCloudPacket(bytes) }
        let onError: (String)->Void = { [weak self] message in self?.fail(message) }
        if let worker {
            mailbox = WorkerMailbox(baseURL: worker.0, signingKey: worker.1,
                                    localID: WorkerMailbox.deviceID(worker.1.publicKey.rawRepresentation),
                                    remoteID: WorkerMailbox.deviceID(worker.2),
                                    channel: material.channel, onData: onData, onError: onError)
        } else {
            mailbox = CloudMailbox(localID: local, remoteID: remote, channel: material.channel, onData: onData, onError: onError)
        }
        mailbox?.start()
        if mailbox != nil { opened() }
    }

    var worker: WorkerMailbox? { mailbox as? WorkerMailbox }
    private func openCloudPacket(_ bytes: Data) {
        guard let pair, bytes.count <= 47 * 1024,
              let box = try? AES.GCM.SealedBox(combined: bytes),
              let plain = try? AES.GCM.open(box, using: pair.secret, authenticating: Data([sender ? 0 : 1])) else { return }
        process(plain)
    }

    private func read(_ length: Int, header: Bool) {
        guard length > 0, length <= 65_536 else { fail("连接信息过大"); return }
        connection?.receive(minimumIncompleteLength: length, maximumLength: length) { [weak self] data,_,_,_ in
            Task { @MainActor in
                guard let self, self.connection != nil else { return }
                guard let data, data.count == length else {
                    // Only a close between packets may be the normal end of LAN signaling.
                    let boundary = header && (data?.isEmpty ?? true)
                    self.fail("连接已结束", kind: boundary ? .transportClosed : .invalidSession)
                    return
                }
                if header {
                    let count = Int(data.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self).bigEndian })
                    self.read(count, header: false)
                } else {
                    self.process(data)
                    self.read(4, header: true)
                }
            }
        }
    }
    private func process(_ data: Data) {
        guard let packet = try? JSONDecoder().decode(SignalPacket.self, from: data), packet.version == 1 else {
            fail("设备协议不兼容"); return
        }
        let now = UInt64(Date().timeIntervalSince1970 * 1000)
        guard packet.expires > now, packet.expires <= now + 95_000 else { return }
        received(packet)
    }
    func send(_ packet: SignalPacket) {
        guard let data = try? JSONEncoder().encode(packet), data.count <= 46 * 1024, outstanding < 64 else {
            fail("连接信息超出限制"); return
        }
        if let pair, let mailbox {
            guard let box = try? AES.GCM.seal(data, using: pair.secret, authenticating: Data([sender ? 1 : 0])).combined
            else { fail("无法加密邀请"); return }
            if let worker = mailbox as? WorkerMailbox {
                worker.send(box,kind: WorkerMailbox.SignalKind(rawValue: packet.kind.rawValue) ?? .answer)
            } else { mailbox.send(box) }
            return
        }
        guard let connection else { return }
        var size = UInt32(data.count).bigEndian
        var frame = Data(bytes: &size, count: 4)
        frame.append(data)
        outstanding += 1
        connection.send(content: frame, completion: .contentProcessed { [weak self] error in
            Task { @MainActor in
                guard let self, self.connection != nil else { return }
                self.outstanding -= 1
                if error != nil { self.fail("连接已断开", kind: .transportClosed) }
            }
        })
    }
    func close() {
        deadline?.cancel()
        connection?.stateUpdateHandler = nil
        connection?.cancel()
        connection = nil
        mailbox?.stop()
        mailbox = nil
        pair = nil
    }
    private func fail(_ message: String, kind: FailureKind = .invalidSession) {
        close()
        failed(kind, message)
    }
}
