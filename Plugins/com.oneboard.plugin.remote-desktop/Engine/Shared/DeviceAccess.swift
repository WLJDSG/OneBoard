import CryptoKit
import Foundation
import LocalAuthentication
import Network

struct DeviceAccess: Codable, Equatable {
    enum Mode: UInt32, Codable { case ask, trusted, timed }
    let mode: Mode
    var grants: UInt32
    let display: String
    let issued: UInt64
    let expires: UInt64
    let wideArea: Bool
    var away: Bool?
    var preventIdle: Bool?
    var resumeOnLaunch: Bool?

    var awayDeadline: Date? {
        guard mode == .timed, away == true, live else { return nil }
        return Date(timeIntervalSince1970:Double(expires) / 1000)
    }

    static var now: UInt64 { UInt64(max(0, Date().timeIntervalSince1970 * 1000)) }
    func permissions(at instant: UInt64 = Self.now, verified: Bool) -> UInt32 {
        ob_remote_access_v1(mode.rawValue,grants,verified ? 1 : 0,instant,issued,expires)
    }
    var live: Bool { permissions(verified: true) != 0 }
}

enum DeviceProof {
    static func message(channel: String, session: UUID, nonce: String) -> Data {
        Data("OneBoard/connection/v1\n\(channel)\n\(session.uuidString)\n\(nonce)".utf8)
    }
    static func verify(_ encoded: String, publicKey: Data, challenge: Data) -> Bool {
        guard let bytes = Data(base64Encoded: encoded), bytes.count == 64,
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: publicKey) else { return false }
        return key.isValidSignature(bytes, for: challenge)
    }

    /// No reusable LAContext or approval token. Each proof includes both peers, a fresh host
    /// challenge and the exact viewer session. The response never crosses another pipe.
    static func prove(_ challenge: Data, context: LAContext) async throws -> String {
        context.touchIDAuthenticationAllowableReuseDuration = 0
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil),
              try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "验证身份以连接已配对的 Mac")
        else { throw MailboxFailure.authRequired }
        try Task.checkCancellation()
        let key = try await RemoteVault.shared.identity().signer
        return try key.signature(for: challenge).base64EncodedString()
    }
}

extension RemoteSession {
    func known(_ link: RemoteLink) -> SavedRemote? {
        savedPeers.first { $0.id == link.cloudID && $0.host == hosting }
    }

    /// Resolves a paired peer for either a reconnected session (`cloudID`) or a
    /// completed first-pairing session (`pairing.finished && pairing.channel`).
    func pairedDevice(for link: RemoteLink) -> SavedRemote? {
        if let id = link.cloudID {
            return savedPeers.first { $0.id == id && $0.host == hosting }
        }
        if link.pairing.finished, let channel = link.pairing.channel {
            return savedPeers.first { $0.id == channel && $0.host == hosting }
        }
        return nil
    }

    func matchedConnectedLink(for peer: SavedRemote) -> RemoteLink? {
        links.first {
            $0.connected && ($0.cloudID == peer.id || ($0.pairing.finished && $0.pairing.channel == peer.id))
        }
    }

    func proveIdentity(_ packet: SignalPacket, _ link: RemoteLink) {
        guard !hosting, let binding = known(link), packet.kind == .binding,
              packet.session == link.uuid, !link.approved, link.authentication == nil,
              UUID(uuidString: packet.value) != nil else { return }
        let context = LAContext()
        link.authentication = context
        let data = DeviceProof.message(channel: binding.id, session: packet.session, nonce: packet.value)
        status = "请在本机验证身份"
        link.savingTask = Task { [weak self,weak link] in
            do {
                let signature = try await DeviceProof.prove(data, context: context)
                guard let self, let link, self.active(link), self.known(link) != nil, !Task.isCancelled else { return }
                link.verified = true
                link.pipe.send(.init(session: packet.session,kind: .receipt,value: signature))
                self.status = "正在等待 Mac 响应"
            } catch {
                if let link { self?.remove(link,"本次身份验证未完成") }
            }
            context.invalidate()
        }
    }

    func offerWorker(_ url: URL, to peer: SavedRemote) {
        guard hosting, let link = matchedConnectedLink(for: peer),
              WorkerTransport.validatedHost(url) != nil else { status = "请先连接已配对的设备"; return }
        saveWorker(url, link: link, publish: true)
    }
    func saveWorker(_ url: URL, link: RemoteLink, publish: Bool) {
        guard let device = pairedDevice(for: link), WorkerTransport.validatedHost(url) != nil else { return }
        link.savingTask = Task { [weak self, weak link, pairingVault] in
            do {
                let peers = try await pairingVault.update(device.id, worker: url)
                guard let self, let link, self.active(link), !Task.isCancelled else { return }
                self.savedPeers = peers
                if publish { link.send(.init(kind: .worker, value: url.absoluteString)) }
                self.status = "已保存个人邀请服务"
            } catch { self?.status = "邀请服务未保存" }
        }
    }
    func clearWorkerEndpoint(_ endpoint: URL) {
        Task { [weak self, pairingVault] in
            guard let peers = try? await pairingVault.clearWorker(endpoint: endpoint), let self else { return }
            self.savedPeers = peers
        }
    }
}
