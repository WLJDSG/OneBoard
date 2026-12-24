import CryptoKit
import Foundation
#if !REMOTE_POLICY_TESTS && !REMOTE_EPHEMERAL_VAULT
import Security
#endif

/// Configuration for a self-hosted coturn server (RFC 8489 / `use-auth-secret`).
/// Stored only in the local Keychain on the host Mac. Never embedded in source or sent to viewers.
struct SelfHostedTurnConfig: Codable, Equatable, Sendable {
    let host: String
    let port: UInt16
    let secret: String
    var enabled: Bool

    var urls: [String] {
        [
            "turn:\(host):\(port)?transport=udp",
            "turn:\(host):\(port)?transport=tcp"
        ]
    }

    var endpointText: String { "\(host):\(port)" }

    init?(host: String, port: Int, secret: String, enabled: Bool = true) {
        guard let validHost = Self.validatedHost(host),
              (1...65535).contains(port),
              let validSecret = Self.validatedSecret(secret) else {
            return nil
        }
        self.host = validHost
        self.port = UInt16(port)
        self.secret = validSecret
        self.enabled = enabled
    }

    static func validatedHost(_ raw: String) -> String? {
        let host = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !host.isEmpty, host.utf8.count <= 253,
              host != "localhost", !host.hasSuffix(".local"),
              host.utf8.allSatisfy({ (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 46 }) else {
            return nil
        }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2,
              labels.allSatisfy({ (1...63).contains($0.utf8.count) && $0.first != "-" && $0.last != "-" }) else {
            return nil
        }
        if labels.count == 4 && labels.allSatisfy({ $0.allSatisfy(\.isASCII) && $0.allSatisfy(\.isNumber) }) {
            let octets = labels.compactMap { Int($0) }
            guard octets.count == 4, octets.allSatisfy({ (0...255).contains($0) }) else { return nil }
            let a = octets[0], b = octets[1]
            // Reject unspecified, private, CGNAT, loopback, link-local, multicast and reserved ranges.
            if a == 0 || a == 10 || a == 127 || a >= 224 { return nil }
            if a == 100 && (64...127).contains(b) { return nil }
            if a == 169 && b == 254 { return nil }
            if a == 172 && (16...31).contains(b) { return nil }
            if a == 192 && b == 168 { return nil }
        }
        return host
    }

    static func validatedSecret(_ raw: String) -> String? {
        let secret = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (16...256).contains(secret.utf8.count),
              secret.utf8.allSatisfy({ (33...126).contains($0) }) else {
            return nil
        }
        return secret
    }

    static func parseEndpoint(_ raw: String, defaultPort: Int = 3478) -> (host: String, port: Int)? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains("/"), !trimmed.contains("?"), !trimmed.contains("@") else {
            return nil
        }
        let parts = trimmed.split(separator: ":", omittingEmptySubsequences: false)
        if parts.count == 1 {
            guard let host = validatedHost(String(parts[0])) else { return nil }
            return (host, defaultPort)
        }
        if parts.count == 2, let port = Int(parts[1]), (1...65535).contains(port),
           let host = validatedHost(String(parts[0])) {
            return (host, port)
        }
        return nil
    }

    func issueGrant(ttlSeconds: Int = 600, now: Date = Date()) -> SelfHostedTurnGrant {
        let clampedTTL = max(60, min(900, ttlSeconds))
        let expiryDate = now.addingTimeInterval(TimeInterval(clampedTTL))
        let expiry = Int64(expiryDate.timeIntervalSince1970)
        let username = "\(expiry):oneboard"
        let mac = HMAC<Insecure.SHA1>.authenticationCode(
            for: Data(username.utf8),
            using: SymmetricKey(data: Data(secret.utf8))
        )
        let credential = Data(mac).base64EncodedString()
        return SelfHostedTurnGrant(
            urls: urls,
            username: username,
            credential: credential,
            expiresAt: expiryDate
        )
    }
}

struct SelfHostedTurnGrant: Equatable, Sendable {
    let urls: [String]
    let username: String
    let credential: String
    let expiresAt: Date

    static func validated(urls: [String], username: String, credential: String,
                          expiresAtMs: Int64, nowMs: Int64) -> SelfHostedTurnGrant? {
        guard (1...4).contains(urls.count),
              urls.allSatisfy(validatedTurnURL),
              (1...256).contains(username.utf8.count),
              username.utf8.allSatisfy({ (33...126).contains($0) }),
              (1...256).contains(credential.utf8.count),
              credential.utf8.allSatisfy({ (33...126).contains($0) }),
              expiresAtMs > nowMs + 30_000,
              expiresAtMs <= nowMs + 960_000 else {
            return nil
        }
        return SelfHostedTurnGrant(
            urls: urls,
            username: username,
            credential: credential,
            expiresAt: Date(timeIntervalSince1970: Double(expiresAtMs) / 1000)
        )
    }

    private static func validatedTurnURL(_ raw: String) -> Bool {
        let lower = raw.lowercased()
        let rest: Substring
        if lower.hasPrefix("turn:") {
            rest = raw.dropFirst(5)
        } else if lower.hasPrefix("turns:") {
            rest = raw.dropFirst(6)
        } else {
            return false
        }
        let pieces = rest.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
        if pieces.count == 2 {
            let query = pieces[1].lowercased()
            guard query == "transport=udp" || query == "transport=tcp" else { return false }
        }
        let authority = String(pieces[0])
        guard SelfHostedTurnConfig.parseEndpoint(authority) != nil else { return false }
        return true
    }
}

actor SelfHostedTurnStore {
    static let shared = SelfHostedTurnStore()
    enum Failure: Error { case invalidConfig, storageUnavailable }

    #if REMOTE_POLICY_TESTS || REMOTE_EPHEMERAL_VAULT
    private var isolated: SelfHostedTurnConfig?

    final class EphemeralBox: @unchecked Sendable {
        private var value: SelfHostedTurnConfig?
        func load() -> SelfHostedTurnConfig? { value }
        func save(_ config: SelfHostedTurnConfig) throws {
            guard SelfHostedTurnConfig.validatedHost(config.host) != nil,
                  SelfHostedTurnConfig.validatedSecret(config.secret) != nil else {
                throw Failure.invalidConfig
            }
            value = config
        }
        func clear() { value = nil }
    }

    static func ephemeralBoxForTesting() -> EphemeralBox { EphemeralBox() }
    #else
    private var query: [String: Any] {
        var value: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.oneboard.remote.self-hosted-turn.v1",
            kSecAttrAccount as String: "relay",
            kSecAttrSynchronizable as String: false
        ]
        #if !os(macOS)
        value[kSecUseDataProtectionKeychain as String] = true
        #if ONEBOARD_REMOTE_UI_TESTS
        value[kSecAttrService as String] = "com.oneboard.remote.self-hosted-turn.ui-fixture.v1"
        #endif
        #endif
        return value
    }
    #endif

    func load() throws -> SelfHostedTurnConfig? {
        #if REMOTE_POLICY_TESTS || REMOTE_EPHEMERAL_VAULT
        return isolated
        #else
        var lookup = query
        lookup[kSecReturnData as String] = true
        lookup[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(lookup as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data, data.count <= 4096,
              let config = try? JSONDecoder().decode(SelfHostedTurnConfig.self, from: data),
              SelfHostedTurnConfig.validatedHost(config.host) != nil,
              SelfHostedTurnConfig.validatedSecret(config.secret) != nil else {
            throw Failure.storageUnavailable
        }
        return config
        #endif
    }

    func save(_ config: SelfHostedTurnConfig) throws {
        guard SelfHostedTurnConfig.validatedHost(config.host) != nil,
              SelfHostedTurnConfig.validatedSecret(config.secret) != nil else {
            throw Failure.invalidConfig
        }
        #if REMOTE_POLICY_TESTS || REMOTE_EPHEMERAL_VAULT
        isolated = config
        #else
        let data = try JSONEncoder().encode(config)
        let attrs: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        var status = SecItemUpdate(query as CFDictionary, attrs as CFDictionary)
        if status == errSecItemNotFound {
            var item = query
            item.merge(attrs) { _, new in new }
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw Failure.storageUnavailable }
        #endif
    }

    func clear() throws {
        #if REMOTE_POLICY_TESTS || REMOTE_EPHEMERAL_VAULT
        isolated = nil
        #else
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw Failure.storageUnavailable
        }
        #endif
    }
}

/// Coordinates automatic P2P-first fallback to a private coturn server.
/// Only ephemeral HMAC credentials (never the shared secret) travel over the encrypted signaling pipe.
@MainActor
final class SelfHostedRelayCoordinator {
    private struct WorkerTurnResponse: Decodable {
        let urls: [String]
        let username: String
        let credential: String
        let expiresAt: Int64
    }

    private struct Transition: Codable {
        enum Kind: String, Codable { case request, prepare, ready, unavailable }
        let v: Int
        let mode: String
        let kind: Kind
        let next: UInt64
        let urls: [String]?
        let username: String?
        let credential: String?
        let expiresAtMs: Int64?
    }

    private enum Phase { case direct, waiting, preparing, relayed, stopped }

    private let mailbox: WorkerMailbox?
    private let config: SelfHostedTurnConfig?
    private let host: Bool
    private let session: UUID
    private let beginICE: (UInt64) -> Bool
    private let willSwitch: () -> Void
    private weak var peer: RemotePeer?

    private var phase = Phase.direct
    private var generation: UInt64 = 1
    private var pendingGrant: SelfHostedTurnGrant?
    private var fallbackTimer: Task<Void, Never>?
    private var switchTimeout: Task<Void, Never>?
    private var fetchTask: Task<Void, Never>?

    private var hasHostFallback: Bool {
        (config?.enabled == true) || mailbox != nil
    }

    init(mailbox: WorkerMailbox? = nil, config: SelfHostedTurnConfig?, peer: RemotePeer,
         session: UUID, host: Bool,
         beginICE: @escaping (UInt64) -> Bool, willSwitch: @escaping () -> Void) {
        self.mailbox = mailbox
        self.config = (config?.enabled == true) ? config : nil
        self.peer = peer
        self.session = session
        self.host = host
        self.beginICE = beginICE
        self.willSwitch = willSwitch
    }

    var signalingNeeded: Bool {
        if host {
            return hasHostFallback && phase != .stopped && phase != .relayed
        }
        return phase == .direct || phase == .waiting
    }

    var switching: Bool {
        phase == .waiting || phase == .preparing
    }

    func onRemoteDescriptionSet() {
        guard host, hasHostFallback, phase == .direct, fallbackTimer == nil else { return }
        // Give LAN, IPv6 and Cloudflare STUN IPv4 direct P2P 12 seconds before falling back to TURN.
        fallbackTimer = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(12)) } catch { return }
            guard let self, !Task.isCancelled, self.phase == .direct else { return }
            self.beginHostFallback()
        }
    }

    func markDirectConnected() {
        fallbackTimer?.cancel()
        fallbackTimer = nil
        switchTimeout?.cancel()
        switchTimeout = nil
        fetchTask?.cancel()
        fetchTask = nil
        if phase == .direct {
            phase = .stopped
        }
    }

    func iceFailed() -> Bool {
        if switching { return true }
        guard phase == .direct else { return false }
        if host {
            guard hasHostFallback else { return false }
            beginHostFallback()
            return true
        } else {
            phase = .waiting
            willSwitch()
            armSwitchTimeout()
            send(.request, next: generation + 1, grant: nil)
            return true
        }
    }

    func receive(_ packet: SignalPacket) {
        guard phase != .stopped, packet.kind == .relay, packet.session == session,
              packet.generation == generation, packet.value.utf8.count <= 1024,
              let msg = try? JSONDecoder().decode(Transition.self, from: Data(packet.value.utf8)),
              msg.v == 1, msg.mode == "self-hosted", msg.next == generation + 1 else {
            return
        }
        if host {
            switch msg.kind {
            case .request:
                guard phase == .direct else { return }
                if hasHostFallback {
                    beginHostFallback()
                } else {
                    send(.unavailable, next: generation + 1, grant: nil)
                    phase = .stopped
                }
            case .ready:
                guard phase == .preparing, let grant = pendingGrant else { return }
                commit(grant)
            case .prepare, .unavailable:
                break
            }
        } else {
            switch msg.kind {
            case .prepare:
                guard phase == .direct || phase == .waiting else { return }
                guard let urls = msg.urls, let username = msg.username,
                      let credential = msg.credential, let expiresAtMs = msg.expiresAtMs,
                      let grant = SelfHostedTurnGrant.validated(
                          urls: urls,
                          username: username,
                          credential: credential,
                          expiresAtMs: expiresAtMs,
                          nowMs: WorkerTransport.now()
                      ) else {
                    stop()
                    peer?.fallbackRelayFailed()
                    return
                }
                switchTimeout?.cancel()
                switchTimeout = nil
                willSwitch()
                send(.ready, next: generation + 1, grant: nil)
                commit(grant)
            case .unavailable:
                stop()
                peer?.fallbackRelayFailed()
            case .request, .ready:
                break
            }
        }
    }

    private func beginHostFallback() {
        guard host, phase == .direct, hasHostFallback else { return }
        fallbackTimer?.cancel()
        fallbackTimer = nil
        phase = .preparing
        willSwitch()
        armSwitchTimeout()
        if let config {
            let grant = config.issueGrant(ttlSeconds: 600)
            pendingGrant = grant
            send(.prepare, next: generation + 1, grant: grant)
            return
        }
        guard let mailbox else {
            send(.unavailable, next: generation + 1, grant: nil)
            stop()
            peer?.fallbackRelayFailed()
            return
        }
        fetchTask = Task { [weak self] in
            do {
                let data = try await mailbox.post(path: "/v1/turn-credentials", body: Data("{}".utf8))
                guard let self, !Task.isCancelled, self.phase == .preparing else { return }
                guard let res = try? JSONDecoder().decode(WorkerTurnResponse.self, from: data),
                      let grant = SelfHostedTurnGrant.validated(
                          urls: res.urls,
                          username: res.username,
                          credential: res.credential,
                          expiresAtMs: res.expiresAt,
                          nowMs: WorkerTransport.now()
                      ) else {
                    self.send(.unavailable, next: self.generation + 1, grant: nil)
                    self.stop()
                    self.peer?.fallbackRelayFailed()
                    return
                }
                self.pendingGrant = grant
                self.send(.prepare, next: self.generation + 1, grant: grant)
            } catch {
                guard let self, !Task.isCancelled, self.phase == .preparing else { return }
                self.send(.unavailable, next: self.generation + 1, grant: nil)
                self.stop()
                self.peer?.fallbackRelayFailed()
            }
        }
    }

    private func armSwitchTimeout() {
        switchTimeout?.cancel()
        switchTimeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(15)) } catch { return }
            guard let self, !Task.isCancelled, self.switching else { return }
            self.stop()
            self.peer?.fallbackRelayFailed()
        }
    }

    private func send(_ kind: Transition.Kind, next: UInt64, grant: SelfHostedTurnGrant?) {
        guard let peer else { return }
        let msg = Transition(
            v: 1,
            mode: "self-hosted",
            kind: kind,
            next: next,
            urls: grant?.urls,
            username: grant?.username,
            credential: grant?.credential,
            expiresAtMs: grant.map { Int64($0.expiresAt.timeIntervalSince1970 * 1000) }
        )
        guard let data = try? JSONEncoder().encode(msg), data.count <= 1024 else { return }
        peer.signal(SignalPacket(
            session: session,
            kind: .relay,
            value: String(decoding: data, as: UTF8.self),
            generation: generation
        ))
    }

    private func commit(_ grant: SelfHostedTurnGrant) {
        guard phase != .stopped, let peer, beginICE(generation + 1) else {
            stop()
            self.peer?.fallbackRelayFailed()
            return
        }
        switchTimeout?.cancel()
        switchTimeout = nil
        fallbackTimer?.cancel()
        fallbackTimer = nil
        pendingGrant = nil
        generation += 1
        phase = .relayed
        peer.replaceTransport(generation: generation, selfHostedGrant: grant)
    }

    func stop() {
        phase = .stopped
        fallbackTimer?.cancel()
        fallbackTimer = nil
        switchTimeout?.cancel()
        switchTimeout = nil
        fetchTask?.cancel()
        fetchTask = nil
        pendingGrant = nil
    }
}
