import CoreMedia
import CoreVideo
import MachO
import MetalKit
import Network
import XCTest
@preconcurrency import WebRTC
@testable import OneBoardMobile

private final class MobileFrameCounter: NSObject, RTCVideoRenderer {
    private let lock = NSLock()
    private var count = 0
    var received: Int { lock.withLock { count } }
    func setSize(_ size: CGSize) {}
    func renderFrame(_ frame: RTCVideoFrame?) {
        guard let frame, frame.width > 0, frame.height > 0 else { return }
        lock.withLock { count += 1 }
    }
}

final class MobileMediaTests: XCTestCase {
    func testPhoneAndMacProfilesUseSameHardwareProbe() {
        for prefix in ["640c", "42e0"] {
            let levels = ["1f", "28", "29", "33", "34"]
            let input = levels.map { level in
                RTCVideoCodecInfo(name: kRTCVideoCodecH264Name,
                                  parameters: ["profile-level-id": prefix + level, "packetization-mode": "1"])
            }
            let output = RemoteH264.formats(input)
            let canHigh = prefix == "640c" ? RemoteH264.high : RemoteH264.baseline
            let canUltra = canHigh && (prefix == "640c" ? RemoteH264.ultraHigh : RemoteH264.ultraBaseline)
            let canDetail = canHigh && (prefix == "640c" ? RemoteH264.detailHigh : RemoteH264.detailBaseline)
            let targetLevel = canUltra ? "34" : (canDetail ? "33" : nil)
            for (before, codec) in zip(levels, output) {
                let profile = codec.parameters["profile-level-id"]
                XCTAssertEqual(codec.parameters["packetization-mode"], "1")
                if let targetLevel, ["1f", "28", "29"].contains(before) || (targetLevel == "34" && before == "33") {
                    XCTAssertEqual(profile, prefix + targetLevel)
                    XCTAssertEqual(codec.parameters["level-asymmetry-allowed"], "0")
                } else if ["29", "33", "34"].contains(before) {
                    XCTAssertEqual(profile, prefix + before)
                }
            }
        }
    }

    @MainActor
    func testMetalCadence() async throws {
        let formats = RemoteH264DecoderFactory().supportedCodecs()
        print("PROFILES", formats.compactMap { $0.parameters["profile-level-id"] })
        let view = RTCMTLVideoView(frame: CGRect(x: 0, y: 0, width: 320, height: 180))
        let window = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first)
        window.addSubview(view)
        defer { view.removeFromSuperview() }
        view.layoutIfNeeded()
        let metal = try XCTUnwrap(view.subviews.compactMap { $0 as? MTKView }.first)
        print("METAL default", metal.preferredFramesPerSecond, "paused", metal.isPaused, "drawOnDemand", metal.enableSetNeedsDisplay)
        XCTAssertGreaterThanOrEqual(metal.preferredFramesPerSecond, 60)
    }

    @MainActor
    func testInvitationTimeoutDoesNotBlockRetry() async throws {
        let viewer = RemoteSession()
        defer { viewer.stop() }
        let slow = viewer.add(name: "Pending", cloudID: nil)
        viewer.connecting = true
        viewer.deadline(slow, seconds: 1)
        for _ in 0..<80 where viewer.active(slow) { try await Task.sleep(for: .milliseconds(25)) }
        XCTAssertFalse(viewer.connecting)
        XCTAssertFalse(viewer.active(slow))
        XCTAssertTrue(viewer.status.contains("到期"))
        let next = viewer.add(name: "Retry", cloudID: nil)
        slow.pipe.failed(.transportClosed, "late close")
        XCTAssertTrue(viewer.active(next))
    }

    @MainActor
    func testTransportCloseBeforeApprovalCancels() {
        let viewer = RemoteSession()
        defer { viewer.stop() }
        let link = viewer.add(name: "Loopback", cloudID: nil)
        link.pipe.failed(.transportClosed, "closed")
        XCTAssertTrue(viewer.links.isEmpty)
        XCTAssertFalse(viewer.connected)
    }

    // The host closes its LAN signal pipe as soon as its channels are open.
    // Hold the viewer callback until that real TLS close reaches the device.
    @MainActor
    func testViewerCompletesAfterHostClosesSignaling() async throws {
        let pair = PairingMaterial()
        let options = pair.parameters()
        options.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: options)
        let host = RemoteSession(), viewer = RemoteSession()
        host.hosting = true
        defer { listener.cancel(); viewer.stop(); host.stop() }
        listener.newConnectionHandler = { connection in
            DispatchQueue.main.async {
                host.add(name: "Viewer", cloudID: nil).pipe.start(connection)
            }
        }
        listener.start(queue: .main)
        for _ in 0..<150 {
            if (listener.port?.rawValue ?? 0) > 0 { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        let port = try XCTUnwrap(listener.port.flatMap { $0.rawValue > 0 ? $0 : nil })
        viewer.pairingCode = pair.code
        viewer.connect(RemoteDevice(id: "loop", name: "Host", endpoint: .hostPort(host: "127.0.0.1", port: port)))
        let viewerLink = try XCTUnwrap(viewer.viewer)
        var closed = false
        let failure = viewerLink.pipe.failed
        viewerLink.pipe.failed = { kind, message in
            closed = kind == .transportClosed
            failure(kind, message)
        }
        var finish: (() -> Void)?
        let receive = viewerLink.pipe.received
        viewerLink.pipe.received = { [weak viewerLink] packet in
            receive(packet)
            if packet.kind == .accept, let peer = viewerLink?.peer {
                let ready = peer.opened
                peer.opened = { finish = ready }
            }
        }
        for _ in 0..<150 where host.links.first?.uuid == nil { try await Task.sleep(for: .milliseconds(20)) }
        let hostLink = try XCTUnwrap(host.links.first)
        XCTAssertTrue(host.authorize(hostLink))
        host.frames = RemoteFrames()
        host.startMedia(hostLink)
        for _ in 0..<400 {
            if closed && finish != nil { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertTrue(closed)
        XCTAssertTrue(host.connected)
        XCTAssertFalse(viewer.connected)
        XCTAssertTrue(viewer.active(viewerLink))
        try XCTUnwrap(finish)()
        XCTAssertTrue(viewer.connected)
        XCTAssertFalse(viewer.controlling)
        let video = try XCTUnwrap(viewer.videoTrack)
        let sink = MobileFrameCounter()
        video.add(sink)
        defer { video.remove(sink) }
        let pixel = try sample()
        for _ in 0..<120 where sink.received < 2 {
            host.frames?.push(pixel, time: CMClockGetTime(CMClockGetHostTimeClock()))
            try await Task.sleep(for: .milliseconds(40))
        }
        XCTAssertGreaterThanOrEqual(sink.received, 2)
        XCTAssertTrue(viewer.connected && host.connected)
    }

    // A simulator can load a Rust dylib from the build Mac. A device cannot.
    func testRustCoreIsStaticallyLinked() {
        for index in 0..<_dyld_image_count() {
            guard let name = _dyld_get_image_name(index) else { continue }
            XCTAssertFalse(String(cString: name).hasSuffix("/liboneboard_remote.dylib"))
        }
    }

    /// Two peers in this app, no cloud servers, camera, screen or actual user files.
    @MainActor
    func testLocalVideoAndDataChannels() async throws {
        let id = UUID()
        let host = RemotePeer(id: id, host: true, wan: false)
        let viewer = RemotePeer(id: id, host: false, wan: false)
        let source = RemoteFrames()
        let sink = MobileFrameCounter()
        var track: RTCVideoTrack?
        var hostReady = false, viewerReady = false
        var event: Data?, file: Data?, failure: String?
        host.signal = { [weak viewer] in viewer?.receive($0) }
        viewer.signal = { [weak host] in host?.receive($0) }
        viewer.track = { track = $0 }
        host.opened = { hostReady = true }
        viewer.opened = { viewerReady = true }
        host.onEvent = { event = $0 }
        host.onFile = { file = $0 }
        host.failed = { failure = $0 }
        viewer.failed = { failure = $0 }
        defer {
            track?.remove(sink)
            viewer.close()
            host.close()
        }
        viewer.start(frames: nil)
        host.start(frames: source)
        for _ in 0..<300 {
            if failure != nil || (hostReady && viewerReady && track != nil) { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertNil(failure)
        guard hostReady, viewerReady, let video = track else {
            XCTFail("Local WebRTC connection did not open")
            return
        }
        video.add(sink)
        let request = Data([1, 2, 3])
        let payload = Data(repeating: 0x5a, count: 4096)
        XCTAssertTrue(viewer.send(request))
        XCTAssertTrue(viewer.send(payload, file: true))
        let pixel = try sample()
        for _ in 0..<120 {
            source.push(pixel, time: CMClockGetTime(CMClockGetHostTimeClock()))
            try await Task.sleep(for: .milliseconds(40))
            if failure != nil || (sink.received >= 2 && event != nil && file != nil) { break }
        }
        XCTAssertNil(failure)
        XCTAssertGreaterThanOrEqual(sink.received, 2)
        XCTAssertEqual(event, request)
        XCTAssertEqual(file, payload)
    }

    private func sample() throws -> CVPixelBuffer {
        var buffer: CVPixelBuffer?
        let attributes = [kCVPixelBufferIOSurfacePropertiesKey as String: [:]] as CFDictionary
        let status = CVPixelBufferCreate(nil, 320, 180, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                                         attributes, &buffer)
        XCTAssertEqual(status, kCVReturnSuccess)
        let pixel = try XCTUnwrap(buffer)
        guard CVPixelBufferLockBaseAddress(pixel, []) == kCVReturnSuccess else {
            throw CocoaError(.coderInvalidValue)
        }
        defer { CVPixelBufferUnlockBaseAddress(pixel, []) }
        for plane in 0..<CVPixelBufferGetPlaneCount(pixel) {
            let ptr = try XCTUnwrap(CVPixelBufferGetBaseAddressOfPlane(pixel, plane))
            let length = CVPixelBufferGetBytesPerRowOfPlane(pixel, plane) * CVPixelBufferGetHeightOfPlane(pixel, plane)
            memset(ptr, plane == 0 ? 80 : 128, length)
        }
        return pixel
    }
}
