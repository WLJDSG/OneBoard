import CoreMedia
import CoreVideo
import Foundation
@preconcurrency import WebRTC

// Retain timing only. Neither the video sink nor the authority test can send data to a peer.
enum FixtureFrames {
    private static let lock = NSLock()
    private static var received = [Int64]()
    static func record(_ frame: RTCVideoFrame) {
        lock.withLock {
            if received.count < 8, frame.width == 320, frame.height == 180 { received.append(frame.timeStampNs) }
        }
    }
    static var times: [Int64] { lock.withLock { received } }
}

@MainActor enum Scenarios {
    static let handlers: [String: Scenario] = ["remote": remote]

    static func remote(_ c: Checks) async throws {
        let host = RemoteVault(), client = RemoteIdentity()
        let session = UUID(), display = UUID().uuidString
        let key = try client.invitation
        let channel = try await host.identity().pair(with: key).channel
        let receipt = FirstPairing.receipt(channel: channel, session: session, nonce: "fixture")
        let signature = try client.signer.signature(for: receipt).base64EncodedString()
        let stale = FirstPairing.receipt(channel: channel, session: UUID(), nonce: "fixture")
        try c.require(DeviceProof.verify(signature, publicKey: key.suffix(32), challenge: receipt) &&
                      !DeviceProof.verify(signature, publicKey: key.suffix(32), challenge: stale), "proof_bound")
        let rejected = RemoteSession.firstAccess(display: display, capture: false, input: true, wideArea: true)
        let initial = try await host.remember(remote: key, name: "fixture", host: true)
        try c.require(rejected == nil && initial.count == 1 && initial.first?.access == nil, "first_consent")
        guard let view = RemoteSession.firstAccess(display: display, capture: true, input: false, wideArea: false),
              let full = RemoteSession.firstAccess(display: display, capture: true, input: true, wideArea: true)
        else { throw Failure("BAD_PROPOSAL") }
        _ = try await host.remember(remote: key, name: "fixture", host: true, firstGrant: view)
        let repeatPair = try await host.remember(remote: key, name: "fixture", host: true, firstGrant: full)
        try c.require(repeatPair.count == 1 && repeatPair.first?.access == view &&
                      view.grants == 1 && !view.wideArea && full.permissions(verified: false) == 0, "paired_once")
        let revoked = try await host.update(channel, access: nil)
        let legacy = try await host.remember(remote: key, name: "fixture", host: true)
        try c.require(revoked.first?.access == nil && legacy.count == 1 && legacy[0].access == nil, "remote_revoke")
        let timed = DeviceAccess(mode: .timed, grants: 3, display: display, issued: 10, expires: 50, wideArea: false)
        try c.require(timed.permissions(at: 49, verified: true) == 3 && timed.permissions(at: 49, verified: false) == 0
                      && timed.permissions(at: 50, verified: true) == 0, "remote_lease")
        let vault = RemoteVault()
        let pending = try await vault.remember(remote: key, name: "fixture", host: false, pending: session)
        guard let record = pending.first else { throw Failure("NO_PENDING") }
        let other = try await vault.resolveReceipt(channel: record.id, session: UUID(), result: .failed)
        let rollback = try await vault.resolveReceipt(channel: record.id, session: session, result: .failed)
        try c.require(!RemoteWake.eligible(record) && other.first?.pendingReceipt == session && rollback.isEmpty,
                      "receipt_rollback")
        _ = try await vault.remember(remote: key, name: "fixture", host: false, pending: session)
        let confirmed = try await vault.resolveReceipt(channel: record.id, session: session, result: .view)
        try c.require(confirmed.count == 1 && confirmed[0].pendingReceipt == nil &&
                      RemoteWake.eligible(confirmed[0]), "receipt_confirmed")
        try policy(c)
        try frames(c)
    }

    private static func policy(_ c: Checks) throws {
        let handle = ob_remote_create()
        guard handle != 0 else { throw Failure("NO_AUTHORITY") }
        defer { ob_remote_destroy(handle) }
        func event(_ op: Int, _ peer: UInt64 = 0, _ epoch: UInt64 = 0,
                   _ seq: UInt64 = 0, at time: UInt64 = 10) -> Int64 {
            ob_remote_event(handle, UInt32(op), peer, epoch, seq, 0, time)
        }
        try c.require(ob_remote_invitation_v1(handle, 1, 42, 128, 200, 1) == 1 &&
                      ob_remote_invitation_v1(handle, 1, 42, 128, 200, 2) == -1 &&
                      ob_remote_invitation_v1(handle, 1, 43, 128, 10, 10) == -1, "invite_once")
        try c.require(ob_remote_route_v1(5) == 1 && ob_remote_route_v1(12) == 0 &&
                      event(OB_REMOTE_GRANT_CONTROL, 1) == -1 && event(OB_REMOTE_ALLOW_VIEW, 1) == 1 &&
                      ob_remote_begin_ice_v1(handle, 1, 1) == 1 &&
                      ob_remote_signal_v1(handle, 1, 1, 1, 1, 128, 1, 100, 10) == 1, "remote_handshake")
        try c.require(ob_remote_begin_ice_v1(handle, 1, 2) == 1 &&
                      ob_remote_signal_v1(handle, 1, 1, 1, 2, 128, 1, 100, 10) == -1 &&
                      ob_remote_signal_v1(handle, 1, 2, 1, 3, 128, 1, 100, 10) == 1, "ice_generation")
        try c.require(event(OB_REMOTE_GRANT_CONTROL, 1) == 1 &&
                      event(OB_REMOTE_INPUT, 1, 1, 1) == 1 && event(OB_REMOTE_INPUT, 1, 1, 1) == -1 &&
                      event(OB_REMOTE_REVOKE_CONTROL) == 2 && event(OB_REMOTE_INPUT, 1, 1, 2) == -1, "remote_input")
        try c.require(event(OB_REMOTE_GRANT_CONTROL, 1) == 2 && event(OB_REMOTE_SUSPEND, 1) == 2 &&
                      event(OB_REMOTE_INPUT, 1, 2, 1) == -1 && event(OB_REMOTE_CONTROLLER) == 0, "remote_disconnected")
        try c.require(event(OB_REMOTE_RESUME_VIEW, 1, at: 25) == 1 && event(OB_REMOTE_CONTROLLER, at: 25) == 0 &&
                      event(OB_REMOTE_INPUT, 1, 2, 2, at: 25) == -1 &&
                      event(OB_REMOTE_GRANT_CONTROL, 1, at: 25) == 3, "remote_resume")
        try c.require(event(OB_REMOTE_HEARTBEAT, 1, 3, 1, at: 50) == 1 &&
                      event(OB_REMOTE_POLL, at: 6050) == 2 && event(OB_REMOTE_INPUT, 1, 3, 2, at: 6051) == -1,
                      "expired_control")
        try c.require(event(OB_REMOTE_STOP, at: 6060) == 2 &&
                      event(OB_REMOTE_GRANT_CONTROL, 1, at: 6061) == -1, "remote_stopped")
        try c.require(ob_remote_file_region_v1(128, 32, 32, 32, 16) == 1 &&
                      ob_remote_file_region_v1(128, 32, 64, 32, 16) == -1 &&
                      ob_remote_file_writable_v1(524288, 0) == 0 && ob_remote_file_writable_v1(131072, 1) == 1,
                      "transfer_pressure")
    }

    private static func frames(_ c: Checks) throws {
        let frames = RemoteFrames()
        func attach() -> RemoteFrames.Output? { frames.attach(quality: .p720) { _ in } }
        guard let first = attach(), let second = attach(), let third = attach() else { throw Failure("NO_VIDEO") }
        try c.require(attach() == nil, "frame_limit")
        frames.detach(second)
        frames.detach(third)
        var pixel: CVPixelBuffer?
        guard CVPixelBufferCreate(nil, 320, 180, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, nil,
                                  &pixel) == kCVReturnSuccess, let pixel else { throw Failure("NO_PIXEL") }
        frames.push(pixel, time: .invalid)
        for t: Int64 in [1, 2, 3] { frames.push(pixel, time: CMTime(value: t, timescale: 20)) }
        try c.require(FixtureFrames.times == [50_000_000, 100_000_000, 150_000_000], "frame_order")
        frames.detach(first)
        frames.push(pixel, time: CMTime(value: 4, timescale: 20))
        try c.require(FixtureFrames.times.count == 3, "frame_detach")
    }
}
