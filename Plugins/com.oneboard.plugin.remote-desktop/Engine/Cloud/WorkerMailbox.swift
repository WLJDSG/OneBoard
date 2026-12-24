import CryptoKit
import Foundation

/// A single paired channel on a device-wide authenticated WebSocket. Handlers
/// receive only opaque ciphertext; transport sender IDs are not session grants.
@MainActor
final class WorkerMailbox: RemoteMailbox {
    /// Device identity is independent of the pair-specific encrypted channel ID.
    nonisolated static func deviceID(_ signingPublic: Data) -> String {
        SHA256.hash(data: signingPublic).prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    enum SignalKind: String {
        case invite, offer, answer, candidate, cancel
    }

    private let id = UUID()
    let baseURL: URL
    private let signingKey: Curve25519.Signing.PrivateKey
    let address: MailboxAddress
    fileprivate let onData: (Data) -> Void
    private let onError: (String) -> Void
    private weak var link: WorkerLink?

    init(baseURL: URL, signingKey: Curve25519.Signing.PrivateKey,
         localID: String, remoteID: String, channel: String,
         onData: @escaping (Data) -> Void, onError: @escaping (String) -> Void) {
        self.baseURL = baseURL
        self.signingKey = signingKey
        self.address = MailboxAddress(localID: localID, remoteID: remoteID, channel: channel)
        self.onData = onData
        self.onError = onError
    }

    func start() {
        guard link == nil else { return }
        do {
            link = try WorkerLink.attach(self, id: id, url: baseURL, key: signingKey)
        } catch {
            onError((error as? MailboxFailure ?? .unavailable).rawValue)
        }
    }

    func stop() {
        link?.detach(id)
        link = nil
    }

    deinit {
        let identifier = id
        Task { @MainActor in WorkerLink.remove(identifier) }
    }

    func send(_ encrypted: Data) { send(encrypted, kind: .offer) }

    func send(_ encrypted: Data, kind: SignalKind) {
        guard let link else { return onError(MailboxFailure.unavailable.rawValue) }
        do { try link.send(id, bytes: encrypted, kind: kind) }
        catch { failed(error as? MailboxFailure ?? .invalidMessage) }
    }

    /// Use after an owner has explicitly verified the peer's public key.
    func registerPeer(publicKey: Data, role: String = "viewer") async throws {
        guard publicKey.count == 32, ["viewer", "host"].contains(role) else {
            throw MailboxFailure.invalidBinding
        }
        let data = try JSONEncoder().encode(["publicKey": publicKey.remoteBase64URL, "role": role])
        let reply = try await request("/v1/devices/" + address.remoteID, method: "PUT", body: data)
        let receipt = try JSONDecoder().decode([String: String].self, from: reply)
        guard receipt["deviceID"] == address.remoteID, receipt["role"] == role else {
            throw MailboxFailure.invalidMessage
        }
    }

    func revokePeer() async throws {
        let reply = try await request("/v1/devices/" + address.remoteID + "/revoke",
                                      method: "POST", body: Data("{}".utf8))
        guard try JSONDecoder().decode([String: Bool].self, from: reply)["revoked"] == true else {
            throw MailboxFailure.invalidMessage
        }
        stop()
    }

    /// Only the relay and usage endpoints share this ticket. Choosing an
    /// arbitrary URL, changing host or managing cloud resources is not allowed.
    func post(path: String, body: Data) async throws -> Data {
        let method: String
        switch path {
        case "/v1/usage": method = "PUT"
        case "/v1/usage/unavailable", "/v1/relay/leases", "/v1/relay/status", "/v1/turn-credentials": method = "POST"
        default:
            let parts = path.split(separator: "/", omittingEmptySubsequences: false)
            guard parts.count == 6, path.hasPrefix("/v1/relay/leases/"),
                  parts[4].count == 43, MailboxAddress.validID(String(parts[4])),
                  ["renew", "credentials", "release"].contains(String(parts[5])) else {
                throw MailboxFailure.invalidMessage
            }
            method = "POST"
        }
        return try await request(path, method: method, body: body)
    }

    private func request(_ path: String, method: String, body: Data) async throws -> Data {
        guard let link else { throw MailboxFailure.unavailable }
        let result = try await link.request(id, path: path, method: method, body: body)
        guard link === self.link else { throw CancellationError() }
        return result
    }

    fileprivate func failed(_ error: MailboxFailure) {
        stop()
        onError(error.rawValue)
    }
}

private struct WorkerFrame: Codable {
    let senderID: String?
    let targetID: String
    let sessionID: String
    let messageID: String
    let kind: String
    let ciphertext: String?

    func encoded() throws -> URLSessionWebSocketTask.Message {
        let bytes = try JSONEncoder().encode(self)
        guard bytes.count <= 65_536 else { throw MailboxFailure.invalidMessage }
        return .string(String(decoding: bytes, as: UTF8.self))
    }
}

/// A new device ticket invalidates the previous one. Share one login, stream,
/// renewal timer and bounded writer across up to three simultaneous peers.
@MainActor
private final class WorkerLink {
    private final class Member {
        weak var owner: WorkerMailbox?
        var outbox = MailboxOutbox()
        init(_ owner: WorkerMailbox) { self.owner = owner }
    }

    private static var links: [String: WorkerLink] = [:]
    private let registryID: String
    private let device: String
    private let key: Curve25519.Signing.PrivateKey
    private let transport: WorkerTransport
    private var members: [UUID: Member] = [:]
    private var reader: Task<Void, Never>?
    private var writer: Task<Void, Never>?
    private var rotation: Task<Void, Never>?
    private var authentication: Task<WorkerTransport.Ticket, Error>?
    private var stream: URLSessionWebSocketTask?
    private var rotating = false
    private var requests = 0

    private init(id: String, device: String, key: Curve25519.Signing.PrivateKey,
                 transport: WorkerTransport) {
        self.registryID = id
        self.device = device
        self.key = key
        self.transport = transport
    }

    static func attach(_ mailbox: WorkerMailbox, id: UUID, url: URL,
                       key: Curve25519.Signing.PrivateKey) throws -> WorkerLink {
        let binding = mailbox.address
        guard binding.isValid, let host = WorkerTransport.validatedHost(url) else {
            throw MailboxFailure.invalidBinding
        }
        let tag = host + "/" + binding.localID
        let link: WorkerLink
        if let current = links[tag] {
            guard current.key.publicKey.rawRepresentation == key.publicKey.rawRepresentation,
                  current.members.count < 3,
                  !current.members.values.contains(where: { $0.owner?.address == binding }) else {
                throw MailboxFailure.invalidBinding
            }
            link = current
        } else {
            guard links.count < 4, let transport = WorkerTransport(baseURL: url) else {
                throw MailboxFailure.unavailable
            }
            link = WorkerLink(id: tag, device: binding.localID, key: key, transport: transport)
            links[tag] = link
        }
        link.members[id] = Member(mailbox)
        if link.reader == nil { link.connect() }
        return link
    }

    static func remove(_ id: UUID) {
        links.values.first(where: { $0.members[id] != nil })?.detach(id)
    }

    func detach(_ id: UUID) {
        guard members.removeValue(forKey: id) != nil, members.isEmpty else { return }
        Self.links[registryID] = nil
        reader?.cancel()
        authentication?.cancel()
        authentication = nil
        endStream()
        transport.close()
    }

    private func endStream() {
        rotation?.cancel()
        rotation = nil
        writer?.cancel()
        writer = nil
        stream?.cancel(with: .goingAway, reason: nil)
        stream = nil
    }

    func request(_ id: UUID, path: String, method: String, body: Data) async throws -> Data {
        guard requests < 4, let authentication, members[id] != nil else {
            throw MailboxFailure.unavailable
        }
        requests += 1
        defer { requests -= 1 }
        let token = try await authentication.value
        guard members[id] != nil else { throw CancellationError() }
        return try await transport.request(path, method: method, body: body, using: token, deviceID: device)
    }

    private func connect() {
        rotating = false
        let login = Task { [transport, device, key] in
            try await transport.login(deviceID: device, key: key)
        }
        authentication = login
        reader = Task { [weak self] in
            do {
                let ticket = try await login.value
                try Task.checkCancellation()
                guard let self, !members.isEmpty else { return }
                let socket = try transport.socket(using: ticket, deviceID: device)
                stream = socket
                rotate(before: ticket.expiresAt)
                drain()
                while !Task.isCancelled && socket === stream {
                    let message = try await socket.receive()
                    try Task.checkCancellation()
                    guard socket === stream else { return }
                    try await deliver(message, from: socket)
                }
            } catch {
                guard !Task.isCancelled, let self else { return }
                endStream()
                if rotating && !members.isEmpty { connect() }
                else { fail(error as? MailboxFailure ?? .unavailable) }
            }
        }
    }

    private func rotate(before expiry: Int64) {
        let delay = max(1_000, expiry - WorkerTransport.now() - 30_000)
        rotation = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(delay)) }
            catch { return }
            guard let self, !Task.isCancelled else { return }
            rotating = true
            stream?.cancel(with: .goingAway, reason: nil)
        }
    }

    func send(_ id: UUID, bytes: Data, kind: WorkerMailbox.SignalKind) throws {
        guard let member = members[id] else { throw MailboxFailure.unavailable }
        try member.outbox.enqueue(bytes, kind: kind.rawValue)
        drain()
    }

    private func drain() {
        guard writer == nil, let socket = stream, !rotating else { return }
        writer = Task { [weak self] in
            guard let self else { return }
            defer { if stream === socket { writer = nil } }
            do {
                while !Task.isCancelled && stream === socket && !rotating {
                    guard let member = members.values.first(where: { $0.owner != nil && !$0.outbox.items.isEmpty }),
                          let target = member.owner?.address, let item = member.outbox.items.first else { return }
                    guard item.expires > Date() else { throw MailboxFailure.expired }
                    let frame = WorkerFrame(senderID: nil, targetID: target.remoteID, sessionID: target.channel,
                                            messageID: item.id, kind: item.kind, ciphertext: item.bytes.remoteBase64URL)
                    try await socket.send(frame.encoded())
                    member.outbox.confirm(item.id)
                }
            } catch {
                guard !Task.isCancelled, stream === socket, !rotating else { return }
                fail(error as? MailboxFailure ?? .unavailable)
            }
        }
    }

    private func deliver(_ data: URLSessionWebSocketTask.Message,
                         from socket: URLSessionWebSocketTask) async throws {
        guard case .string(let string) = data, string.utf8.count <= 65_536,
              let frame = try? JSONDecoder().decode(WorkerFrame.self, from: Data(string.utf8)),
              frame.targetID == device, let from = frame.senderID,
              MailboxAddress.validID(frame.messageID),
              WorkerMailbox.SignalKind(rawValue: frame.kind) != nil,
              let owner = members.values.compactMap(\.owner).first(where: {
                  $0.address.channel == frame.sessionID && $0.address.remoteID == from
              }),
              let text = frame.ciphertext, let bytes = Data(remoteBase64URL: text),
              (24...48_128).contains(bytes.count) else { return }
        owner.onData(bytes)
        guard stream === socket, !Task.isCancelled else { return }
        let ack = WorkerFrame(senderID: nil, targetID: from, sessionID: frame.sessionID,
                              messageID: frame.messageID, kind: "ack", ciphertext: nil)
        try await socket.send(ack.encoded())
    }

    private func fail(_ error: MailboxFailure) {
        let owners = members.values.compactMap(\.owner)
        for id in Array(members.keys) { detach(id) }
        for owner in owners { owner.failed(error) }
    }
}
