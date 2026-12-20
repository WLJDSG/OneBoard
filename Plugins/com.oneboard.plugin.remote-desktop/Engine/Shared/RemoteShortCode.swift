import CryptoKit
import Foundation
import Network

/// A second, short-lived Bonjour endpoint for the current invitation. The
/// original listener still authenticates TLS and requires local approval.
@MainActor
final class RemoteShortCode {
    private static let prefix = "OneBoard PIN · "
    private static let type = "_ob-remote._tcp"
    private var listener: NWListener?
    private var connection: NWConnection?
    private var expiry: Task<Void, Never>?
    private var timeout: Task<Void, Never>?
    private var exchange: Task<Void, Never>?
    private var update: ((String) -> Void)?
    private var completion: ((PairingMaterial?) -> Void)?
    private var attempts = 0
    private var consumed = false
    private var lifetime: Duration = .seconds(90)
    private var attemptLimit: Duration = .seconds(10)

    #if REMOTE_POLICY_TESTS || ONEBOARD_REMOTE_UI_TESTS
    var testPort: NWEndpoint.Port? { listener?.port }
    var testAttempts: Int { attempts }
    var testBusy: Bool { connection != nil }
    func testLimits(invitation: Duration = .seconds(90), attempt: Duration = .seconds(10)) {
        lifetime = invitation
        attemptLimit = attempt
    }
    #endif

    static func serviceName(for material: PairingMaterial) -> String {
        prefix + String(material.channel.prefix(6))
    }

    static func isService(_ name: String) -> Bool {
        guard name.utf8.count == prefix.utf8.count + 6, name.hasPrefix(prefix) else { return false }
        return name.utf8.suffix(6).allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    static func valid(_ pin: String) -> Bool {
        pin.utf8.count == 6 && pin.utf8.allSatisfy { (48...57).contains($0) }
    }

    private static func parameters() -> NWParameters {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.connectionTimeout = 8
        let parameters = NWParameters(tls: nil, tcp: tcp)
        parameters.prohibitedInterfaceTypes = [.cellular]
        return parameters
    }

    func publish(_ material: PairingMaterial, update: @escaping (String) -> Void) throws {
        stop()
        guard material.code.utf8.count == 32 else { throw ShortCodeFailure.invalid }
        let parameters = Self.parameters()
        #if REMOTE_POLICY_TESTS || ONEBOARD_REMOTE_UI_TESTS
        // The test peer has no LAN interface. Older simulator runtimes may
        // reject loopback as non-link-local before the accept callback.
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        #else
        parameters.acceptLocalOnly = true
        #endif
        let server = try NWListener(using: parameters)
        let name = Self.serviceName(for: material)
        #if !REMOTE_POLICY_TESTS && !ONEBOARD_REMOTE_UI_TESTS
        var service = NWListener.Service(name: name, type: Self.type)
        service.noAutoRename = true
        server.service = service
        #endif
        #if ONEBOARD_REMOTE_UI_TESTS && os(iOS)
        guard ProcessInfo.processInfo.environment["ONEBOARD_TEST_SESSION"] == "1" else {
            throw ShortCodeFailure.invalid
        }
        let pin = "001234" // Isolated UI fixture, bound to loopback above.
        #else
        var random = SystemRandomNumberGenerator()
        let pin = String(format: "%06u", UInt32.random(in: 0..<1_000_000, using: &random))
        #endif
        let end = ContinuousClock.now.advanced(by: lifetime)
        attempts = 0
        consumed = false
        listener = server
        self.update = update
        server.stateUpdateHandler = { [weak self, weak server] state in
            MainActor.assumeIsolated {
                guard let self, let server, self.listener === server else { return }
                switch state {
                case .ready where ContinuousClock.now < end: self.update?(pin)
                case .ready, .failed, .waiting, .cancelled: self.stop()
                default: break
                }
            }
        }
        server.newConnectionHandler = { [weak self, weak server] peer in
            MainActor.assumeIsolated {
                guard let self, let server, self.listener === server, self.connection == nil,
                      !self.consumed, self.attempts < 3, ContinuousClock.now < end else {
                    peer.cancel()
                    return
                }
                // Count admission, including EOF, timeout and malformed first frames.
                self.attempts += 1
                let deadline = min(end, ContinuousClock.now.advanced(by: self.attemptLimit))
                self.start(peer, until: deadline)
                self.exchange = Task { [weak self] in
                    do {
                        let box = try await ShortCodeHandshake.shared.serve(peer, pin: pin, name: name,
                                                                          material: material, until: deadline)
                        guard self?.connection === peer, !Task.isCancelled else { return }
                        // Never make a verified invitation available for a second attempt,
                        // even if the final TCP write is interrupted.
                        self?.consumed = true
                        try await ShortCodeHandshake.shared.sendBox(box, to: peer, until: deadline)
                    } catch { /* All failures close the peer without a diagnostic on the wire. */ }
                    self?.finish(peer, result: nil)
                }
            }
        }
        expiry = Task { [weak self, weak server] in
            do { try await Task.sleep(until: end, clock: .continuous) } catch { return }
            guard let self, let server, self.listener === server else { return }
            self.stop()
        }
        server.start(queue: .main)
    }

    func request(_ pin: String, from device: RemoteDevice, completion: @escaping (PairingMaterial?) -> Void) {
        stop()
        guard Self.valid(pin), Self.isService(device.name), Self.matchesEndpoint(device) else {
            completion(nil)
            return
        }
        self.completion = completion
        let peer = NWConnection(to: device.endpoint, using: Self.parameters())
        let deadline = ContinuousClock.now.advanced(by: attemptLimit)
        start(peer, until: deadline)
        exchange = Task { [weak self] in
            let material = try? await ShortCodeHandshake.shared.recover(peer, pin: pin, name: device.name,
                                                                       until: deadline)
            self?.finish(peer, result: ContinuousClock.now < deadline ? material : nil)
        }
    }

    private static func matchesEndpoint(_ device: RemoteDevice) -> Bool {
        #if REMOTE_POLICY_TESTS || ONEBOARD_REMOTE_UI_TESTS
        if case .hostPort(let host, _) = device.endpoint { return host == "127.0.0.1" }
        return false
        #else
        guard case .service(let name, let kind, let domain, _) = device.endpoint else { return false }
        return name == device.name && (kind == type || kind == type + ".") &&
            (domain == "local." || domain == "local" || domain.isEmpty)
        #endif
    }

    private func start(_ peer: NWConnection, until deadline: ContinuousClock.Instant) {
        connection = peer
        timeout = Task { [weak self, weak peer] in
            do { try await Task.sleep(until: deadline, clock: .continuous) } catch { return }
            if let peer { self?.finish(peer, result: nil) }
        }
        peer.start(queue: .global(qos: .userInitiated))
    }

    private func finish(_ peer: NWConnection, result: PairingMaterial?) {
        guard connection === peer else { return }
        let callback = completion
        cancelExchange()
        if consumed || attempts >= 3 { unpublish() }
        callback?(result)
    }

    private func cancelExchange() {
        completion = nil
        timeout?.cancel()
        timeout = nil
        exchange?.cancel()
        exchange = nil
        connection?.cancel()
        connection = nil
    }

    private func unpublish() {
        expiry?.cancel()
        expiry = nil
        listener?.cancel()
        listener = nil
        let callback = update
        update = nil
        callback?("")
    }

    func stop() {
        cancelExchange()
        unpublish()
    }

    deinit {
        expiry?.cancel()
        timeout?.cancel()
        exchange?.cancel()
        listener?.cancel()
        connection?.cancel()
    }
}

private enum ShortCodeFailure: Error { case invalid }

/// Serializes the bounded OPAQUE operations off the UI actor. Only one read or
/// write per endpoint is pending at a time. Cancelling the NWConnection wakes it.
private actor ShortCodeHandshake {
    static let shared = ShortCodeHandshake()
    private let capacity: UInt32 = 1024
    private enum Message: UInt8 { case request = 1, response, proof, box }

    private func clear(_ bytes: inout [UInt8]) {
        bytes.withUnsafeMutableBytes { buffer in
            _ = buffer.initializeMemory(as: UInt8.self, repeating: 0)
        }
    }

    private func check(_ deadline: ContinuousClock.Instant) throws {
        guard !Task.isCancelled, ContinuousClock.now < deadline else { throw ShortCodeFailure.invalid }
    }

    private func context(_ name: String) -> Data { Data(("OneBoard/ShortCode/v1\n" + name).utf8) }

    func serve(_ peer: NWConnection, pin: String, name: String, material: PairingMaterial,
               until deadline: ContinuousClock.Instant) async throws -> Data {
        let request = try await read(.request, from: peer)
        try check(deadline)
        let (handle, response) = try begin(pin, request: request)
        var pending = true
        defer { if pending { ob_remote_pake_destroy_v1(handle) } }
        try check(deadline)
        try await write(.response, response, to: peer)
        let proof = try await read(.proof, from: peer)
        try check(deadline)
        var key = [UInt8](repeating: 0, count: 32)
        defer { clear(&key) }
        pending = false // The Rust finish functions consume the handle on all paths.
        guard ob_remote_pake_server_finish_v1(handle, Array(proof), UInt32(proof.count), &key, 32) == 1
        else { throw ShortCodeFailure.invalid }
        try check(deadline)
        var bytes = Data(material.code.utf8)
        defer { bytes.resetBytes(in: 0..<bytes.count) }
        let box = try AES.GCM.seal(bytes, using: SymmetricKey(data: key), authenticating: context(name))
        guard let sealed = box.combined else { throw ShortCodeFailure.invalid }
        return sealed
    }

    func sendBox(_ box: Data, to peer: NWConnection, until deadline: ContinuousClock.Instant) async throws {
        try check(deadline)
        try await write(.box, box, to: peer)
    }

    func recover(_ peer: NWConnection, pin: String, name: String,
                 until deadline: ContinuousClock.Instant) async throws -> PairingMaterial {
        try check(deadline)
        let (handle, request) = try begin(pin, request: nil)
        var pending = true
        defer { if pending { ob_remote_pake_destroy_v1(handle) } }
        try check(deadline)
        try await write(.request, request, to: peer)
        let response = try await read(.response, from: peer)
        try check(deadline)
        var proof = [UInt8](repeating: 0, count: Int(capacity))
        var key = [UInt8](repeating: 0, count: 32)
        defer {
            clear(&proof)
            clear(&key)
        }
        pending = false
        let length = ob_remote_pake_client_finish_v1(handle, Array(response), UInt32(response.count),
                                                    &proof, capacity, &key, 32)
        guard length > 0, length <= capacity else { throw ShortCodeFailure.invalid }
        try check(deadline)
        try await write(.proof, Data(proof.prefix(Int(length))), to: peer)
        let sealed = try await read(.box, from: peer)
        try check(deadline)
        guard sealed.count == 12 + 32 + 16 else { throw ShortCodeFailure.invalid }
        let box = try AES.GCM.SealedBox(combined: sealed)
        var bytes = try AES.GCM.open(box, using: SymmetricKey(data: key), authenticating: context(name))
        defer { bytes.resetBytes(in: 0..<bytes.count) }
        guard let material = PairingMaterial(String(decoding: bytes, as: UTF8.self)),
              await RemoteShortCode.serviceName(for: material) == name else { throw ShortCodeFailure.invalid }
        return material
    }

    private func begin(_ pin: String, request: Data?) throws -> (UInt64, Data) {
        var digits = Array(pin.utf8)
        var output = [UInt8](repeating: 0, count: Int(capacity))
        defer {
            clear(&digits)
            clear(&output)
        }
        var length: UInt32 = 0
        let handle: UInt64
        if let request {
            handle = ob_remote_pake_server_start_v1(digits, UInt32(digits.count), Array(request), UInt32(request.count),
                                                    &output, capacity, &length)
        } else {
            handle = ob_remote_pake_client_start_v1(digits, UInt32(digits.count), &output, capacity, &length)
        }
        guard handle != 0, length > 0, length <= capacity else {
            if handle != 0 { ob_remote_pake_destroy_v1(handle) }
            throw ShortCodeFailure.invalid
        }
        return (handle, Data(output.prefix(Int(length))))
    }

    // Version, step, uint16 big-endian payload length. No peer-supplied allocation over 1 KiB.
    private func write(_ kind: Message, _ bytes: Data, to peer: NWConnection) async throws {
        guard !bytes.isEmpty, bytes.count <= Int(capacity) else { throw ShortCodeFailure.invalid }
        var wire = Data([1, kind.rawValue, UInt8(bytes.count >> 8), UInt8(truncatingIfNeeded: bytes.count)])
        wire.append(bytes)
        try await withCheckedThrowingContinuation { (result: CheckedContinuation<Void, Error>) in
            peer.send(content: wire, contentContext: kind == .box ? .finalMessage : .defaultMessage,
                      isComplete: true, completion: .contentProcessed { error in
                if let error { result.resume(throwing: error) }
                else { result.resume() }
            })
        }
    }

    private func read(_ kind: Message, from peer: NWConnection) async throws -> Data {
        let header = Array(try await receive(4, from: peer))
        guard header[0] == 1, header[1] == kind.rawValue else { throw ShortCodeFailure.invalid }
        let count = Int(header[2]) * 256 + Int(header[3])
        guard count > 0, count <= Int(capacity) else { throw ShortCodeFailure.invalid }
        return try await receive(count, from: peer)
    }

    private func receive(_ count: Int, from peer: NWConnection) async throws -> Data {
        try Task.checkCancellation()
        return try await withCheckedThrowingContinuation { result in
            peer.receive(minimumIncompleteLength: count, maximumLength: count) { bytes, _, _, error in
                guard error == nil, let bytes, bytes.count == count else {
                    result.resume(throwing: ShortCodeFailure.invalid)
                    return
                }
                result.resume(returning: bytes)
            }
        }
    }
}
