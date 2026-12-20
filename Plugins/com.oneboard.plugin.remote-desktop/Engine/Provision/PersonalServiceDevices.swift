import CryptoKit
import Foundation

/// Management requests use the selected pair and the locally verified owner.
/// They must never use an endpoint or public key supplied by a signal packet.
@MainActor
enum PersonalServiceDevices {
    private static func mailbox(for peer: SavedRemote, service: PersonalServiceBinding) async throws -> WorkerMailbox {
        let saved = try await RemoteVault.shared.list()
        guard peer.host, peer.signingPublic.count == 32,
              saved.contains(where: { $0.id == peer.id && $0.host &&
                  $0.signingPublic == peer.signingPublic && $0.worker == peer.worker }) else {
            throw MailboxFailure.invalidBinding
        }
        let signer = try await RemoteVault.shared.identity().signer
        let owner = WorkerMailbox.deviceID(signer.publicKey.rawRepresentation)
        try service.validate(owner: owner)
        try Task.checkCancellation()
        return WorkerMailbox(baseURL: service.endpoint, signingKey: signer, localID: owner,
                             remoteID: WorkerMailbox.deviceID(peer.signingPublic), channel: peer.id,
                             onData: { _ in }, onError: { _ in })
    }

    static func register(_ peer: SavedRemote, service: PersonalServiceBinding,
                         connected: () -> Bool) async throws {
        let client = try await mailbox(for: peer, service: service)
        guard peer.worker == nil, connected() else { throw MailboxFailure.invalidBinding }
        client.start()
        defer { client.stop() }
        try await client.registerPeer(publicKey: peer.signingPublic, role: "viewer")
    }

    /// Invoke only for a locally confirmed device removal, before forgetting the
    /// paired identity. A failed cloud request leaves the record available for retry.
    @discardableResult
    static func revoke(_ peer: SavedRemote) async throws -> Bool {
        guard peer.host, let endpoint = peer.worker else { return false }
        guard let service = try await PersonalServiceStore.shared.load(), service.endpoint == endpoint else {
            throw MailboxFailure.invalidBinding
        }
        let client = try await mailbox(for: peer, service: service)
        client.start()
        defer { client.stop() }
        try await client.revokePeer()
        return true
    }
}
