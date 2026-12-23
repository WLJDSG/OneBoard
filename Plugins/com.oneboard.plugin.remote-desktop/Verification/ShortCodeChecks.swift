#if REMOTE_POLICY_TESTS
import Foundation
import Network

/// Real OPAQUE, AES-GCM and TCP. The test build binds the listener exclusively
/// to loopback and never advertises a Bonjour service or prints credentials.
@MainActor
enum ShortCodeChecks {
    private struct Failure: Error { let step: String }

    @MainActor
    private final class InvitationSink {
        var pipes = [SignalPipe]()
        var count = 0

        func accept(_ connection: NWConnection) {
            guard pipes.count < 2 else { connection.cancel(); return }
            let pipe = SignalPipe()
            pipes.append(pipe)
            pipe.received = { [weak self] packet in
                if packet.kind == .invite { self?.count += 1 }
            }
            pipe.start(connection)
        }
    }

    private static func require(_ condition: Bool, _ step: String) throws {
        if !condition { throw Failure(step: step) }
    }

    private static func wait(_ step: String, until condition: () -> Bool) async throws {
        let end = ContinuousClock.now.advanced(by: .seconds(12))
        while !condition() {
            try require(ContinuousClock.now < end, step)
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    static func run() async throws {
        try require(RemoteShortCode.valid("000012"), "leading zeros")
        for invalid in ["", "12345", "1234567", "１２３４５６", "12345 ", "12345A"] {
            try require(!RemoteShortCode.valid(invalid), "non-ASCII or malformed code")
        }
        let host = RemoteShortCode()
        let client = RemoteShortCode()
        defer { client.stop(); host.stop() }
        let material = PairingMaterial()
        let name = RemoteShortCode.serviceName(for: material)
        try require(name == "OneBoard PIN · " + String(material.channel.prefix(6)) &&
                    RemoteShortCode.isService(name) && !RemoteShortCode.isService(name + " (2)") &&
                    !RemoteShortCode.isService("OneBoard · abc123"), "distinct invitation name")
        var displayed = ""
        func open() async throws -> RemoteDevice {
            try host.publish(material) { displayed = $0 }
            try await wait("loopback listener not ready") { !displayed.isEmpty }
            try require(RemoteShortCode.valid(displayed), "invalid published code")
            guard let port = host.testPort else { throw Failure(step: "no loopback port") }
            return RemoteDevice(id: "test", name: name, endpoint: .hostPort(host: "127.0.0.1", port: port))
        }
        func request(_ pin: String, _ device: RemoteDevice) async throws -> PairingMaterial? {
            var finished = false
            var result: PairingMaterial?
            client.request(pin, from: device) {
                result = $0
                finished = true
            }
            try await wait("client or server did not finish") { finished && !host.testBusy }
            return result
        }

        let first = try await open()
        let wrong = displayed == "000000" ? "000001" : "000000"
        let rejected = try await request(wrong, first)
        try require(rejected == nil && host.testAttempts == 1 && !displayed.isEmpty, "wrong PIN accepted")
        let correct = try await request(displayed, first)
        try require(correct?.code == material.code && correct?.channel == material.channel &&
                    host.testPort == nil && displayed.isEmpty, "single-use recovery failed")
        let replayed = try await request(material.code, first)
        try require(replayed == nil && displayed.isEmpty && host.testPort == nil, "consumed PIN accepted replay")

        let second = try await open()
        var other = second.name
        other = String(other.dropLast()) + (other.last == "0" ? "1" : "0")
        let renamed = RemoteDevice(id: "renamed", name: other, endpoint: second.endpoint)
        let mismatched = try await request(displayed, renamed)
        try require(mismatched == nil && displayed.isEmpty, "different public channel accepted")

        host.testLimits(attempt: .milliseconds(650))
        let third = try await open()
        let stalled = NWConnection(to: third.endpoint, using: .tcp)
        defer { stalled.cancel() }
        stalled.start(queue: .main)
        try await wait("timeout did not count") { host.testAttempts == 1 && !host.testBusy }
        for number in 2...3 {
            let interrupted = NWConnection(to: third.endpoint, using: .tcp)
            interrupted.start(queue: .main)
            try await wait("interrupted attempt not admitted") { host.testAttempts == number }
            interrupted.cancel()
            try await wait("interrupted attempt not released") { !host.testBusy }
        }
        try require(displayed.isEmpty && host.testPort == nil, "listener retained after three attempts")

        host.testLimits()
        let fourth = try await open()
        var obsolete = false
        client.request(displayed, from: fourth) { _ in obsolete = true }
        client.stop()
        host.stop()
        try require(displayed.isEmpty && !host.testBusy && host.testPort == nil, "stop retained invitation")
        host.testLimits(invitation: .seconds(1))
        _ = try await open()
        try await wait("invitation did not expire") { displayed.isEmpty }
        try require(host.testPort == nil && !obsolete, "expired or cancelled callback escaped")
        try await discovery()
    }

    // Feed only synthetic browser results. Both the PIN exchange and the
    // subsequent TLS invitation run through the production transports.
    private static func discovery() async throws {
        let viewer = RemoteSession()
        let publisher = RemoteShortCode()
        let material = PairingMaterial()
        let parameters = material.parameters()
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let tls = try NWListener(using: parameters)
        let sink = InvitationSink()
        tls.newConnectionHandler = { connection in
            MainActor.assumeIsolated { sink.accept(connection) }
        }
        tls.start(queue: .main)
        defer {
            viewer.stop()
            publisher.stop()
            tls.cancel()
            sink.pipes.forEach { $0.close() }
        }
        var pin = ""
        try publisher.publish(material) { pin = $0 }
        try await wait("discovery listeners unavailable") { tls.port != nil && !pin.isEmpty }
        guard let tlsPort = tls.port, let pinPort = publisher.testPort else {
            throw Failure(step: "discovery port unavailable")
        }
        let normal = RemoteDevice(id: "tls", name: material.invitationServiceName,
                                  endpoint: .hostPort(host: "127.0.0.1", port: tlsPort))
        let target = RemoteDevice(id: "pin", name: RemoteShortCode.serviceName(for: material),
                                  endpoint: .hostPort(host: "127.0.0.1", port: pinPort))
        let alternateName = String(target.name.dropLast()) + (target.name.last == "0" ? "1" : "0")
        let other = RemoteDevice(id: "other", name: alternateName, endpoint: target.endpoint)
        viewer.pairingCode = pin
        viewer.quickConnect()
        try require(viewer.connecting && viewer.quickWork != nil, "cold discovery not started")
        try await Task.sleep(for: .milliseconds(60))
        viewer.cancelQuickConnect()
        viewer.nearby = [target, other, normal]
        try require(!viewer.connecting && viewer.quickWork == nil && viewer.pairingCode.isEmpty &&
                    viewer.pinTargets.count == 2, "cancelled discovery retained state")
        viewer.pairingCode = pin
        viewer.quickConnect()
        try await wait("multiple targets did not require selection") { !viewer.connecting }
        try require(viewer.status.contains("点选") && viewer.links.isEmpty && publisher.testAttempts == 0,
                    "implicit PIN attempt on ambiguous or cancelled discovery")

        // The ordinary service arrives after the PIN service has gone away.
        viewer.nearby = [other, target]
        viewer.quickConnect(target)
        viewer.quickConnect(target)
        try await wait("explicit PIN selection failed") { pin.isEmpty }
        viewer.nearby = [normal]
        try await wait("no TLS invitation after PIN") { sink.count == 1 }
        try require(viewer.quickWork == nil && viewer.pairingCode.isEmpty && publisher.testAttempts == 1,
                    "duplicate PIN exchange or retained code")
        viewer.stop()
        viewer.pairingCode = material.code
        viewer.quickConnect()
        try await Task.sleep(for: .milliseconds(80))
        viewer.nearby = [other, normal]
        try await wait("QR failed to match late TLS service") { sink.count == 2 }
        try require(publisher.testAttempts == 1 && viewer.viewer?.name == normal.name,
                    "QR triggered a PIN attempt or selected a different Mac")
        viewer.stop()
        viewer.pairingCode = material.code
        viewer.quickConnect()
        try await wait("missing invitation did not time out") { !viewer.connecting }
        try require(viewer.links.isEmpty && viewer.quickWork == nil && !viewer.status.isEmpty,
                    "timeout left a pending connection")
    }
}
#endif
