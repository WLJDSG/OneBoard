import Foundation

/// One instance per authenticated remote session and epoch. The host reserves the
/// shared budget. Each endpoint fetches its own short-lived TURN credential.
@MainActor
final class RelayLease {
    struct Consent {
        let accountID: String
        let workerHost: String
        let approved: Bool
        let acceptsOverage: Bool
    }

    /// The only part of a grant that may travel over the encrypted signalling channel.
    struct Invitation: Codable, Equatable, Sendable {
        let leaseID: String
        let generation: Int
    }

    struct Grant {
        let invitation: Invitation
        let urls: [String]
        let username: String
        let credential: String
        let expiresAt: Date
        let renewAt: Date
    }

    enum Failure: Error {
        case approvalRequired, invalidBinding, unavailable, busy, inactive, invalidResponse, unsafeCredential
    }

    private struct Receipt: Decodable {
        let leaseID: String
        let generation: Int
        let policyVersion: Int
        let expiresAt: Int64
        let reservedBytes: Int64
    }

    private struct BoundLease: Decodable {
        let leaseID: String
        let hostID: String
        let peerID: String
        let sessionID: String
        let epoch: Int
        let generation: Int
        let rateClass: String
        let expiresAt: Int64
    }

    private struct Status: Decodable {
        let policyVersion: Int
        let serverTime: Int64
        let observedAt: Int64
        let periodID: String
        let periodEnd: Int64
        let lease: BoundLease?
    }

    private struct Credentials: Decodable {
        struct Server: Decodable {
            let urls: [String]
            let username: String
            let credential: String
        }
        let iceServers: [Server]
        let expiresAt: Int64
    }

    private static let endpoint = "/v1/relay/leases"
    private static let destinations: Set<String> = [
        "turn:turn.cloudflare.com:3478?transport=udp",
        "turn:turn.cloudflare.com:3478?transport=tcp",
        "turn:turn.cloudflare.com:443?transport=udp",
        "turn:turn.cloudflare.com:80?transport=tcp",
        "turns:turn.cloudflare.com:5349?transport=tcp",
        "turns:turn.cloudflare.com:443?transport=tcp"
    ]

    private let mailbox: WorkerMailbox
    private let accountID: String
    private let sessionID: String
    private let isHost: Bool
    private let epoch: Int
    private let onStop: () -> Void
    private var busy = false
    private var closed = false
    private var current: Invitation?
    private var snapshot: Status?
    private var credentialEnd: Int64 = 0
    private var outstanding = [String: Int64]()
    private var poll: Task<Void, Never>?
    private var cutoff: Task<Void, Never>?
    private var revoking: Task<Void, Never>?

    init(mailbox: WorkerMailbox, consent: Consent, sessionID: String, epoch: Int, isHost: Bool,
         onStop: @escaping () -> Void) throws {
        guard consent.approved, consent.acceptsOverage else { throw Failure.approvalRequired }
        guard consent.accountID.utf8.count == 32,
              consent.accountID.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
              WorkerTransport.validatedHost(mailbox.baseURL) == consent.workerHost, mailbox.address.isValid,
              MailboxAddress.validID(sessionID), (1...9_007_199_254_740_991).contains(epoch) else {
            throw Failure.invalidBinding
        }
        self.mailbox = mailbox
        self.accountID = consent.accountID
        self.sessionID = sessionID
        self.epoch = epoch
        self.isHost = isHost
        self.onStop = onStop
    }

    deinit {
        poll?.cancel()
        cutoff?.cancel()
    }

    func reserve() async throws -> Grant {
        guard isHost, current == nil else { throw Failure.invalidBinding }
        return try await acquire(nil)
    }

    func renew() async throws -> Grant {
        guard isHost, current != nil else { throw Failure.invalidBinding }
        return try await acquire(nil)
    }

    func claim(_ invitation: Invitation) async throws -> Grant {
        guard !isHost, Self.valid(invitation.leaseID),
              invitation.generation == (current?.generation ?? 0) + 1 else { throw Failure.invalidBinding }
        return try await acquire(invitation)
    }

    /// Stop local relay media first. This is also used for explicit revocation,
    /// session exit and return to a verified direct connection.
    func release() async {
        await end(notify: false)
    }

    private static func valid(_ leaseID: String) -> Bool {
        leaseID.utf8.count == 43 && MailboxAddress.validID(leaseID)
    }

    private func open() throws {
        try Task.checkCancellation()
        guard !closed else { throw Failure.inactive }
    }

    private func read<T: Decodable>(_ path: String, _ fields: [String: Any]) async throws -> T {
        try open()
        let data = try await mailbox.post(path: path, body: JSONSerialization.data(withJSONObject: fields))
        guard data.count <= 16_384, let parsed = try? JSONDecoder().decode(T.self, from: data) else {
            throw Failure.invalidResponse
        }
        return parsed
    }

    /// The personal Worker runs the shared budget policy before issuing this
    /// response. Evidence is bound to this deployment, account, period and pair.
    private func status(_ invitation: Invitation?) async throws -> Status {
        var input: [String: Any] = ["accountID": accountID]
        if let invitation { input["leaseID"] = invitation.leaseID }
        let state: Status = try await read("/v1/relay/status", input)
        try open()
        let now = WorkerTransport.now()
        guard state.policyVersion == 1, MailboxAddress.validID(state.periodID),
              (now - 5_000...now + 5_000).contains(state.serverTime),
              state.observedAt <= state.serverTime, state.observedAt > now - 88_000,
              state.periodEnd > state.serverTime else { throw Failure.unavailable }
        if let last = snapshot {
            guard state.periodID == last.periodID, state.periodEnd == last.periodEnd,
                  state.observedAt >= last.observedAt, state.serverTime >= last.serverTime else {
                throw Failure.unavailable
            }
        }
        if let invitation {
            let address = mailbox.address
            guard let bound = state.lease, bound.sessionID == sessionID, bound.epoch == epoch,
                  bound.hostID == (isHost ? address.localID : address.remoteID),
                  bound.peerID == (isHost ? address.remoteID : address.localID),
                  bound.generation == invitation.generation, bound.leaseID == invitation.leaseID,
                  bound.expiresAt > state.serverTime, bound.expiresAt <= state.serverTime + 120_000,
                  bound.expiresAt < state.periodEnd, bound.rateClass == "desktop" else {
                throw Failure.invalidBinding
            }
        } else if state.lease != nil {
            throw Failure.invalidBinding
        }
        snapshot = state
        return state
    }

    private func requestLease() async throws -> Invitation {
        let previous = current
        _ = try await status(previous)
        var input: [String: Any] = ["requestID": UUID().uuidString, "consentVersion": 1]
        var path = Self.endpoint
        if let previous {
            path += "/" + previous.leaseID + "/renew"
        } else {
            input["sessionID"] = sessionID
            input["epoch"] = epoch
            input["peerID"] = mailbox.address.remoteID
            input["rateClass"] = "desktop"
        }
        let receipt: Receipt = try await read(path, input)
        guard Self.valid(receipt.leaseID), receipt.policyVersion == 1,
              receipt.generation == (previous?.generation ?? 0) + 1, receipt.reservedBytes > 0 else {
            throw Failure.invalidResponse
        }
        if closed || Task.isCancelled {
            await close([receipt.leaseID])
            throw Failure.inactive
        }
        outstanding[receipt.leaseID] = receipt.expiresAt
        return Invitation(leaseID: receipt.leaseID, generation: receipt.generation)
    }

    private func acquire(_ offer: Invitation?) async throws -> Grant {
        try open()
        guard !busy else { throw Failure.busy }
        busy = true
        defer { busy = false }
        do {
            let invite: Invitation
            if let offer { invite = offer } else { invite = try await requestLease() }
            let verified = try await status(invite)
            guard let lease = verified.lease else { throw Failure.invalidBinding }
            outstanding = outstanding.filter { $0.value > verified.serverTime }
            outstanding[invite.leaseID] = lease.expiresAt
            guard outstanding.count <= 2 else { throw Failure.invalidResponse }
            let response: Credentials = try await read(
                Self.endpoint + "/" + invite.leaseID + "/credentials", ["requestID": UUID().uuidString]
            )
            try open()
            let now = WorkerTransport.now()
            guard response.iceServers.count == 1, let server = response.iceServers.first,
                  (1...Self.destinations.count).contains(server.urls.count),
                  server.urls.allSatisfy(Self.destinations.contains),
                  [server.username, server.credential].allSatisfy({
                      (1...512).contains($0.utf8.count) && $0.utf8.allSatisfy { (33...126).contains($0) }
                  }),
                  response.expiresAt > now + 5_000, response.expiresAt <= lease.expiresAt else {
                throw Failure.unsafeCredential
            }
            current = invite
            credentialEnd = response.expiresAt
            try monitor(verified)
            return Grant(invitation: invite, urls: server.urls, username: server.username,
                         credential: server.credential,
                         expiresAt: Date(timeIntervalSince1970: Double(credentialEnd) / 1000),
                         renewAt: Date(timeIntervalSince1970: Double(lease.expiresAt - 43_000) / 1000))
        } catch {
            await end(notify: true)
            throw error
        }
    }

    /// Called on resumption and by the bounded poll. The independent cutoff
    /// remains armed while network requests are in flight.
    func verify() async throws {
        try open()
        guard let invite = current else { throw Failure.inactive }
        guard !busy else { throw Failure.busy }
        busy = true
        defer { busy = false }
        do {
            let latest = try await status(invite)
            try monitor(latest)
        } catch {
            await end(notify: true)
            throw error
        }
    }

    private func monitor(_ state: Status) throws {
        let now = WorkerTransport.now()
        let skew = max(0, state.serverTime - now)
        let remaining = min(credentialEnd, state.observedAt + 90_000) - now - skew - 2_000
        guard remaining > 0 else { throw Failure.inactive }
        cutoff?.cancel()
        cutoff = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(remaining)) } catch { return }
            guard !Task.isCancelled else { return }
            await self?.end(notify: true)
        }
        poll?.cancel()
        poll = Task { [weak self] in
            let delay = min(15_000, max(2_000, remaining / 2))
            do { try await Task.sleep(for: .milliseconds(delay)) } catch { return }
            guard !Task.isCancelled else { return }
            self?.poll = nil
            try? await self?.verify()
        }
    }

    private func end(notify: Bool) async {
        if closed {
            await revoking?.value
            return
        }
        closed = true
        poll?.cancel()
        cutoff?.cancel()
        let leases = Array(outstanding.keys)
        outstanding.removeAll()
        revoking = Task { await self.close(leases) }
        if notify { onStop() }
        await revoking?.value
    }

    private func close(_ leases: [String]) async {
        guard !leases.isEmpty else { return }
        // Cancellation of an initiating task must not cancel revocation itself.
        await Task { [mailbox] in
            for lease in leases {
                _ = try? await mailbox.post(path: Self.endpoint + "/" + lease + "/release", body: Data("{}".utf8))
            }
        }.value
    }
}
