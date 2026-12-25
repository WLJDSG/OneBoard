import Foundation
import Network
import CoreMedia
import CoreVideo
@preconcurrency import WebRTC

private final class FrameCounter: NSObject, RTCVideoRenderer {
    private let lock = NSLock()
    private var frames = 0
    private var hd = 0
    private var qhd = 0
    private var detail = 0
    private var fullHD = 0
    private var uhd = 0
    private var sizes = [String: Int]()
    var summary: String { lock.withLock { String(describing: sizes) } }
    var count: Int { lock.withLock { frames } }
    func count(_ quality: RemoteVideoQuality) -> Int {
        lock.withLock {
            switch quality {
            case .p720: hd
            case .p1080: fullHD
            case .p1440: qhd
            case .detail: detail
            case .p2160: uhd
            }
        }
    }
    func setSize(_ size: CGSize) {}
    func renderFrame(_ frame: RTCVideoFrame?) {
        guard let frame else { return }
        lock.withLock {
            let size = "\(frame.width)x\(frame.height)"
            if sizes.count < 12 || sizes[size] != nil { sizes[size, default: 0] += 1 }
            switch (frame.width, frame.height) {
            case (320, 180): frames += 1
            case (1280, 720): hd += 1
            case (1920, 1080): fullHD += 1
            case (2560, 1440): qhd += 1
            case (2560, 1600):
                qhd += 1
                detail += 1
            case (3840, 2160): uhd += 1
            default: break
            }
        }
    }
}

@main @MainActor
enum Loopback {
    struct Failure: Error { let reason: String }
    static func wait(_ description: String, seconds: Int = 12, until condition: () -> Bool) async throws {
        for _ in 0..<(seconds * 20) {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        throw Failure(reason: description)
    }
    static func main() async {
        do {
            try checkQualityLimits()
            #if REMOTE_POLICY_TESTS
            try await ShortCodeChecks.run()
            print("PASS short code: mutual authentication, single use, retry limit, expiry, ambiguous discovery, cancel and QR")
            try await checkFirstGrant()
            #endif
            for order in ReadyOrder.allCases {
                try await run(order)
            }
            print("PASS TLS PSK, single-use invite, explicit approval, H.264 decode, data channel, stop")
        } catch {
            print("FAIL \(error)")
            exit(1)
        }
    }
    #if REMOTE_POLICY_TESTS
    static func checkFirstGrant() async throws {
        let display = UUID().uuidString
        let host = RemoteVault(), client = RemoteIdentity()
        let signingKey = try client.signer
        let key = try client.invitation
        let id = try await host.identity().pair(with: key).channel
        let session = UUID()
        let proof = FirstPairing.receipt(channel: id, session: session, nonce: "abc")
        let signature = try signingKey.signature(for: proof).base64EncodedString()
        precondition(DeviceProof.verify(signature, publicKey: key.suffix(32), challenge: proof))
        for wrong in [FirstPairing.receipt(channel: id, session: UUID(), nonce: "abc"),
                      FirstPairing.receipt(channel: id, session: session, nonce: "def"),
                      DeviceProof.message(channel: id, session: session, nonce: "abc")] {
            precondition(!DeviceProof.verify(signature, publicKey: key.suffix(32), challenge: wrong))
        }
        precondition(RemoteSession.firstAccess(display: display, capture: false, input: true, wideArea: false) == nil)
        precondition(RemoteSession.firstAccess(display: nil, capture: true, input: true, wideArea: true) == nil)
        let view = RemoteSession.firstAccess(display: display, capture: true, input: false, wideArea: false)!
        let full = RemoteSession.firstAccess(display: display, capture: true, input: true, wideArea: true)!
        precondition(view.grants == 1 && !view.wideArea && full.grants == 11 && full.wideArea &&
                     full.permissions(verified: false) == 0 && full.live && full.preventIdle != true)
        let initial = try await host.remember(remote: key, name: "test", host: true)
        precondition(initial.count == 1 && initial[0].access == nil)
        let promoted = try await host.remember(remote: key, name: "test", host: true, firstGrant: view)
        let repeated = try await host.remember(remote: key, name: "test", host: true, firstGrant: full)
        precondition(promoted[0].access == view && repeated[0].access == view)
        for mask: UInt32 in [1, 3, 7] {
            var old = DeviceAccess(mode: .timed, grants: mask, display: display,
                                   issued: DeviceAccess.now, expires: DeviceAccess.now + 3_600_000, wideArea: true)
            let record = try await host.update(id, access: old)[0]
            let untouched = try await host.remember(remote: key, name: "test", host: true, firstGrant: full)
            precondition(untouched[0].access == old)
            let upgraded = try await host.upgradeDesktop(record)
            old.grants |= 10
            precondition(upgraded[0].access == old)
            let staleUpgrade = try? await host.upgradeDesktop(record)
            precondition(staleUpgrade == nil)
        }
        let current = try await host.list()[0]
        let renamed = try await host.updateName(of: current, to: "测试手机")
        let updated = try await host.list()[0]
        precondition(renamed && updated.name == "测试手机" && updated.access == current.access)
        precondition(RemoteSession.cleanName("  手机  ") == "手机" && RemoteSession.cleanName("a\nb") == nil)
        let revoked = try await host.update(id, access: nil)
        let legacy = try await host.remember(remote: key, name: "legacy", host: true)
        precondition(revoked[0].access == nil && legacy[0].access == nil)
        let expired = DeviceAccess(mode: .timed, grants: 1, display: display,
                                   issued: DeviceAccess.now - 1000, expires: DeviceAccess.now, wideArea: false)
        _ = try await host.update(id, access: expired)
        let retained = try await host.remember(remote: key, name: "again", host: true, firstGrant: full)
        precondition(retained.first?.access == expired && !expired.live)
        let expiredUpgrade = try? await host.upgradeDesktop(retained[0])
        precondition(expiredUpgrade == nil)
        let vault = RemoteVault()
        let pending = try await vault.remember(remote: key, name: "Mac", host: false, pending: session)[0]
        precondition(!RemoteWake.eligible(pending))
        let stale = try await vault.resolveReceipt(channel: pending.id, session: UUID(), result: .failed)
        precondition(stale.count == 1 && stale.first?.pendingReceipt == session)
        let rollback = try await vault.resolveReceipt(channel: pending.id, session: session, result: .failed)
        precondition(rollback.isEmpty)
        _ = try await vault.remember(remote: key, name: "Mac", host: false, pending: session)
        let confirmed = try await vault.resolveReceipt(channel: pending.id, session: session, result: .view)[0]
        precondition(RemoteWake.eligible(confirmed) && confirmed.pendingReceipt == nil)
        _ = try await vault.setWake(confirmed, enabled: false)
        let again = try await vault.resolveReceipt(channel: pending.id, session: session, result: .document)
        precondition(!RemoteWake.eligible(again[0]))
        let preserved = try await vault.resolveReceipt(channel: pending.id, session: session, result: .failed)
        precondition(preserved.count == 1 && !RemoteWake.eligible(preserved[0]))
        // Option A: first-pairing Worker sync helper + clearWorker preserves LAN pairing/trust.
        let workerURL = URL(string: "https://oneboard-remote.example.workers.dev")!
        let otherWorkerURL = URL(string: "https://other-worker.example.workers.dev")!
        let hostForWorker = RemoteSession(videoPreferences: nil)
        hostForWorker.hosting = true
        let withTrust = try await host.update(id, access: view)
        hostForWorker.savedPeers = withTrust
        let pairedLink = hostForWorker.add(name: "test", cloudID: nil)
        pairedLink.connected = true
        pairedLink.pairing.identify(key)
        pairedLink.pairing.channel = id
        pairedLink.pairing.finished = true
        precondition(hostForWorker.pairedDevice(for: pairedLink)?.id == id)
        precondition(hostForWorker.matchedConnectedLink(for: withTrust[0]) === pairedLink)
        _ = try await host.update(id, worker: workerURL)
        let clearedOther = try await host.clearWorker(endpoint: otherWorkerURL)
        precondition(clearedOther[0].worker == workerURL && clearedOther[0].access == view)
        let clearedMatching = try await host.clearWorker(endpoint: workerURL)
        precondition(clearedMatching[0].worker == nil && clearedMatching[0].access == view)
        hostForWorker.stop()
        print("PASS first approval: scoped receipt, partial permissions, explicit promotion, legacy, expired and revoked")
    }
    #endif
    enum ReadyOrder: CaseIterable { case viewerLast, hostLast, natural }

    static func checkQualityLimits() throws {
        let samples: [(Int, Int, Int, Int, Int, Int)] = [
            (3840, 2160, 1280, 720, 1920, 1080),
            (2160, 3840, 720, 1280, 1080, 1920),
            (2560, 1600, 1152, 720, 1728, 1080),
            (1600, 2560, 720, 1152, 1080, 1728),
            (3840, 1080, 1280, 360, 1920, 540),
            (641, 361, 640, 360, 640, 360)
        ]
        for (w, h, lowW, lowH, highW, highH) in samples {
            guard let low = RemoteVideoQuality.p720.size(width: w, height: h),
                  let high = RemoteVideoQuality.p1080.size(width: w, height: h),
                  low == (lowW, lowH), high == (highW, highH)
            else { throw Failure(reason: "video limits for \(w)x\(h)") }
        }
        guard RemoteVideoQuality(rawValue: 999) == nil,
              RemoteVideoQuality.p720.size(width: 0, height: 1) == nil,
              RemoteVideoQuality.p1080.size(width: .max, height: .max) == nil,
              RemoteVideoQuality.allCases.allSatisfy({ $0.bitrate(relay: true) < 4_000_000 })
        else { throw Failure(reason: "invalid quality or relay limit") }
    }

    // Reorder only the session callback. ICE, TLS and both SCTP channels are real.
    static func delayReady(_ peer: RemotePeer) {
        let notify = peer.opened
        peer.opened = {
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(350))
                notify()
            }
        }
    }
    static func run(_ order: ReadyOrder) async throws {
        print("Local ready order:", order)
        #if REMOTE_POLICY_TESTS
        try PolicyChecks.run()
        #endif
        let a = RemoteIdentity(), b = RemoteIdentity()
        let pair = try a.pair(with: b.invitation)
        let other = try b.pair(with: a.invitation)
        precondition(pair.code == other.code && pair.channel == other.channel && PairingMaterial("1234") == nil)
        let host = RemoteSession(videoPreferences: nil), viewer = RemoteSession(videoPreferences: nil)
        host.hosting = true
        let listener = try NWListener(using: pair.parameters())
        listener.newConnectionHandler = { connection in
            DispatchQueue.main.async {
                let link = host.add(name: "Test", cloudID: nil)
                link.pipe.start(connection)
            }
        }
        listener.start(queue: .main)
        defer { listener.cancel(); host.stop(); viewer.stop() }
        try await wait("no local listener") { (listener.port?.rawValue ?? 0) > 0 }
        let target = RemoteDevice(id: "loop", name: "Test", endpoint: .hostPort(host: "127.0.0.1", port: listener.port!))
        viewer.pairingCode = pair.code
        viewer.connect(target)
        do {
            try await wait("no authenticated invite") { host.links.first?.uuid != nil }
        } catch {
            print("Handshake status",host.status,viewer.status)
            throw error
        }
        guard let link = host.links.first, link.peer == nil, !viewer.connected, !viewer.controlling,
              host.authorize(link) else { throw Failure(reason: "unexpected pre-approval state") }
        #if REMOTE_POLICY_TESTS
        guard link.pairing.key?.count == 64 else { throw Failure(reason: "missing viewer identity") }
        link.pairing.decide(order == .natural ? "once" : "trust")
        #endif
        let frames = RemoteFrames()
        host.frames = frames
        if order == .viewerLast, let remote = viewer.viewer {
            let receive = remote.pipe.received
            remote.pipe.received = { [weak remote] packet in
                receive(packet)
                if packet.kind == .accept, let peer = remote?.peer { delayReady(peer) }
            }
        }
        host.startMedia(link)
        if order == .hostLast, let peer = link.peer { delayReady(peer) }
        do {
            try await wait("no channels") {
                host.links.isEmpty || viewer.links.isEmpty ||
                (host.connected && viewer.connected && viewer.videoTrack != nil)
            }
            guard host.connected, viewer.connected, viewer.videoTrack != nil else {
                throw Failure(reason:"session ended before media was ready")
            }
        } catch {
            print("Channel status",host.status,viewer.status)
            throw error
        }
        let renderer = FrameCounter()
        try await wait("no quality confirmation for \(order)", seconds: 4) {
            viewer.confirmedVideoQuality == .p1080 && link.peer?.videoBitrateLimit == 12_000_000
        }
        #if REMOTE_POLICY_TESTS
        if order == .natural {
            guard viewer.viewer?.pairing.choice == .once else { throw Failure(reason: "session scope missing") }
            viewer.saveForCloud()
            _ = viewer.viewer?.send(.init(kind: .bind, identity: link.pairing.key))
            try await Task.sleep(for: .milliseconds(100))
            guard link.binding == nil, host.savedPeers.isEmpty, viewer.savedPeers.isEmpty, !host.waiting
            else { throw Failure(reason: "an ephemeral connection created trust") }
        } else {
            try await wait("missing two-sided receipt", seconds: 4) { viewer.pairingResult == .saved }
            guard host.savedPeers.count == 1, viewer.savedPeers.count == 1,
                  host.savedPeers[0].id == viewer.savedPeers[0].id, host.savedPeers[0].access == nil,
                  !host.waiting else { throw Failure(reason: "no authorized display must keep confirmation") }
        }
        #endif
        let track = viewer.videoTrack!
        track.add(renderer)
        defer { track.remove(renderer) }
        if order == .viewerLast {
            let native = try [hdSample(luma: 96), hdSample(luma: 124)]
            for index in 0..<75 {
                frames.push(native[index % 2], time: CMClockGetTime(CMClockGetHostTimeClock()))
                try await Task.sleep(for: .milliseconds(40))
                if renderer.count(.p1080) > 0 { break }
            }
            if renderer.count(.p1080) == 0 {
                #if REMOTE_POLICY_TESTS
                print("Cold 1080p", renderer.summary, await link.peer?.encoderSummary() ?? "closed")
                #endif
                throw Failure(reason: "cold H.264 1080p")
            }
            print("PASS cold H.264 1080p")
            func measure(_ images: [CVPixelBuffer], _ quality: RemoteVideoQuality) async throws {
                guard ProcessInfo.processInfo.environment["ONEBOARD_CHECK_FPS"] == "1" else { return }
                let initial = renderer.count(quality)
                let start = ContinuousClock.now
                for index in 0..<180 {
                    frames.push(images[index % 2], time: CMClockGetTime(CMClockGetHostTimeClock()))
                    try await Task.sleep(until: start.advanced(by: .nanoseconds((index + 1) * 1_000_000_000 / 60)), clock: .continuous)
                }
                let elapsed = start.duration(to: .now).components
                let seconds = Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18
                print("BENCH", quality, Double(renderer.count(quality) - initial) / seconds, "decoded fps")
            }
            try await measure(native, .p1080)
            viewer.setZoomDetail(true)
            try await wait("detail negotiation", seconds: 4) { link.peer?.quality == .detail }
            let large = try [hdSample(luma: 90, width: 2560, height: 1600),
                             hdSample(luma: 110, width: 2560, height: 1600)]
            for index in 0..<90 {
                frames.push(large[index % 2], time: CMClockGetTime(CMClockGetHostTimeClock()))
                try await Task.sleep(for: .milliseconds(40))
                if renderer.count(.detail) >= 2 { break }
            }
            guard renderer.count(.detail) >= 2 else { throw Failure(reason: "detail decode " + renderer.summary) }
            try await measure(large, .detail)
            viewer.setZoomDetail(false)
            try await wait("restore after zoom") { link.peer?.quality == .p1080 }
            print("PASS zoom 2560x1600 decode and restore")
            if RemoteH264.ultraHigh || RemoteH264.ultraBaseline {
                viewer.videoQuality = .p1440
                viewer.videoFrameRate = .fps120
                try await wait("2K 120fps negotiation", seconds: 5) {
                    viewer.confirmedVideoQuality == .p1440 && viewer.confirmedVideoFPS == 120 &&
                    link.peer?.quality == .p1440 && link.peer?.appliedFrameRate == 120
                }
                let qhdBefore = renderer.count(.p1440)
                for index in 0..<90 {
                    frames.push(large[index % 2], time: CMClockGetTime(CMClockGetHostTimeClock()))
                    try await Task.sleep(for: .milliseconds(30))
                    if renderer.count(.p1440) >= qhdBefore + 2 { break }
                }
                guard renderer.count(.p1440) >= qhdBefore + 2 else { throw Failure(reason: "2K 120fps decode " + renderer.summary) }
                print("PASS 2K 2560x1600 @ 120fps negotiation and decode")

                viewer.videoQuality = .p2160
                try await wait("4K 60fps negotiation", seconds: 5) {
                    viewer.confirmedVideoQuality == .p2160 && viewer.confirmedVideoFPS == 64 &&
                    link.peer?.quality == .p2160 && link.peer?.appliedFrameRate == 64
                }
                let uhdSamples = try [hdSample(luma: 92, width: 3840, height: 2160),
                                      hdSample(luma: 112, width: 3840, height: 2160)]
                let uhdBefore = renderer.count(.p2160)
                for index in 0..<90 {
                    frames.push(uhdSamples[index % 2], time: CMClockGetTime(CMClockGetHostTimeClock()))
                    try await Task.sleep(for: .milliseconds(40))
                    if renderer.count(.p2160) >= uhdBefore + 2 { break }
                }
                guard renderer.count(.p2160) >= uhdBefore + 2 else { throw Failure(reason: "4K 60fps decode " + renderer.summary) }
                print("PASS 4K 3840x2160 @ 60fps negotiation and decode")

                viewer.videoQuality = .p1080
                viewer.videoFrameRate = .fps60
                try await wait("restore 1080p60", seconds: 5) {
                    viewer.confirmedVideoQuality == .p1080 && viewer.confirmedVideoFPS == 60 &&
                    link.peer?.quality == .p1080 && link.peer?.appliedFrameRate == 60
                }
            }
            try await wait("unordered motion channel", seconds: 4) {
                viewer.viewer?.peer?.hasMotionChannel == true && link.peer?.hasMotionChannel == true
            }
            var receivedBinaryMove = false
            if let previousEventHandler = link.peer?.onEvent {
                link.peer?.onEvent = { data in
                    if data.first == RemoteEvent.motionPacketTag, RemoteEvent.decodeMotionBinary(data) != nil {
                        receivedBinaryMove = true
                    }
                    previousEventHandler(data)
                }
                if let binary = RemoteEvent(kind: .move, epoch: 1, sequence: 1, x: 0.5, y: 0.5).encodeMotionBinary() {
                    _ = viewer.viewer?.peer?.sendMotion(binary)
                }
                try await wait("binary motion delivery", seconds: 4) { receivedBinaryMove }
                link.peer?.onEvent = previousEventHandler
            } else {
                throw Failure(reason: "missing peer event handler")
            }
            print("PASS unordered binary motion channel")
        }
        var pixel: CVPixelBuffer?
        let options = [kCVPixelBufferIOSurfacePropertiesKey as String: [:]] as CFDictionary
        guard CVPixelBufferCreate(nil,320,180,kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                                 options,&pixel) == kCVReturnSuccess, let pixel else { throw Failure(reason:"buffer") }
        CVPixelBufferLockBaseAddress(pixel, [])
        for plane in 0..<2 {
            memset(CVPixelBufferGetBaseAddressOfPlane(pixel,plane), plane == 0 ? 80 : 128,
                   CVPixelBufferGetBytesPerRowOfPlane(pixel,plane) * CVPixelBufferGetHeightOfPlane(pixel,plane))
        }
        CVPixelBufferUnlockBaseAddress(pixel, [])
        for _ in 0..<100 {
            frames.push(pixel,time: CMClockGetTime(CMClockGetHostTimeClock()))
            try await Task.sleep(for: .milliseconds(35))
            if renderer.count >= 2 { break }
        }
        guard renderer.count >= 2 else { throw Failure(reason:"H264 frames missing") }
        if order == .natural {
            for background in [false, true] {
                if background { viewer.suspendViewer() } else { viewer.padOnly = true }
                try await wait("video did not pause") { link.videoPaused && link.suspended == background }
                try await Task.sleep(for: .milliseconds(250))
                let before = renderer.count
                for _ in 0..<8 {
                    frames.push(pixel,time: CMClockGetTime(CMClockGetHostTimeClock()))
                    try await Task.sleep(for: .milliseconds(40))
                }
                guard before == renderer.count else { throw Failure(reason: "video leaked during pause") }
                if background { viewer.resumeViewer() } else { viewer.padOnly = false }
                try await wait("viewer did not resume") { !link.videoPaused && !link.suspended }
                for _ in 0..<100 {
                    frames.push(pixel,time: CMClockGetTime(CMClockGetHostTimeClock()))
                    try await Task.sleep(for: .milliseconds(35))
                    if renderer.count > before { break }
                }
                guard renderer.count > before else { throw Failure(reason: "no frames after resume") }
            }
        }
        viewer.requestControl()
        try await wait("control request missing") { link.requesting }
        precondition(host.controller == nil && !viewer.controlling)
        // Exercise the real cancellation and retry messages without starting a
        // permission prompt or targeting an application on the test Mac.
        viewer.viewer?.saving = true
        host.granting = link.id
        host.cancelGrant()
        try await wait("cancelled grant not reported") { viewer.status == ControlDenial.cancelled.message }
        precondition(host.granting == nil && !link.requesting && viewer.viewer?.saving == true)
        viewer.requestControl()
        try await wait("retry after cancellation missing") { link.requesting }
        precondition(host.display == nil)
        host.grant(link)
        try await wait("unavailable display not reported") { viewer.status == ControlDenial.unavailable.message }
        precondition(!link.requesting && !viewer.controlling && viewer.viewer?.saving == true)
        viewer.viewer?.saving = false
        viewer.requestControl()
        try await wait("retry after failed grant missing") { link.requesting }
        guard let first = viewer.viewer, first.send(RemoteEvent(kind: .grant, epoch: 100)) else {
            throw Failure(reason:"no reverse data")
        }
        try await Task.sleep(for: .milliseconds(150))
        precondition(host.controller == nil && !viewer.controlling)
        // Exercise the production revocation path without granting AX access or
        // delivering any key event to an actual window.
        let epoch = host.event(OB_REMOTE_GRANT_CONTROL, link)
        precondition(epoch > 0)
        host.controller = link.id
        link.epoch = UInt64(epoch)
        link.requesting = false
        precondition(link.send(.init(kind: .grant, epoch: link.epoch)))
        try await wait("control state missing") { viewer.controlling }
        if order == .natural {
            try await checkIndependentQuality(host: host, viewer: viewer, primary: renderer, target: target,
                                              material: pair, frames: frames, link: link)
        }
        // Task 13: viewer-initiated relinquishControl() must release inputs, drop control on host, and reject stale epoch.
        let relinquishedEpoch = link.epoch
        viewer.relinquishControl()
        try await wait("host did not accept relinquish") { host.controller == nil && host.event(OB_REMOTE_CONTROLLER) == 0 }
        precondition(!viewer.controlling && viewer.connected)
        let staleAfterRelinquish = RemoteEvent(kind: .release, epoch: relinquishedEpoch, sequence: 98)
        precondition(host.event(OB_REMOTE_INPUT, link, staleAfterRelinquish) < 0)
        // Re-grant after relinquish must succeed.
        let reEpoch = host.event(OB_REMOTE_GRANT_CONTROL, link)
        precondition(reEpoch > 0)
        host.controller = link.id
        link.epoch = UInt64(reEpoch)
        precondition(link.send(.init(kind: .grant, epoch: link.epoch)))
        try await wait("re-grant after relinquish missing") { viewer.controlling }
        host.revoke()
        try await wait("revoke missing") { !viewer.controlling && viewer.status == "已切回观看" }
        precondition(host.controller == nil && host.event(OB_REMOTE_CONTROLLER) == 0 && viewer.connected)
        let stale = RemoteEvent(kind: .release, epoch: link.epoch, sequence: 99)
        precondition(host.event(OB_REMOTE_INPUT, link, stale) < 0)
        print("Decoded",renderer.count,"frames, route",viewer.route)
        viewer.stop()
        try await wait("host still streaming",seconds: 15) { !host.connected && host.frames == nil }
    }

    private static func checkIndependentQuality(host: RemoteSession, viewer: RemoteSession, primary: FrameCounter,
                                                target: RemoteDevice, material: PairingMaterial, frames: RemoteFrames,
                                                link: RemoteLink) async throws {
        let second = RemoteSession(videoPreferences: nil)
        defer { second.stop() }
        second.videoQuality = .p720
        second.pairingCode = material.code
        second.connect(target)
        try await wait("second authenticated viewer") { host.links.count == 2 && host.links.last?.uuid != nil }
        guard let other = host.links.last, other !== link, host.authorize(other) else {
            throw Failure(reason: "second approval")
        }
        host.startMedia(other)
        try await wait("second track") { second.connected && second.videoTrack != nil }
        guard let track = second.videoTrack else { throw Failure(reason: "second video") }
        let secondary = FrameCounter()
        track.add(secondary)
        defer { track.remove(secondary) }

        let images = try [hdSample(luma: 94), hdSample(luma: 110)]
        for (firstChoice, secondChoice) in [(RemoteVideoQuality.p1080, RemoteVideoQuality.p720), (.p720, .p1080)] {
            viewer.videoQuality = firstChoice
            second.videoQuality = secondChoice
            try await wait("per-viewer RTP ceilings", seconds: 5) {
                viewer.confirmedVideoQuality == firstChoice && second.confirmedVideoQuality == secondChoice &&
                link.peer?.videoBitrateLimit == firstChoice.bitrate(relay: false) &&
                other.peer?.videoBitrateLimit == secondChoice.bitrate(relay: false)
            }
            let a = primary.count(firstChoice), b = secondary.count(secondChoice)
            for index in 0..<120 {
                frames.push(images[index % images.count], time: CMClockGetTime(CMClockGetHostTimeClock()))
                try await Task.sleep(for: .milliseconds(40))
                if primary.count(firstChoice) > a && secondary.count(secondChoice) > b { break }
            }
            let controller = host.event(OB_REMOTE_CONTROLLER)
            guard primary.count(firstChoice) > a, secondary.count(secondChoice) > b,
                  viewer.controlling, !second.controlling, host.controller == link.id,
                  controller == Int64(link.id) else {
                print("Primary", firstChoice.label, primary.summary, "control", viewer.controlling,
                      "secondary", secondChoice.label, secondary.summary, "control", second.controlling,
                      "expected lease", link.id, "host", host.controller ?? 0, "core", controller)
                #if REMOTE_POLICY_TESTS
                print("Primary encoder", await link.peer?.encoderSummary() ?? "closed")
                print("Secondary encoder", await other.peer?.encoderSummary() ?? "closed")
                #endif
                throw Failure(reason: "independent H.264 sizes or control lease")
            }
            print("PASS concurrent decoded frames", firstChoice.label, secondChoice.label,
                  "RTP limits", link.peer?.videoBitrateLimit ?? 0, other.peer?.videoBitrateLimit ?? 0)
        }
    }

    private static func hdSample(luma: Int32, width: Int = 1920, height: Int = 1080) throws -> CVPixelBuffer {
        var image: CVPixelBuffer?
        let options = [kCVPixelBufferIOSurfacePropertiesKey as String: [:]] as CFDictionary
        guard CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                                  options, &image) == kCVReturnSuccess, let image,
              CVPixelBufferLockBaseAddress(image, []) == kCVReturnSuccess else { throw Failure(reason: "HD buffer") }
        for plane in 0..<2 {
            memset(CVPixelBufferGetBaseAddressOfPlane(image,plane), plane == 0 ? luma : 128,
                   CVPixelBufferGetBytesPerRowOfPlane(image,plane) * CVPixelBufferGetHeightOfPlane(image,plane))
        }
        CVPixelBufferUnlockBaseAddress(image, [])
        return image
    }
}
