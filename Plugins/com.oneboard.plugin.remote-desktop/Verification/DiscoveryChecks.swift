#if REMOTE_EPHEMERAL_VAULT && !REMOTE_POLICY_TESTS && os(macOS)
import CoreGraphics
import CryptoKit
import Foundation
import Network
@preconcurrency import WebRTC

private final class DiscoveryRenderer: NSObject, RTCVideoRenderer {
    private let lock = NSLock()
    private var decoded = 0
    var count: Int { lock.withLock { decoded } }
    func setSize(_ size: CGSize) {}
    func renderFrame(_ frame: RTCVideoFrame?) {
        guard let frame, frame.width == 320, frame.height == 180 else { return }
        lock.withLock { decoded += 1 }
    }
}

/// Optional standalone test using real local Bonjour, OPAQUE, TLS and WebRTC.
/// Two independent in-memory vaults and synthetic pixels only. No test service
/// name, endpoint, public key, code or peer-supplied error enters the output.
@main @MainActor
enum DiscoveryChecks {
    private struct Failure: Error { let step: String }

    private static func require(_ ok: Bool, _ step: String) throws {
        if !ok { throw Failure(step: step) }
    }

    private static func wait(_ step: String, seconds: Int = 16,
                             until ready: () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(seconds))
        while !ready() {
            try require(ContinuousClock.now < deadline, step)
            try await Task.sleep(for: .milliseconds(40))
        }
    }

    static func main() async {
        do {
            try await run()
            print("PASS Bonjour: QR once, PIN trust, signed receipt, unattended reconnect and revocation")
        } catch let error as Failure {
            print("FAIL Bonjour: " + error.step)
            exit(1)
        } catch {
            print("FAIL Bonjour: isolated identity or transport error")
            exit(1)
        }
    }

    private static func run() async throws {
        let defaults = UserDefaults.standard
        let pauseKey = "remote.standbyPaused"
        try require(Bundle.main.bundleIdentifier == nil && !CloudMailbox.isConfigured &&
                    defaults.object(forKey: AccessRecord.key) == nil && defaults.object(forKey: pauseKey) == nil,
                    "requires a bare CLI with isolated preferences and no cloud transport")
        try require(RemoteMacSession.usable && RemoteMacSession.identifier(CGMainDisplayID()) != nil,
                    "requires an unlocked console and an active non-mirrored display")
        let host = RemoteSession()
        let viewer = RemoteSession()
        defer {
            viewer.stop()
            host.stop()
            defaults.removeObject(forKey: AccessRecord.key)
            defaults.removeObject(forKey: pauseKey)
        }
        host.hosting = true
        host.capture.acceptsPicker = true
        let local = try await host.pairingVault.identity()
        let remote = try await viewer.pairingVault.identity()
        let viewerKey = try remote.invitation
        let hostKey = try local.invitation
        try require(viewerKey != hostKey && viewerKey.count == 64 && hostKey.count == 64,
                    "paired identities are not isolated")
        let channel = try remote.pair(with: hostKey).channel
        try await connect(host, viewer, key: viewerKey, trust: false, decline: true)
        try await connect(host, viewer, key: viewerKey, trust: false)
        let temporaryHosts = try await host.pairingVault.list()
        let temporaryViewers = try await viewer.pairingVault.list()
        try require(temporaryHosts.isEmpty && temporaryViewers.isEmpty && host.savedPeers.isEmpty &&
                    viewer.savedPeers.isEmpty && !host.waiting && viewer.pairingResult == nil,
                    "one-time approval persisted a pairing")
        print("PASS Bonjour QR: one-time session, synthetic video, no saved peers")

        try await connect(host, viewer, key: viewerKey, trust: true)
        let hosts = try await host.pairingVault.list()
        let viewers = try await viewer.pairingVault.list()
        guard hosts.count == 1, viewers.count == 1, let stored = hosts.first, let saved = viewers.first,
              stored.host, !saved.host, stored.id == channel, saved.id == channel,
              stored.remotePublic + stored.signingPublic == viewerKey,
              saved.remotePublic + saved.signingPublic == hostKey, saved.pendingReceipt == nil,
              saved.wakeOnDemand == true, let access = stored.access,
              access.live, access.mode == .trusted, access.grants == 1, !access.wideArea,
              host.waiting, host.capture.manualRequests == 2 else {
            throw Failure(step: "signed receipt or scoped authorization did not persist")
        }
        print("PASS Bonjour PIN: OPAQUE, signed receipt, view-only standby")
        try await reconnect(host, viewer, stored: stored, saved: saved, signer: remote.signer)
    }

    private static func connect(_ host: RemoteSession, _ viewer: RemoteSession,
                                key: Data, trust: Bool, decline: Bool = false) async throws {
        viewer.browse()
        host.invite()
        try await wait("host did not publish both invitation services") {
            !host.invitation.isEmpty && RemoteShortCode.valid(host.shortPIN)
        }
        guard let material = PairingMaterial(host.invitation) else { throw Failure(step: "invalid invitation") }
        if trust {
            let name = RemoteShortCode.serviceName(for: material)
            try await wait("PIN service not found via Bonjour") { viewer.pinTargets.contains { $0.name == name } }
            let matches = viewer.pinTargets.filter { $0.name == name }
            guard matches.count == 1, let target = matches.first else {
                throw Failure(step: "ambiguous test PIN service")
            }
            viewer.pairingCode = host.shortPIN
            viewer.quickConnect(target)
        } else {
            // Pass the QR payload after decoding. No camera or UI is involved.
            viewer.pairingCode = material.code
            viewer.quickConnect()
        }
        try await wait(trust ? "PIN to TLS invitation" : "QR to TLS invitation", seconds: 26) {
            host.links.contains { $0.uuid != nil } || (!viewer.connecting && viewer.links.isEmpty)
        }
        guard host.links.count == 1, let incoming = host.links.first, let session = incoming.uuid,
              viewer.viewer?.uuid == session, viewer.viewer?.pairing.key == key,
              incoming.pairing.key == key, incoming.cloudID == nil, !incoming.approved,
              host.invitation.isEmpty, host.shortPIN.isEmpty else {
            for link in host.links { host.remove(link, "拒绝测试范围外的请求") }
            throw Failure(step: "missing or unexpected invitation identity")
        }
        if decline {
            host.declineInvitation(incoming)
            try await wait("rejection did not end invitation") { viewer.links.isEmpty }
            try require(host.links.isEmpty && host.capture.manualRequests == 0 && !host.capture.running &&
                        viewer.status == "Mac 已拒绝连接" && !viewer.connected && !host.waiting &&
                        host.savedPeers.isEmpty && viewer.savedPeers.isEmpty, "rejection was lost or granted access")
            print("PASS Bonjour: declined without capture, trust, or generic disconnect")
            return
        }
        host.approve(incoming, trust: trust)
        try await wait("WebRTC connection after synthetic picker") {
            host.connected && viewer.connected && viewer.videoTrack != nil
        }
        viewer.recovery.cancel()
        try await verifyFrames(host, viewer)
        let expected: FirstPairing.Choice = trust ? .trust : .once
        try require(incoming.pairing.choice == expected && viewer.viewer?.pairing.choice == expected &&
                    !viewer.controlling && host.controller == nil, "approval mode mismatch")
        if trust {
            try await wait("pairing receipt missing", seconds: 32) { viewer.pairingResult != nil }
            try require(incoming.pairing.result == .view && viewer.pairingResult == .view &&
                        incoming.pairing.finished && viewer.viewer?.pairing.finished == true && host.waiting,
                        "view-only pairing not confirmed by both peers")
        }
        viewer.stop()
        host.remove(incoming, "合成测试连接已结束")
        try require(host.links.isEmpty && !host.capture.running, "invitation resources retained")
    }

    private static func reconnect(_ host: RemoteSession, _ viewer: RemoteSession,
                                  stored: SavedRemote, saved: SavedRemote,
                                  signer: Curve25519.Signing.PrivateKey) async throws {
        let picks = host.capture.manualRequests
        let starts = host.capture.resumes
        viewer.browse()
        try await wait("saved Bonjour service not discovered") {
            viewer.nearby.contains { $0.name == saved.serviceName }
        }
        // Use the real saved-service lookup. Intercept only the viewer's local
        // authentication step, never any host verification or authorization.
        viewer.locateSaved(saved) { [weak viewer] link, endpoint in
            guard let viewer, let endpoint else { return }
            viewer.startCloud(link, device: saved, local: endpoint)
        }
        guard let outgoing = viewer.viewer, let session = outgoing.uuid else {
            throw Failure(step: "saved viewer missing")
        }
        let receive = outgoing.pipe.received
        outgoing.pipe.received = { [weak outgoing] packet in
            guard packet.kind == .binding else { receive(packet); return }
            guard let outgoing, outgoing.uuid == session, !outgoing.verified,
                  packet.session == session, UUID(uuidString: packet.value)?.uuidString == packet.value else { return }
            let proof = DeviceProof.message(channel: saved.id, session: session, nonce: packet.value)
            guard let signature = try? signer.signature(for: proof) else { return }
            outgoing.verified = true
            outgoing.pipe.send(.init(session: session, kind: .receipt, value: signature.base64EncodedString()))
        }
        try await wait("unattended reconnection failed") {
            host.connected && viewer.connected && viewer.videoTrack != nil
        }
        viewer.recovery.cancel()
        guard host.links.count == 1, let incoming = host.links.first, incoming.uuid == session,
              incoming.cloudID == stored.id, incoming.verified, outgoing.verified, !outgoing.wan,
              incoming.automatic == stored.access, host.permitted(incoming, 1), !host.permitted(incoming, 2),
              !host.permitted(incoming, 4), host.capture.manualRequests == picks,
              host.capture.resumes == starts + 1, host.invitation.isEmpty && host.shortPIN.isEmpty else {
            throw Failure(step: "reconnection did not preserve the view-only grant or repeated a picker")
        }
        try await verifyFrames(host, viewer)
        host.setAccess(stored, policy: nil)
        try require(!host.active(incoming) && !host.connected && !host.capture.running &&
                    !host.capture.emit() && host.frames == nil && host.controller == nil &&
                    !host.permitted(incoming, 1), "revocation did not stop capture immediately")
        try await wait("revocation did not end standby or disconnect viewer") {
            host.accessWork == nil && !host.waiting && !viewer.connected && host.standby.isEmpty && host.standbyWork.isEmpty
        }
        let revoked = try await host.pairingVault.list()
        try require(revoked.count == 1 && revoked.first?.access == nil, "revocation not persisted")
        guard let previous = revoked.first, let grant = stored.access else { throw Failure(step: "missing peer") }
        host.setAccess(previous, policy: grant)
        host.browseIfIdle()
        try require(host.hosting, "returning home interrupted pending grant")
        try await wait("returning home lost standby") {
            host.accessWork == nil && host.waiting && host.savedPeers.first?.access == grant
        }
        host.setAccess(stored, policy: nil)
        try await wait("second revocation failed") { host.accessWork == nil && !host.waiting }
        host.browseIfIdle()
        try require(!host.hosting, "idle dashboard did not return to discovery")
    }

    private static func verifyFrames(_ host: RemoteSession, _ viewer: RemoteSession) async throws {
        guard let track = viewer.videoTrack else { throw Failure(step: "no remote video track") }
        let renderer = DiscoveryRenderer()
        track.add(renderer)
        defer { track.remove(renderer) }
        for _ in 0..<140 {
            try require(host.capture.emit(), "synthetic capture stopped")
            try await Task.sleep(for: .milliseconds(40))
            if renderer.count >= 2 { return }
        }
        throw Failure(step: "synthetic frame decode timed out")
    }
}
#endif
