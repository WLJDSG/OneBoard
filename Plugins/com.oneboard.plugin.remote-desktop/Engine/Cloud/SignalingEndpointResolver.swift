import CryptoKit
import Foundation

struct SignedEndpointsManifest: Codable, Equatable, Sendable {
    static let expectedFormat = "oneboard-remote-endpoints-v1"

    let format: String
    let version: Int
    let issuedAt: Int64
    let hosts: [String]
    let signature: String

    static func canonicalPayload(version: Int, issuedAt: Int64, hosts: [String]) -> Data {
        let text = [expectedFormat, String(version), String(issuedAt), hosts.joined(separator: ",")]
            .joined(separator: "\n")
        return Data(text.utf8)
    }
}

/// Resolves and verifies Ed25519-signed signaling endpoint lists so domain
/// migrations can roll out without rebuilding Mac or iOS clients.
final class SignalingEndpointResolver: @unchecked Sendable {
    static let builtInDefaultHost = "signal.hhdks.top"
    static let builtInPublicKeyBase64 = "R7LzzsDggKwXxrkeugGPL/ADKz6eIjROwsPdmvVH89I="
    static let releaseFallbackURL = URL(string: "https://github.com/WLJDSG/OneBoard-Plugins/releases/latest/download/remote-endpoints.json")!
    static let defaultStorageKey = "oneboard.remote.signedEndpoints.v1"

    private static let maxPayloadBytes = 8_192
    private static let maxClockSkewMs: Int64 = 86_400_000
    private static let refreshIntervalSeconds: TimeInterval = 6 * 3_600
    private static let forcedRefreshCooldownSeconds: TimeInterval = 15

    static let shared = SignalingEndpointResolver(
        storageKey: {
            #if REMOTE_POLICY_TESTS || REMOTE_EPHEMERAL_VAULT || ONEBOARD_REMOTE_UI_TESTS
            return nil
            #else
            return defaultStorageKey
            #endif
        }(),
        publicKeyData: Data(base64Encoded: builtInPublicKeyBase64) ?? Data()
    )

    private let lock = NSLock()
    private let storageKey: String?
    private let publicKeyData: Data
    private var cachedManifest: SignedEndpointsManifest?
    private var lastRefreshAttempt: Date?
    private var lastForcedRefreshAttempt: Date?
    private var refreshing = false

    private final class HTTPSOnlyRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest,
                        completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            if request.url?.scheme?.lowercased() == "https" {
                completionHandler(request)
            } else {
                completionHandler(nil)
            }
        }
    }

    init(storageKey: String?, publicKeyData: Data) {
        self.storageKey = storageKey
        self.publicKeyData = publicKeyData
        if let storageKey,
           let cached = UserDefaults.standard.data(forKey: storageKey),
           let manifest = Self.verify(cached, publicKeyData: publicKeyData) {
            self.cachedManifest = manifest
        }
    }

    static func validatedPublicHost(_ raw: String) -> String? {
        let host = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !host.isEmpty, host.utf8.count <= 253 else { return nil }
        guard host != "localhost",
              !host.hasSuffix(".localhost"),
              !host.hasSuffix(".local"),
              !host.hasSuffix(".internal"),
              !host.hasSuffix(".home.arpa"),
              !host.hasSuffix(".lan"),
              !host.hasSuffix(".invalid"),
              !host.hasSuffix(".test"),
              !host.hasSuffix(".example") else {
            return nil
        }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2,
              labels.allSatisfy({ label in
                  (1...63).contains(label.utf8.count) &&
                  label.first != "-" && label.last != "-" &&
                  label.utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) || $0 == 45 }
              }) else {
            return nil
        }
        guard let tld = labels.last, tld.utf8.contains(where: { (97...122).contains($0) }) else {
            return nil
        }
        return host
    }

    static func verify(_ data: Data,
                       publicKeyData: Data,
                       minVersion: Int = 1,
                       nowMs: Int64 = WorkerTransport.now()) -> SignedEndpointsManifest? {
        guard !data.isEmpty, data.count <= maxPayloadBytes,
              publicKeyData.count == 32,
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: publicKeyData),
              let manifest = try? JSONDecoder().decode(SignedEndpointsManifest.self, from: data),
              manifest.format == SignedEndpointsManifest.expectedFormat,
              manifest.version >= max(1, minVersion),
              manifest.issuedAt > 0,
              manifest.issuedAt <= nowMs + maxClockSkewMs,
              (1...4).contains(manifest.hosts.count),
              let sig = Data(base64Encoded: manifest.signature),
              sig.count == 64 else {
            return nil
        }
        var seen = Set<String>()
        var normalizedHosts: [String] = []
        for rawHost in manifest.hosts {
            guard let host = validatedPublicHost(rawHost),
                  host == rawHost,
                  seen.insert(host).inserted else {
                return nil
            }
            normalizedHosts.append(host)
        }
        let payload = SignedEndpointsManifest.canonicalPayload(
            version: manifest.version,
            issuedAt: manifest.issuedAt,
            hosts: normalizedHosts
        )
        guard key.isValidSignature(sig, for: payload) else {
            return nil
        }
        return manifest
    }

    var activeHosts: [String] {
        lock.lock()
        let verified = cachedManifest?.hosts ?? []
        lock.unlock()
        var result: [String] = []
        var seen = Set<String>()
        for host in verified + [Self.builtInDefaultHost] {
            if seen.insert(host).inserted {
                result.append(host)
            }
        }
        return result
    }

    var primaryHost: String {
        activeHosts.first ?? Self.builtInDefaultHost
    }

    var currentVersion: Int? {
        lock.lock()
        defer { lock.unlock() }
        return cachedManifest?.version
    }

    func isTrustedHost(_ host: String) -> Bool {
        let lower = host.lowercased()
        if lower == Self.builtInDefaultHost { return true }
        lock.lock()
        let hosts = cachedManifest?.hosts ?? []
        lock.unlock()
        return hosts.contains(lower)
    }

    @discardableResult
    func applyVerified(_ data: Data, nowMs: Int64 = WorkerTransport.now()) -> Bool {
        guard let manifest = Self.verify(data, publicKeyData: publicKeyData, minVersion: 1, nowMs: nowMs) else {
            return false
        }
        lock.lock()
        let existingVersion = cachedManifest?.version
        if let existingVersion, manifest.version < existingVersion {
            lock.unlock()
            return false
        }
        if let existingVersion, manifest.version == existingVersion {
            lock.unlock()
            return false
        }
        cachedManifest = manifest
        lock.unlock()
        if let storageKey {
            UserDefaults.standard.set(data, forKey: storageKey)
        }
        return true
    }

    private func beginRefresh(force: Bool, now: Date) -> String? {
        lock.lock()
        defer { lock.unlock() }
        if refreshing { return nil }
        if force {
            if let last = lastForcedRefreshAttempt, now.timeIntervalSince(last) < Self.forcedRefreshCooldownSeconds {
                return nil
            }
            lastForcedRefreshAttempt = now
        } else {
            if let last = lastRefreshAttempt, now.timeIntervalSince(last) < Self.refreshIntervalSeconds {
                return nil
            }
        }
        lastRefreshAttempt = now
        refreshing = true
        return cachedManifest?.hosts.first ?? Self.builtInDefaultHost
    }

    private func endRefresh() {
        lock.lock()
        refreshing = false
        lock.unlock()
    }

    func refreshIfNeeded(force: Bool = false) async -> Bool {
        #if REMOTE_POLICY_TESTS || REMOTE_EPHEMERAL_VAULT || ONEBOARD_REMOTE_UI_TESTS
        return false
        #else
        guard let currentPrimary = beginRefresh(force: force, now: Date()) else {
            return false
        }
        defer { endRefresh() }

        var sources: [URL] = []
        if let primaryURL = URL(string: "https://" + currentPrimary + "/v1/endpoints") {
            sources.append(primaryURL)
        }
        sources.append(Self.releaseFallbackURL)
        if currentPrimary != Self.builtInDefaultHost,
           let defaultURL = URL(string: "https://" + Self.builtInDefaultHost + "/v1/endpoints") {
            sources.append(defaultURL)
        }

        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 8
        config.timeoutIntervalForResource = 12
        let session = URLSession(configuration: config, delegate: HTTPSOnlyRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }

        for url in sources {
            guard !Task.isCancelled else { return false }
            if let data = await Self.fetchBounded(url: url, session: session),
               applyVerified(data) {
                return true
            }
        }
        return false
        #endif
    }

    private static func fetchBounded(url: URL, session: URLSession) async -> Data? {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        do {
            let (bytes, response) = try await session.bytes(for: request)
            guard let http = response as? HTTPURLResponse,
                  http.statusCode == 200,
                  http.expectedContentLength <= Int64(maxPayloadBytes) else {
                bytes.task.cancel()
                return nil
            }
            var data = Data()
            for try await byte in bytes {
                guard data.count < maxPayloadBytes else {
                    bytes.task.cancel()
                    return nil
                }
                data.append(byte)
            }
            return data
        } catch {
            return nil
        }
    }
}
