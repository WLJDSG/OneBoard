#!/bin/bash
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
repo="$(cd "$here/../../../.." && pwd)"
work="$repo/.build-work/remote/RelayChecks"
mkdir -p "$work"
cat > "$work/RelayChecks.swift" <<'SWIFT'
import CryptoKit
import Foundation

// An unconfigured app must reject the capability without entering any of
// these media paths. The production routing implementation stays in Rust.
func ob_remote_route_v1(_ flags: UInt32) -> Int32 { fatalError("Unexpected relay route") }
struct SignalPacket {
    enum Kind { case relay }
    let session: UUID
    let kind: Kind
    let value: String
    let generation: UInt64
}
@MainActor final class RemotePeer {
    func signal(_ packet: SignalPacket) { fatalError("Unexpected signal") }
    func replaceTransport(generation: UInt64, grant: RelayLease.Grant?) { fatalError("Unexpected transport") }
    func relayStopped() { fatalError("Unexpected active relay") }
}

/// Offline HTTP fixture. Compiled instead of WorkerMailbox for this executable only.
@MainActor
final class WorkerMailbox {
    static let endpoint = "personal.fixture.workers.dev"
    static let owner = String(repeating: "H", count: 32)
    static let viewer = String(repeating: "V", count: 32)
    static let session = String(repeating: "S", count: 32)
    static let account = String(repeating: "1", count: 32)
    let baseURL = URL(string: "https://personal.fixture.workers.dev")!
    let address: MailboxAddress
    let host: Bool
    let initial = WorkerTransport.now()
    var calls = [String]()
    var revoked = Set<String>()
    var onCredentials: (() async -> Void)?
    enum Fault { case none, stale, differentPeer, differentPeriod, stopped, redirect, tooLong }
    var fault = Fault.none

    init(host: Bool) {
        self.host = host
        address = MailboxAddress(localID: host ? Self.owner : Self.viewer,
                                 remoteID: host ? Self.viewer : Self.owner,
                                 channel: String(repeating: "a", count: 32))
    }

    func lease(approved: Bool = true, overage: Bool = true, domain: String? = nil,
               onStop: @escaping () -> Void = {}) throws -> RelayLease {
        try RelayLease(mailbox: self, consent: .init(accountID: Self.account, workerHost: domain ?? Self.endpoint,
                      approved: approved, acceptsOverage: overage), sessionID: Self.session,
                      epoch: 7, isHost: host, onStop: onStop)
    }

    func post(path: String, body: Data) async throws -> Data {
        calls.append(path)
        let request = try JSONSerialization.jsonObject(with: body) as! [String: Any]
        let first = String(repeating: "X", count: 43)
        let next = String(repeating: "Y", count: 43)
        let id = request["leaseID"] as? String ?? (path.contains(next) ? next : first)
        let generation = id == first ? 1 : 2
        // Use a shortened first lease to exercise overlapping generations without waiting.
        let end = initial + (generation == 1 ? 42_000 : 120_000)
        let now = WorkerTransport.now()
        func json(_ fields: [String: Any]) throws -> Data {
            try JSONSerialization.data(withJSONObject: fields)
        }
        switch path {
        case "/v1/relay/status":
            if fault == .stopped { throw MailboxFailure.revoked }
            precondition(request["accountID"] as? String == Self.account)
            var result: [String: Any] = [
                "policyVersion": 1, "serverTime": now, "periodEnd": initial + 600_000,
                "observedAt": fault == .stale ? initial - 100_000 : initial,
                "periodID": String(repeating: fault == .differentPeriod ? "B" : "A", count: 24)
            ]
            if request["leaseID"] != nil {
                result["lease"] = [
                    "leaseID": id, "sessionID": Self.session, "epoch": 7, "hostID": Self.owner,
                    "peerID": fault == .differentPeer ? String(repeating: "W", count: 32) : Self.viewer,
                    "generation": generation, "rateClass": "desktop", "expiresAt": end
                ] as [String: Any]
            }
            return try json(result)
        case "/v1/relay/leases", "/v1/relay/leases/" + first + "/renew":
            precondition(host && request["consentVersion"] as? Int == 1 && request["requestID"] != nil)
            let renewing = path.hasSuffix("/renew")
            if !renewing {
                precondition(request["sessionID"] as? String == Self.session && request["epoch"] as? Int == 7)
                precondition(request["peerID"] as? String == Self.viewer && request["rateClass"] as? String == "desktop")
            }
            return try json(["leaseID": renewing ? next : first, "policyVersion": 1,
                             "generation": renewing ? 2 : 1, "reservedBytes": 100,
                             "expiresAt": renewing ? initial + 120_000 : end])
        case "/v1/relay/leases/" + id + "/credentials":
            precondition(request["requestID"] != nil)
            await onCredentials?()
            let server: [String: Any] = [
                "urls": [fault == .redirect ? "turn:somewhere.invalid" : "turns:turn.cloudflare.com:443?transport=tcp"],
                "username": host ? "test-host" : "test-viewer",
                "credential": host ? "offline-host" : "offline-viewer"
            ]
            return try json(["iceServers": [server], "expiresAt": fault == .tooLong ? end + 1 : end - 5_000])
        case "/v1/relay/leases/" + id + "/release":
            revoked.insert(id)
            return try json(["closed": true])
        default:
            fatalError("Unexpected route")
        }
    }
}

@main
@MainActor
struct RelayChecks {
    static func main() async throws {
        let mac = WorkerMailbox(host: true)
        for (approved, overage) in [(false, true), (true, false)] {
            do { _ = try mac.lease(approved: approved, overage: overage); fatalError("Missing consent") }
            catch RelayLease.Failure.approvalRequired {}
        }
        do { _ = try mac.lease(domain: "other.fixture.workers.dev"); fatalError("Wrong deployment") }
        catch RelayLease.Failure.invalidBinding {}
        precondition(mac.calls.isEmpty)

        let mobile = WorkerMailbox(host: false)
        let verifier = Curve25519.Signing.PrivateKey()
        let expires = mac.initial + 600_000
        let statement = ["oneboard-relay-v1", "verified-account-v1", WorkerMailbox.account, WorkerMailbox.endpoint,
                         WorkerMailbox.owner, WorkerMailbox.viewer, String(expires)].joined(separator: "\n")
        let approval = RelayCoordinator.Authorization(
            consent: .init(accountID: WorkerMailbox.account, workerHost: WorkerMailbox.endpoint,
                           approved: true, acceptsOverage: true),
            expiresAt: expires, proof: try verifier.signature(for: Data(statement.utf8)))
        precondition(approval.verifies(pair: mac.address, endpoint: mac.baseURL, host: true,
                                       key: verifier.publicKey, at: mac.initial))
        precondition(approval.verifies(pair: mobile.address, endpoint: mobile.baseURL, host: false,
                                       key: verifier.publicKey, at: mac.initial))
        precondition(!approval.verifies(pair: mobile.address, endpoint: mobile.baseURL, host: true,
                                        key: verifier.publicKey, at: mac.initial))
        precondition(!approval.verifies(pair: mac.address, endpoint: mac.baseURL, host: true,
                                        key: verifier.publicKey, at: expires))
        precondition(!approval.verifies(pair: mac.address, endpoint: mac.baseURL, host: true,
                                        key: Curve25519.Signing.PrivateKey().publicKey, at: mac.initial))
        let denied = RelayCoordinator(mailbox: mac, authorization: approval, peer: RemotePeer(), session: UUID(),
                                      host: true, beginICE: { _ in false }, willSwitch: {})
        precondition(denied == nil && mac.calls.isEmpty)
        var stopped = 0
        let host = try mac.lease { stopped += 1 }
        let peer = try mobile.lease { stopped += 1 }
        do { _ = try await peer.reserve(); fatalError("Peer cannot reserve") }
        catch RelayLease.Failure.invalidBinding {}
        let issued = try await host.reserve()
        let wire = try JSONEncoder().encode(issued.invitation)
        let fields = try JSONSerialization.jsonObject(with: wire) as! [String: Any]
        precondition(Set(fields.keys) == ["leaseID", "generation"])
        let joined = try await peer.claim(JSONDecoder().decode(RelayLease.Invitation.self, from: wire))
        precondition(issued.credential != joined.credential && issued.username != joined.username)
        precondition(issued.renewAt < issued.expiresAt && issued.urls.count == 1)
        do { _ = try await peer.claim(issued.invitation); fatalError("Replay") }
        catch RelayLease.Failure.invalidBinding {}
        let renewed = try await host.renew()
        let received = try await peer.claim(renewed.invitation)
        precondition(received.invitation.generation == 2 && issued.invitation != renewed.invitation)
        try await host.verify()
        try await peer.verify()
        await host.release()
        await peer.release()
        await host.release()
        precondition(stopped == 0 && mac.revoked.count == 2 && mobile.revoked == mac.revoked)
        do { _ = try await host.renew(); fatalError("Released epoch") }
        catch RelayLease.Failure.inactive {}

        for fault: WorkerMailbox.Fault in [.stale, .differentPeer, .redirect, .tooLong] {
            let worker = WorkerMailbox(host: true)
            worker.fault = fault
            var count = 0
            let binding = try worker.lease { count += 1 }
            do { _ = try await binding.reserve(); fatalError("Unsafe grant") }
            catch is RelayLease.Failure {}
            precondition(count == 1)
            if fault == .stale { precondition(worker.calls == ["/v1/relay/status"]) }
            else { precondition(worker.revoked.count == 1) }
        }
        for fault: WorkerMailbox.Fault in [.stale, .differentPeriod, .stopped] {
            let worker = WorkerMailbox(host: true)
            var count = 0
            let binding = try worker.lease { count += 1 }
            _ = try await binding.reserve()
            worker.fault = fault
            do { try await binding.verify(); fatalError("Should have stopped") } catch {}
            precondition(count == 1 && worker.revoked.count == 1)
        }
        let delayed = WorkerMailbox(host: true)
        let cancelled = try delayed.lease { fatalError("Explicit release notified twice") }
        delayed.onCredentials = { [weak cancelled] in
            do { _ = try await cancelled?.reserve(); fatalError("Concurrent issue") }
            catch RelayLease.Failure.busy {}
            catch { fatalError("Unexpected state") }
            await cancelled?.release()
        }
        do { _ = try await cancelled.reserve(); fatalError("Late response") }
        catch RelayLease.Failure.inactive {}
        precondition(delayed.revoked.count == 1)
    }
}
SWIFT
nice -n 10 xcrun swiftc -swift-version 5 -target "$(uname -m)-apple-macosx15.0" -parse-as-library \
    "$here/RemoteMailbox.swift" "$here/SignalingEndpointResolver.swift" "$here/WorkerTransport.swift" "$here/RelayLease.swift" "$here/RelayCoordinator.swift" \
    "$work/RelayChecks.swift" -o "$work/RelayChecks"
"$work/RelayChecks"
echo "Remote desktop relay lease offline checks passed."
