import CryptoKit
import Foundation

/// An optional authenticated negotiation layered over an already approved
/// session. All control messages travel over the existing sealed signalling pipe.
@MainActor
final class RelayCoordinator {
    struct Authorization {
        let consent: RelayLease.Consent
        let expiresAt: Int64
        let proof: Data

        @MainActor fileprivate func valid(for mailbox: WorkerMailbox, host: Bool) -> Bool {
            let now = WorkerTransport.now()
            let pair = mailbox.address
            guard let encoded = Bundle.main.object(forInfoDictionaryKey: "OneBoardRelayVerificationKey") as? String,
                  let bytes = Data(remoteBase64URL: encoded), bytes.count == 32,
                  let verifier = try? Curve25519.Signing.PublicKey(rawRepresentation: bytes) else { return false }
            return verifies(pair: pair, endpoint: mailbox.baseURL, host: host, key: verifier, at: now)
        }

        func verifies(pair: MailboxAddress, endpoint: URL, host: Bool, key: Curve25519.Signing.PublicKey,
                      at now: Int64) -> Bool {
            guard consent.approved, consent.acceptsOverage, pair.isValid,
                  WorkerTransport.validatedHost(endpoint) == consent.workerHost,
                  expiresAt > now + 125_000, expiresAt <= now + 30 * 86_400_000 else { return false }
            let message = [
                "oneboard-relay-v1", "verified-account-v1", consent.accountID, consent.workerHost,
                host ? pair.localID : pair.remoteID, host ? pair.remoteID : pair.localID, String(expiresAt)
            ].joined(separator: "\n")
            return key.isValidSignature(proof, for: Data(message.utf8))
        }
    }

    private struct Transition: Codable {
        enum Kind: String, Codable { case prepare, ready }
        let kind: Kind
        let next: UInt64
        let invitation: RelayLease.Invitation?
    }

    private enum Phase { case direct, waiting, acquiring, preparing, relayed, returning, stopped }
    private let mailbox: WorkerMailbox
    private let authorization: Authorization
    private let host: Bool
    private let session: UUID
    private let beginICE: (UInt64) -> Bool
    private let willSwitch: () -> Void
    private weak var peer: RemotePeer?
    private var lease: RelayLease?
    private var phase = Phase.direct
    private var generation: UInt64 = 1
    private var pending: RelayLease.Grant?
    private var operation: Task<Void, Never>?
    private var renewal: Task<Void, Never>?
    private var timeout: Task<Void, Never>?
    private var revoking: Task<Void, Never>?

    init?(mailbox: WorkerMailbox, authorization: Authorization, peer: RemotePeer, session: UUID, host: Bool,
          beginICE: @escaping (UInt64) -> Bool, willSwitch: @escaping () -> Void) {
        guard authorization.valid(for: mailbox, host: host) else { return nil }
        self.mailbox = mailbox
        self.authorization = authorization
        self.session = session
        self.host = host
        self.peer = peer
        self.beginICE = beginICE
        self.willSwitch = willSwitch
        lease = try? RelayLease(mailbox: mailbox, consent: authorization.consent,
                                sessionID: session.uuidString, epoch: 1, isHost: host) { [weak self] in
            self?.abort()
        }
        guard lease != nil else { return nil }
    }

    var signalingNeeded: Bool { phase != .stopped }
    var switching: Bool { phase == .waiting || phase == .acquiring || phase == .preparing || phase == .returning }

    /// Only called after authenticated SDP has been applied. A missing signal,
    /// rejected permission or a failed authentication cannot trigger billing.
    func iceFailed() -> Bool {
        if switching { return true }
        guard phase == .direct || phase == .relayed else { return false }
        if !host {
            phase = .waiting
            willSwitch()
            armDeadline()
        } else if phase == .relayed {
            retryDirect()
        } else {
            acquire(renew: false)
        }
        return true
    }

    func retryDirect() {
        guard host, phase == .relayed else { return }
        renewal?.cancel()
        phase = .returning
        willSwitch()
        armDeadline()
        send(.prepare, nil)
    }

    private func acquire(renew: Bool) {
        guard authorization.valid(for: mailbox, host: host), let lease else { abort(); return }
        phase = .acquiring
        willSwitch()
        armDeadline()
        operation = Task { [weak self] in
            do {
                let grant: RelayLease.Grant
                if renew { grant = try await lease.renew() }
                else { grant = try await lease.reserve() }
                guard let self, !Task.isCancelled, phase == .acquiring else { return }
                pending = grant
                phase = .preparing
                send(.prepare, grant.invitation)
            } catch { self?.abort() }
        }
    }

    private func armDeadline() {
        timeout?.cancel()
        timeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(18)) } catch { return }
            if !Task.isCancelled { self?.abort() }
        }
    }

    private func send(_ kind: Transition.Kind, _ invitation: RelayLease.Invitation?) {
        let message = Transition(kind: kind, next: generation + 1, invitation: invitation)
        guard let data = try? JSONEncoder().encode(message), let peer else { abort(); return }
        peer.signal(SignalPacket(session: session, kind: .relay, value: String(decoding: data, as: UTF8.self),
                                 generation: generation))
    }

    func receive(_ packet: SignalPacket) {
        guard phase != .stopped, packet.kind == .relay, packet.session == session, packet.generation == generation,
              packet.value.utf8.count <= 512,
              let transition = try? JSONDecoder().decode(Transition.self, from: Data(packet.value.utf8)),
              transition.next == generation + 1 else { return }
        if host {
            guard transition.kind == .ready, phase == .preparing || phase == .returning,
                  transition.invitation == pending?.invitation else { return }
            commit(pending)
            return
        }
        guard transition.kind == .prepare, phase == .waiting || phase == .direct || phase == .relayed else { return }
        if let invitation = transition.invitation {
            guard let lease, authorization.valid(for: mailbox, host: host) else { abort(); return }
            phase = .acquiring
            willSwitch()
            armDeadline()
            operation = Task { [weak self] in
                do {
                    let grant = try await lease.claim(invitation)
                    guard let self, !Task.isCancelled, phase == .acquiring else { return }
                    send(.ready, invitation)
                    commit(grant)
                } catch { self?.abort() }
            }
        } else if generation > 1 {
            phase = .returning
            willSwitch()
            send(.ready, nil)
            commit(nil)
        }
    }

    private func commit(_ grant: RelayLease.Grant?) {
        guard phase != .stopped, let peer, beginICE(generation + 1) else { abort(); return }
        timeout?.cancel()
        pending = nil
        generation += 1
        if let grant {
            guard grant.expiresAt.timeIntervalSinceNow > 10,
                  ob_remote_route_v1(2 | 4 | 32 | 64 | 128 | 256) == 4 else { abort(); return }
            phase = .relayed
            if host {
                let delay = max(0, grant.renewAt.timeIntervalSinceNow)
                renewal = Task { [weak self] in
                    do { try await Task.sleep(for: .seconds(delay)) } catch { return }
                    guard let self, !Task.isCancelled, phase == .relayed else { return }
                    self.acquire(renew: true)
                }
            }
        } else {
            phase = .stopped
        }
        // Replacing the entire transport ensures an old TURN allocation cannot
        // continue carrying traffic past cutover, even if ICE retained its pair.
        peer.replaceTransport(generation: generation, grant: grant)
        if grant == nil { stop() }
    }

    private func abort() {
        guard phase != .stopped else { return }
        peer?.relayStopped()
        stop()
    }

    func stop() {
        phase = .stopped
        timeout?.cancel()
        renewal?.cancel()
        operation?.cancel()
        pending = nil
        if let lease {
            self.lease = nil
            revoking = Task { await lease.release() }
        }
    }

    func release() async {
        stop()
        await revoking?.value
    }
}
