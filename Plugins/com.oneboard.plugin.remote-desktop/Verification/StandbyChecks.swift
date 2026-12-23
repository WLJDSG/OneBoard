#if !REMOTE_EPHEMERAL_VAULT
#error("StandbyChecks requires an in-memory pairing vault")
#endif
import CoreGraphics
import CryptoKit
import Foundation
import Network
@preconcurrency import WebRTC

private final class StandbyRenderer: NSObject, RTCVideoRenderer {
    private let lock = NSLock()
    private var decoded = 0
    var count: Int { lock.withLock { decoded } }

    func setSize(_ size: CGSize) {}

    func renderFrame(_ frame: RTCVideoFrame?) {
        guard let frame, frame.width == 320, frame.height == 180 else { return }
        lock.withLock { decoded += 1 }
    }
}

/// Standalone executable. In-memory signalling calls the production invitation
/// and proof handlers. Only the viewer's authentication UI and the Mac's pixel
/// source are replaced. Both peers use native WebRTC with no STUN or relay.
@main @MainActor
enum StandbyChecks {
    struct Failure: Error, CustomStringConvertible {
        let description: String
        init(_ reason: String) { description = reason }
    }

    private static func require(_ condition: Bool, _ reason: String) throws {
        if !condition { throw Failure(reason) }
    }

    static func main() async {
        do {
            try await run()
            print("PASS standby: Ed25519, deny invalid grants, native WebRTC, synthetic H.264, expiry and revocation")
        } catch {
            print("FAIL standby: \(error)")
            exit(1)
        }
    }

    private static func run() async throws {
        // Use an isolated defaults domain as well as the in-memory pairing vault.
        try require(Bundle.main.bundleIdentifier == nil, "run as a bare CLI outside an app bundle")
        try require(UserDefaults.standard.object(forKey: AccessRecord.key) == nil,
                    "test process must have an isolated preferences domain")
        try require(RemoteMacSession.usable, "an unlocked local Mac session with secure input off is required")
        let displayID = CGMainDisplayID()
        guard let display = RemoteMacSession.identifier(displayID),
              RemoteMacSession.display(for: display) == displayID else {
            throw Failure("a unique, active, non-mirrored display is required")
        }

        let mac = RemoteIdentity()
        let viewer = RemoteIdentity()
        let binding = try mac.pair(with: viewer.invitation)
        let reverse = try viewer.pair(with: mac.invitation)
        try require(binding.channel == reverse.channel && binding.code == reverse.code, "pairing mismatch")
        let identity = try viewer.invitation
        let signer = try viewer.signer
        let host = RemoteSession()
        defer {
            host.stop()
            UserDefaults.standard.removeObject(forKey: AccessRecord.key)
        }
        // Deliberately avoid resumeStandby, which would open persistent pairing
        // storage and advertise real discovery services.
        host.hosting = true
        host.waiting = true
        host.savedPeers = [SavedRemote(id: binding.channel, name: "Synthetic viewer", host: true,
                                       remotePublic: identity.prefix(32), signingPublic: identity.suffix(32))]
        let now = DeviceAccess.now
        let grant = DeviceAccess(mode: .trusted, grants: 1, display: display,
                                 issued: now, expires: 0, wideArea: false)
        host.savedPeers[0].access = grant
        let mailbox = host.add(name: "Test listener", cloudID: binding.channel)
        try require(host.isIdleMailbox(mailbox) && host.mayInvite, "idle mailbox blocked pairing")
        mailbox.uuid = UUID()
        try require(!host.isIdleMailbox(mailbox) && !host.mayInvite, "pending request displaced")
        host.remove(mailbox, "")
        let manual = host.add(name: "Test request", cloudID: "unsaved")
        try require(!host.isIdleMailbox(manual) && !host.mayInvite, "manual invitation displaced")
        host.remove(manual, "")
        try checkSpaceChanges(host, display: displayID, grant: grant)
        try await checkDeparture(host, grant: grant)
        try reject(host, key: .init(), reason: "wrong signing key")
        try reject(host, key: signer, wrongSession: true, reason: "cross-session signature")
        try reject(host, key: signer, wideArea: true, reason: "LAN-only policy")
        host.savedPeers[0].access = DeviceAccess(mode: .timed, grants: 1, display: display,
                                                 issued: now - 1_000, expires: now, wideArea: false)
        try reject(host, key: signer, reason: "expired policy")
        try require(host.capture.resumes == 0 && host.capture.manualRequests == 0, "capture before valid grant")
        try await connect(host, grant: grant, key: signer)

        let directGrant = DeviceAccess(mode: .trusted, grants: 1, display: display,
                                       issued: now, expires: 0, wideArea: true)
        try await connect(host, grant: directGrant, key: signer)
        print("PASS WAN-authorized WebRTC loopback with direct candidates (STUN enabled on WAN)")

        // Cross the real network framing layer in both directions with a fresh session.
        try await reconnectOverIPv6(host, grant: grant, material: reverse, key: signer)
        try await checkMultiDeviceRevocationIsolation(host, display: display, grantA: grant, signerA: signer)
        let issued = DeviceAccess.now
        let shortGrant = DeviceAccess(mode: .timed, grants: 1, display: display,
                                      issued: issued, expires: issued + 8_000, wideArea: false, away: true, preventIdle: false)
        try await connect(host, grant: shortGrant, key: signer)
        try require(host.capture.resumes == 6 && host.capture.manualRequests == 0, "unexpected picker or resume")
        try interruptedPicker(host, grant: grant, expired: shortGrant)
    }

    private static func checkSpaceChanges(_ host: RemoteSession, display: CGDirectDisplayID,
                                          grant: DeviceAccess) throws {
        let link = host.add(name: "Desktop", cloudID: host.savedPeers[0].id)
        let other = host.add(name: "Observer", cloudID: nil)
        defer {
            host.controller = nil
            host.savedPeers[0].access = grant
            link.connected = false
            link.approved = false
            host.remove(other, "")
            host.remove(link, "")
        }
        host.display = display
        host.controller = link.id
        link.verified = true
        link.approved = true
        link.connected = true
        func apply(_ mask: UInt32, to identifier: String) {
            link.automatic = DeviceAccess(mode: .trusted, grants: mask, display: identifier,
                                          issued: grant.issued, expires: 0, wideArea: false)
            host.savedPeers[0].access = link.automatic
        }
        apply(1, to: grant.display)
        try require(!host.desktopAllowed(link), "view-only grant upgraded")
        apply(3, to: grant.display)
        try require(!host.desktopAllowed(link), "legacy document grant upgraded")
        try require(!host.mayFollowSpace(link), "document access followed a Space change")
        apply(11, to: UUID().uuidString)
        try require(!host.mayFollowSpace(link), "different display")
        apply(11, to: grant.display)
        try require(host.mayFollowSpace(link), "single desktop controller")
        link.suspended = true
        try require(!host.desktopAllowed(link), "background input accepted")
        link.suspended = false
        other.approved = true
        try require(!host.mayFollowSpace(link), "another approved viewer")
        other.approved = false
        host.savedPeers[0].access = grant
        try require(!host.mayFollowSpace(link), "revoked desktop grant")
    }

    // Exercise the production timer in a bare process. Do not request a power assertion.
    private static func checkDeparture(_ host: RemoteSession, grant: DeviceAccess) async throws {
        let power = host.power
        let until = Date().addingTimeInterval(0.28)
        let owner = host.savedPeers[0].id
        var expires = 0
        try require(!power.startAway(hours: 2, until: until, preventIdle: false) {}, "unexpected duration")
        try require(!power.startAway(hours: 1, until: .distantPast, preventIdle: false) {}, "expired standby")
        try require(power.startAway(hours: 8, until: until, preventIdle: false) {
            expires += 1
            host.powerOwner = nil
        }, "standby start")
        host.powerOwner = owner
        try require(power.awayUntil == until && !power.active, "standby must respect the earlier grant deadline")
        try require(!power.startAway(hours: 24, until: .distantFuture, preventIdle: false) {}, "standby extended")
        for _ in 0..<40 where expires == 0 { try await Task.sleep(for: .milliseconds(35)) }
        try require(expires == 1 && power.awayUntil == nil && host.powerOwner == nil &&
                    host.waiting && host.savedPeers.first?.access == grant, "standby expiry changed trust")
        try require(power.startAway(hours: 1, until: .distantFuture, preventIdle: false) {}, "standby restart")
        try require((power.awayUntil?.timeIntervalSinceNow ?? .infinity) <= 3600, "unbounded departure")
        host.powerOwner = owner
        host.savedPeers[0].access = nil
        _ = host.pruneStandby()
        try require(!host.waiting && power.awayUntil == nil && host.powerOwner == nil, "revocation kept standby")
        host.waiting = true
        host.savedPeers[0].access = grant
        try require(power.startAway(hours: 24, until: .distantFuture, preventIdle: false) {}, "start before pause")
        host.powerOwner = owner
        host.pauseStandby()
        try require(!host.waiting && power.awayUntil == nil && host.powerOwner == nil &&
                    host.savedPeers.first?.access == grant, "pause changed trust")
        host.waiting = true
        print("PASS departure: independent timer, grant cap, no renewal, expiry, revocation, pause")
    }

    private static func interruptedPicker(_ host: RemoteSession, grant: DeviceAccess,
                                          expired: DeviceAccess) throws {
        // SyntheticCapture synchronously reports a cancelled system picker.
        // Exercise a previous owner and an unconfirmed peer on the same host.
        host.savedPeers[0].access = grant
        let owner = host.add(name: "Test owner", cloudID: nil)
        owner.uuid = UUID()
        try require(host.authorize(owner), "synthetic owner approval")
        let epoch = host.event(OB_REMOTE_GRANT_CONTROL, owner)
        try require(epoch > 0, "synthetic control lease")
        host.controller = owner.id
        owner.epoch = UInt64(epoch)
        func cancelPicker() {
            let peer = host.add(name: "Test picker", cloudID: nil)
            peer.uuid = UUID()
            host.approve(peer)
        }
        cancelPicker()
        try require(host.capture.manualRequests == 1 && host.hosting && host.waiting &&
                    host.links.isEmpty && host.controller == nil && host.event(OB_REMOTE_CONTROLLER) == 0 &&
                    host.frames == nil && host.display == nil && !host.capture.running,
                    "interruption must release all inputs and shares, preserving existing standby")
        host.pauseStandby()
        cancelPicker()
        try require(!host.waiting && host.links.isEmpty, "interruption re-enabled paused standby")
        host.waiting = true
        host.savedPeers[0].access = expired
        cancelPicker()
        try require(!host.waiting && host.links.isEmpty && host.capture.manualRequests == 3,
                    "interruption kept expired standby")
        host.savedPeers[0].access = grant
        host.waiting = true
        host.stop()
        try require(!host.hosting && !host.waiting && host.links.isEmpty,
                    "explicit stop must end standby even with a live grant")
    }

    // Two RemoteSession instances, no submitted pairing code or prior invitation.
    // The test's synthetic identity signs only the exact nonce received over TLS.
    private static func reconnectOverIPv6(_ host: RemoteSession, grant: DeviceAccess,
                                          material: PairingMaterial, key: Curve25519.Signing.PrivateKey) async throws {
        host.savedPeers[0].access = grant
        let params = material.parameters()
        params.requiredLocalEndpoint = .hostPort(host: "::1", port: .any)
        let listener = try NWListener(using: params)
        let viewer = RemoteSession()
        defer { listener.cancel(); viewer.stop() }
        listener.newConnectionHandler = { connection in
            DispatchQueue.main.async {
                guard host.links.isEmpty else { connection.cancel(); return }
                let peer = host.add(name: "Synthetic viewer", cloudID: material.channel)
                peer.pipe.start(connection)
            }
        }
        listener.start(queue: .main)
        for _ in 0..<120 {
            if (listener.port?.rawValue ?? 0) > 0 { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        guard let port = listener.port, port.rawValue > 0 else { throw Failure("IPv6 listener unavailable") }
        let link = viewer.add(name: "Synthetic Mac", cloudID: material.channel)
        let session = UUID()
        link.uuid = session
        link.pipe.opened = { [weak link] in
            link?.pipe.send(.init(session:session,kind:.invite))
        }
        let receive = link.pipe.received
        link.pipe.received = { [weak link] packet in
            guard packet.kind == .binding else { receive(packet); return }
            guard let link, !link.verified, packet.session == session, UUID(uuidString:packet.value) != nil else { return }
            let proof = DeviceProof.message(channel: material.channel, session:session, nonce:packet.value)
            guard let bytes = try? key.signature(for:proof) else { return }
            link.verified = true
            link.pipe.send(.init(session:session,kind:.receipt,value:bytes.base64EncodedString()))
        }
        link.pipe.start(NWConnection(host:"::1", port:port, using:material.parameters()))
        for _ in 0..<300 {
            if viewer.connected && host.connected { break }
            if !viewer.active(link) { break }
            try await Task.sleep(for:.milliseconds(40))
        }
        guard let incoming = host.links.first, incoming.verified && incoming.connected && link.verified,
              incoming.automatic == grant, host.capture.manualRequests == 0, host.invitation.isEmpty,
              viewer.connected, let track = viewer.videoTrack else { throw Failure("trusted IPv6 TLS reconnection") }
        let renderer = StandbyRenderer()
        track.add(renderer)
        defer { track.remove(renderer) }
        for _ in 0..<100 {
            try require(host.capture.emit(), "trusted IPv6 capture")
            try await Task.sleep(for:.milliseconds(35))
            if renderer.count >= 2 { break }
        }
        try require(renderer.count >= 2, "trusted IPv6 media")
        viewer.requestControl()
        for _ in 0..<50 {
            if viewer.status == "Mac 未允许此操作" { break }
            try await Task.sleep(for:.milliseconds(40))
        }
        try require(viewer.status == "Mac 未允许此操作" && !viewer.controlling && host.controller == nil,
                    "trusted view-only control denial")
        host.pauseStandby()
        try require(!host.connected && host.links.isEmpty && !host.capture.running, "pause did not stop sharing")
        host.waiting = true
        print("PASS trusted IPv6 loopback TLS, nonce, native WebRTC, view-only denial, pause")
    }

    // Task 09: Revoking device A must terminate A and reject A's old proof without
    // affecting trusted device B, and endInvitation() must not stop standby.
    private static func checkMultiDeviceRevocationIsolation(_ host: RemoteSession,
                                                          display: String,
                                                          grantA: DeviceAccess,
                                                          signerA: Curve25519.Signing.PrivateKey) async throws {
        let macB = RemoteIdentity()
        let viewerB = RemoteIdentity()
        let pairB = try macB.pair(with: viewerB.invitation)
        let identityB = try viewerB.invitation
        let signerB = try viewerB.signer
        let grantB = DeviceAccess(mode: .trusted, grants: 1, display: display,
                                  issued: DeviceAccess.now, expires: 0, wideArea: false)
        let savedA = host.savedPeers[0]
        host.savedPeers = [savedA, SavedRemote(id: pairB.channel, name: "Peer B", host: true,
                                               remotePublic: identityB.prefix(32),
                                               signingPublic: identityB.suffix(32),
                                               access: grantB)]
        defer {
            host.savedPeers = [savedA]
        }
        // Calling endInvitation() while waiting must keep standby active.
        host.endInvitation()
        try require(host.waiting, "endInvitation stopped standby")

        // Connect A and verify frames.
        host.savedPeers[0].access = grantA
        let (linkA, sessionA, challengeA) = try challenge(host)
        let proofA = try signerA.signature(for: challengeA).base64EncodedString()
        linkA.pipe.received(SignalPacket(session: sessionA, kind: .receipt, value: proofA))
        try require(linkA.approved && host.active(linkA), "peer A approved")

        // Revoke A while A is active; B must stay authorized.
        host.savedPeers[0].access = nil
        host.enforceAccess()
        try require(!host.active(linkA) && host.savedPeers[1].access == grantB && host.waiting,
                    "revoking A affected B or standby")

        // A's old proof cannot auto-approve or start capture after revocation;
        // it may only sit pending manual Mac approval.
        let (relinkA, resessionA, rechallengeA) = try challenge(host)
        let reproofA = try signerA.signature(for: rechallengeA).base64EncodedString()
        relinkA.pipe.received(SignalPacket(session: resessionA, kind: .receipt, value: reproofA))
        try require(relinkA.verified && !relinkA.approved && relinkA.peer == nil &&
                    relinkA.automatic == nil && !host.capture.running && host.frames == nil,
                    "revoked peer A auto-approved or started capture")
        host.remove(relinkA, "test cleanup")

        // B can still authenticate and receive synthetic H.264 frames.
        let savedB = host.savedPeers[1]
        let linkB = host.add(name: savedB.name, cloudID: savedB.id)
        let sessionB = UUID()
        linkB.pipe.received(SignalPacket(session: sessionB, kind: .invite))
        guard let challengeB = linkB.challenge else { throw Failure("missing challenge for B") }
        let proofB = try signerB.signature(for: challengeB).base64EncodedString()
        linkB.pipe.received(SignalPacket(session: sessionB, kind: .receipt, value: proofB))
        guard let senderB = linkB.peer, linkB.verified, linkB.approved else {
            throw Failure("peer B denied after A was revoked")
        }
        let receiverB = RemotePeer(id: sessionB, host: false, wan: false)
        var openedB = false
        var videoB: RTCVideoTrack?
        receiverB.opened = { openedB = true }
        receiverB.track = { videoB = $0 }
        receiverB.signal = { [weak linkB] packet in linkB?.pipe.received(packet) }
        senderB.signal = { [weak receiverB] packet in receiverB?.receive(packet) }
        receiverB.start(frames: nil)
        defer { receiverB.close() }
        for _ in 0..<200 {
            if host.connected && openedB && videoB != nil { break }
            try await Task.sleep(for: .milliseconds(40))
        }
        guard let trackB = videoB, openedB, linkB.connected else {
            throw Failure("peer B media failed after A was revoked")
        }
        let rendererB = StandbyRenderer()
        trackB.add(rendererB)
        defer { trackB.remove(rendererB) }
        for _ in 0..<100 {
            try require(host.capture.emit(), "peer B capture stopped")
            try await Task.sleep(for: .milliseconds(35))
            if rendererB.count >= 2 { break }
        }
        try require(rendererB.count >= 2, "peer B frames missing after A was revoked")
        host.remove(linkB, "test cleanup")
        print("PASS multi-device revocation isolation: A revoked and blocked, B stays live")
    }

    private static func challenge(_ host: RemoteSession, wideArea: Bool = false) throws -> (RemoteLink, UUID, Data) {
        let saved = host.savedPeers[0]
        let link = host.add(name: saved.name, cloudID: saved.id)
        let session = UUID()
        link.wan = wideArea
        link.pipe.received(SignalPacket(session: session, kind: .invite))
        guard let bytes = link.challenge, link.uuid == session, host.active(link),
              !link.verified, !link.approved, link.peer == nil, host.frames == nil,
              !host.capture.running, let nonce = String(data: bytes, encoding: .utf8)?.split(separator: "\n").last,
              UUID(uuidString: String(nonce)) != nil,
              DeviceProof.message(channel: saved.id, session: session, nonce: String(nonce)) == bytes else {
            throw Failure("invalid challenge or premature approval")
        }
        return (link, session, bytes)
    }

    private static func reject(_ host: RemoteSession, key: Curve25519.Signing.PrivateKey,
                               wrongSession: Bool = false, wideArea: Bool = false, reason: String) throws {
        let (link, session, challenge) = try Self.challenge(host, wideArea: wideArea)
        let proof = wrongSession ? DeviceProof.message(channel: host.savedPeers[0].id, session: UUID(),
                                                       nonce: UUID().uuidString) : challenge
        let value = try key.signature(for: proof).base64EncodedString()
        link.pipe.received(SignalPacket(session: session, kind: .receipt, value: value))
        try require(!host.active(link) && link.challenge == nil && !link.approved && link.peer == nil &&
                    !host.capture.running && host.frames == nil && !host.connected, "accepted " + reason)
    }

    private static func connect(_ host: RemoteSession, grant: DeviceAccess,
                                key: Curve25519.Signing.PrivateKey) async throws {
        host.savedPeers[0].access = grant
        let (link, session, challenge) = try Self.challenge(host, wideArea: grant.wideArea)
        let value = try key.signature(for: challenge).base64EncodedString()
        // An unrelated receipt must not consume the outstanding challenge.
        link.pipe.received(SignalPacket(session: UUID(), kind: .receipt, value: value))
        try require(link.challenge == challenge && !link.verified && !host.capture.running, "wrong receipt session")
        link.pipe.received(SignalPacket(session: session, kind: .receipt, value: value))
        guard let sender = link.peer, link.verified, link.approved, link.automatic == grant,
              link.challenge == nil, host.capture.running, host.capture.manualRequests == 0 else {
            throw Failure("valid proof did not start automatic sharing")
        }

        // Both signal handlers are installed on the main actor before the first
        // SDP completion is delivered. Nothing opens a public TCP listener.
        let receiver = RemotePeer(id: session, host: false, wan: grant.wideArea)
        var opened = false
        var video: RTCVideoTrack?
        var failed = false
        receiver.opened = { opened = true }
        receiver.track = { video = $0 }
        receiver.failed = { _ in failed = true }
        receiver.signal = { [weak link] packet in link?.pipe.received(packet) }
        sender.signal = { [weak receiver] packet in receiver?.receive(packet) }
        receiver.start(frames: nil)
        defer { receiver.close() }
        for _ in 0..<200 {
            if failed || !host.active(link) || (host.connected && opened && video != nil) { break }
            try await Task.sleep(for: .milliseconds(40))
        }
        guard !failed, let track = video, opened, host.connected, link.connected else {
            throw Failure("native WebRTC failed to establish a viewing session")
        }
        try require(host.permitted(link, 1),
                    "missing view grant: usable=\(RemoteMacSession.usable), waiting=\(host.waiting), verified=\(link.verified), policy=\(host.known(link)?.access == link.automatic), resumable=\(host.capture.canResume)")
        try require(!host.permitted(link, 2) && !host.permitted(link, 4) &&
                    !link.transfer.canReceive() && !link.transfer.unattendedInbox() && host.controller == nil,
                    "view-only grant allowed extra capabilities")

        let renderer = StandbyRenderer()
        track.add(renderer)
        defer { track.remove(renderer) }
        for _ in 0..<100 {
            try require(host.capture.emit(), "synthetic capture stopped early")
            try await Task.sleep(for: .milliseconds(35))
            if renderer.count >= 2 { break }
        }
        try require(renderer.count >= 2, "synthetic H.264 frames did not decode")
        if grant.mode == .trusted {
            // Model a confirmed deletion of the local grant in memory. The real
            // Keychain-backed settings page is outside the scope of this test.
            host.savedPeers[0].access = nil
            host.enforceAccess()
        } else {
            // Let the production poller enforce the exact expiration boundary.
            for _ in 0..<220 {
                if !host.active(link) { break }
                try await Task.sleep(for: .milliseconds(50))
            }
            try require(DeviceAccess.now >= grant.expires, "session ended before grant expiry: \(host.status), usable=\(RemoteMacSession.usable)")
        }
        try require(!host.active(link) && !host.connected && !link.connected && link.peer == nil &&
                    host.frames == nil && host.display == nil && host.controller == nil &&
                    !host.capture.running && !host.capture.emit(), "session retained resources after revocation")
    }
}
