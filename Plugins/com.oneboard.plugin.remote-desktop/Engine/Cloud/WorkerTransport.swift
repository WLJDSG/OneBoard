import CryptoKit
import Foundation

/// All credentials are scoped to one verified personal deployment. No redirects,
/// cookies, credential storage, URL tokens, or raw failure bodies leave this type.
final class WorkerTransport: Sendable {
    static let builtInSignalingHost = SignalingEndpointResolver.builtInDefaultHost

    static var defaultEndpoint: URL? {
        #if REMOTE_POLICY_TESTS || REMOTE_EPHEMERAL_VAULT || ONEBOARD_REMOTE_UI_TESTS
        return nil
        #else
        return URL(string: "https://" + SignalingEndpointResolver.shared.primaryHost)
        #endif
    }

    let host: String
    private let endpoint: URL
    private let session: URLSession

    final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest,
                        completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    static func validatedHost(_ url: URL) -> String? {
        guard url.scheme?.lowercased() == "https", url.user == nil, url.password == nil,
              url.port == nil, url.query == nil, url.fragment == nil,
              url.path.isEmpty || url.path == "/", let host = url.host?.lowercased(),
              host.utf8.count <= 253 else { return nil }
        if SignalingEndpointResolver.shared.isTrustedHost(host) { return host }
        guard host.hasSuffix(".workers.dev") else { return nil }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count == 4 && labels.allSatisfy({ label in
            (1...63).contains(label.utf8.count) && label.first != "-" && label.last != "-" &&
            label.utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) || $0 == 45 }
        }) else { return nil }
        return host
    }

    init?(baseURL: URL) {
        guard let host = Self.validatedHost(baseURL), let url = URL(string: "https://" + host) else { return nil }
        self.host = host
        self.endpoint = url
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.httpMaximumConnectionsPerHost = 3
        config.timeoutIntervalForRequest = 10
        self.session = URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
    }

    func close() { session.invalidateAndCancel() }

    struct Ticket: Decodable {
        let token: String
        let expiresAt: Int64
    }

    private struct Challenge: Decodable {
        let nonce: String
        let expiresAt: Int64
    }

    static func now() -> Int64 { Int64(Date().timeIntervalSince1970 * 1_000) }

    func login(deviceID: String, key: Curve25519.Signing.PrivateKey) async throws -> Ticket {
        let encoded = try JSONEncoder().encode(["deviceID": deviceID])
        let data = try await request("/v1/challenges", body: encoded, deviceID: deviceID)
        let challenge = try JSONDecoder().decode(Challenge.self, from: data)
        let now = Self.now()
        guard challenge.nonce.utf8.count == 43, MailboxAddress.validID(challenge.nonce),
              challenge.expiresAt > now, challenge.expiresAt <= now + 35_000 else {
            throw MailboxFailure.authRequired
        }
        let transcript = ["oneboard-v1", "POST", "/v1/sessions", host, deviceID, challenge.nonce]
            .joined(separator: "\n")
        let proof = try key.signature(for: Data(transcript.utf8)).remoteBase64URL
        let publicKey = key.publicKey.rawRepresentation.remoteBase64URL
        let signed = try JSONEncoder().encode([
            "deviceID": deviceID,
            "nonce": challenge.nonce,
            "publicKey": publicKey,
            "proof": proof
        ])
        let response = try await request("/v1/sessions", body: signed, deviceID: deviceID)
        let ticket = try JSONDecoder().decode(Ticket.self, from: response)
        let received = Self.now()
        guard ticket.token.utf8.count == 43, MailboxAddress.validID(ticket.token),
              ticket.expiresAt > received + 10_000, ticket.expiresAt <= received + 305_000 else {
            throw MailboxFailure.authRequired
        }
        return ticket
    }

    func request(_ path: String, method: String = "POST", body: Data,
                 using ticket: Ticket? = nil, deviceID: String? = nil) async throws -> Data {
        try Task.checkCancellation()
        guard body.count <= 8_192, path.utf8.count <= 200, path.hasPrefix("/v1/"),
              path.utf8.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) ||
                  (48...57).contains($0) || $0 == 45 || $0 == 95 || $0 == 47 }) else {
            throw MailboxFailure.invalidMessage
        }
        var request = URLRequest(url: endpoint.appendingPathComponent(String(path.dropFirst())))
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let deviceID {
            request.setValue(deviceID, forHTTPHeaderField: "X-OneBoard-Device")
        }
        request.httpBody = body
        if let ticket {
            guard ticket.expiresAt > Self.now() else { throw MailboxFailure.authRequired }
            request.setValue("Bearer " + ticket.token, forHTTPHeaderField: "Authorization")
        }
        let (bytes, response) = try await session.bytes(for: request)
        guard let status = (response as? HTTPURLResponse)?.statusCode,
              response.expectedContentLength <= 16_384 else {
            bytes.task.cancel()
            throw MailboxFailure.unavailable
        }
        var result = Data()
        for try await byte in bytes {
            guard result.count < 16_384 else {
                bytes.task.cancel()
                throw MailboxFailure.invalidMessage
            }
            result.append(byte)
        }
        try Task.checkCancellation()
        switch status {
        case 200...299: return result
        case 401: throw MailboxFailure.authRequired
        case 403: throw MailboxFailure.revoked
        case 429: throw MailboxFailure.rateLimited
        default: throw MailboxFailure.unavailable
        }
    }

    func socket(using ticket: Ticket, deviceID: String? = nil) throws -> URLSessionWebSocketTask {
        guard ticket.expiresAt > Self.now(),
              let endpoint = URL(string: "wss://" + host + "/v1/signals") else {
            throw MailboxFailure.authRequired
        }
        var request = URLRequest(url: endpoint)
        request.setValue("Bearer " + ticket.token, forHTTPHeaderField: "Authorization")
        if let deviceID {
            request.setValue(deviceID, forHTTPHeaderField: "X-OneBoard-Device")
        }
        let task = session.webSocketTask(with: request)
        task.maximumMessageSize = 65_536
        task.resume()
        return task
    }
}

extension Data {
    var remoteBase64URL: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    init?(remoteBase64URL value: String) {
        var encoded = value.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        encoded += String(repeating: "=", count: (4 - encoded.utf8.count % 4) % 4)
        guard let decoded = Data(base64Encoded: encoded), decoded.remoteBase64URL == value else { return nil }
        self = decoded
    }
}
